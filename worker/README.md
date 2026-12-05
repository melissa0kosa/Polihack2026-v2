# Worker

FastAPI service that turns lecture files into notes, flashcards and quizzes. API and data formats: [docs/contracts.md](../docs/contracts.md).

## Run locally

```bash
cd worker
python -m venv .venv
.venv\Scripts\activate          # Windows  (macOS/Linux: source .venv/bin/activate)
pip install -r requirements.txt
cp .env.example .env            # then fill in the keys
uvicorn app.main:app --reload   # http://127.0.0.1:8000/health
```

## Checks (same as CI)

```bash
pip install ruff pytest
ruff check .
pytest -q
```

## Extraction pipeline (`app/extract/`)

`extract_file(path, mime_type, work_dir, language=None, delete_source=False)` turns one lecture file into an `ExtractionResult`, the input for notes and card generation:

| File | What you get |
|---|---|
| PDF | Text per page + `work_dir/slides/{n}.png` (max 1600 px wide). Scanned pages keep their image even without text. |
| PPTX | Text per slide (incl. tables and groups) + speaker notes. Slide images only if LibreOffice (`soffice`) is installed; otherwise text-only. |
| Audio / video | ffmpeg converts to 16 kHz mono Opus, splits into 20-min chunks, transcribes them with timestamps (`start_sec`/`end_sec` over the whole recording) and detects the language. Temporary audio is always deleted. |

Slide numbers are 1-based and times are in seconds, matching `Citation` in docs/contracts.md. Failures raise `ExtractionError` with a contract error code (`unsupported_file_type`, `extraction_failed`, `transcription_failed`).

**Speech-to-text** uses any OpenAI-compatible `/audio/transcriptions` endpoint. Set `TRANSCRIPTION_API_KEY` in `.env`; for Groq (cheaper, faster) also set `TRANSCRIPTION_API_URL=https://api.groq.com/openai/v1` and `TRANSCRIPTION_MODEL=whisper-large-v3-turbo`.

**ffmpeg** comes with the `imageio-ffmpeg` package, so nothing extra to install. Set `FFMPEG_PATH` to use a specific binary.

## Notes generation (`app/generate/`)

`generate_notes(extraction, lecture_id, output_language)` returns a contract `Note` (docs/contracts.md §2.5) plus a suggested title:

1. The lecture becomes provider-neutral content blocks (`source.py`): slide text + speaker notes (images attached for slides with little text, max 20), or the transcript with `[t=start-end]` markers. Runs of animation-build slides are sent once. The source is prompt-cached, so card generation (and the optional model passes) reuse it cheaply.
2. One structured-output call through the LLM router (prompt in `prompts/notes.txt`) returns summary, sections/bullets, key concepts, glossary and exam topics, all with citations, written in `output_language`.
3. Citations are checked: slide numbers must exist, times are snapped to the transcript line they fall in. Items with no valid citation are dropped; ids (`s1`, `s1b2`, `k1`, `e1`) are assigned by code.
4. Code marks each bullet `verified` when one of its quotes really is in the cited slide or transcript passage (`app/textmatch.py`: ignores case, accents, punctuation; allows `...` and skipped slide lines). No model call. `VERIFY_NOTES=true` adds a model pass that can overrule it (one more call per lecture).

Models come from the router (below). Failures raise `GenerationError` (contract code `generation_failed`).

**Credentials:** run `ant auth login` (browser sign-in, nothing to paste), or set `ANTHROPIC_API_KEY` in `.env`.

## Flashcards and quiz (`app/generate/cards.py`)

`generate_cards(extraction, note, course_id)` returns contract `Flashcard`s and `QuizQuestion`s (docs/contracts.md §2.6, §2.9). Run it after `generate_notes`: it reuses the same cached source and the note's key concepts (for `concept_id`) and exam topics (asked about more).

- One structured-output call (prompt in `prompts/cards.txt`): 10-20 flashcards and 8-12 questions, with mixed difficulty and at least a third at Bloom level *apply* or higher.
- Code checks: valid citations whose quote really is in the source (items citing slides without text can't be checked and are kept), no duplicates, exactly 3 distinct distractors, unknown `concept_id`s cleared. Options are shuffled (seeded by the question id) so the correct answer isn't always `a`.
- The prompt asks the model to check each question itself (correct answer, one defensible option, no missing information, no give-away). `REVIEW_QUESTIONS=true` adds a separate model review pass (one more call per lecture; non-fatal if it fails).

So a lecture costs **2 model calls** by default (notes, then flashcards and quiz), plus free embeddings for chat.

Models come from the router (below).

## LLM router, caching, batch, dedup (`app/llm/`)

Every model call goes through `llm.generate(request, extraction=..., gate=...)`.

| Tier | `LLM_PROFILE=free` (default, demo) | `LLM_PROFILE=claude` (paid) | Tasks |
|---|---|---|---|
| fast | Gemini Flash-Lite | Haiku 5.5 | note verification, question review |
| standard | Gemini Flash | Sonnet 5.5 | notes, flashcards + quiz |
| premium | Gemini Flash (no escalation) | Opus 5.5 | hard lectures and escalations only |

- **Starting tier:** notes and cards start on premium for hard lectures (over 40% image-only or scanned slides, formula-heavy, or over ~50k tokens), or when called with `premium=True`. `FORCE_TIER=premium` runs everything on one tier.
- **Escalation:** if a standard-tier call fails, or its output fails a quality gate, it is retried once on premium. For notes the gate is "over 25% of items lost their citation"; for cards it is "fewer than 5 flashcards or 3 questions survived validation". If premium also fails, the standard output is kept.
- **Prompt caching:** with Claude, one cache breakpoint sits after the lecture source. The TTL is 5 minutes in realtime and 1 hour in batches. Gemini caches repeated prefixes automatically.
- **Batch:** `llm.run_batch({...})` is for work nobody is waiting on, such as a full course sync. With Claude it uses the Message Batches API at 50% off, usually done within an hour and at most 24 h. Failed items are retried in realtime. With the free profile the requests run one by one.
- **Dedup:**
  - Identical requests (same provider, model, prompt, source and schema) are answered from `LLM_CACHE_DIR`. The same lecture file processed for many students is generated once.
  - Consecutive animation-build slides are collapsed before sending.
- **Cost:** `app.llm.pricing.ledger.summary()` shows calls, dedup hits, batched calls, calls per tier and the estimated USD. The free profile costs $0.

The free profile needs `GEMINI_API_KEY` (Google AI Studio) and, for recordings, a Groq key in `TRANSCRIPTION_API_KEY`. Free tiers are rate-limited; 429s are retried with backoff. Each Gemini call has a time limit (`GEMINI_TIMEOUT_SEC`, 30 s). If the standard model hangs or stays overloaded, the worker switches to the fast model straight away instead of retrying for minutes (#185).

## HTTP API (`app/api/`, contracts §3)

| Endpoint | What it does |
|---|---|
| `POST /v1/lectures` | multipart `file` + `metadata` JSON → `202 {job_id, lecture_id, status: "queued"}`. Same `lecture_id` again = re-process (replaces results) |
| `GET /v1/jobs/{job_id}` | `status`, `stage` (`extracting`/`transcribing` → `generating_notes` → `generating_cards` → `saving` → `done`), `progress`, `error` |
| `GET /v1/lectures/{id}/notes` | `{lecture: {...worker metadata}, note}`; `409 not_ready` until the job is ready |
| `GET /v1/lectures/{id}/flashcards`, `/quiz` | results |
| `GET /v1/lectures/{id}/slides/{n}` | slide PNG for citation previews; `404` if missing |

- **Auth:** `Authorization: Bearer <Supabase access token>`. Checked against the project's JWKS (ES256/RS256) with `aud=authenticated`, `iss=<SUPABASE_URL>/auth/v1` and `exp`; `sub` is the user id. Another user's job or lecture is always `404`. HS256 is accepted only when `SUPABASE_JWT_SECRET` is set (local stack).
- **Errors** use the contract format `{"error": {"code", "message"}}`. Bad metadata or a missing part gives `400`, an unsupported type `415`, and anything over 50 MB (documents) or 200 MB (media) `413`. Processing failures appear on the job as `extraction_failed`, `transcription_failed`, `generation_failed` or `internal_error`.
- **Jobs** run in a small thread pool (`JOB_WORKERS`). Uploads are deleted after processing; text results and slide PNGs are kept under `DATA_DIR/users/{user_id}/`. On restart, jobs that were running are marked `failed` (upload again).
- **Supabase:** with `SUPABASE_SERVICE_KEY` set, results are also written to Supabase. Only the worker-owned `lectures` columns are updated, old notes and cards are soft-deleted, and new ones are upserted. If the app has not synced the `lectures` row yet, the write is retried in the background for about 10 minutes.

## Troubleshooting setup (Windows)

- **`pip install -r requirements.txt` fails with an SSL or certificate error:** check `echo %CURL_CA_BUNDLE%` (or `$env:CURL_CA_BUNDLE`). A leftover value pointing to a file that no longer exists (for example from a PostgreSQL install) breaks pip. Remove the variable and open a new terminal.
- **The worker crashes at startup with `ZoneInfoNotFoundError`:** Windows has no time-zone database; `tzdata` provides it. It is in `requirements.txt`, so re-run `pip install -r requirements.txt`.

## Deploy on Render (free)

The worker runs online from `worker/Dockerfile`, so installed Sparq apps don't need a worker on the student's PC (issue #218). `render.yaml` in the repo root sets it up on Render's **free** plan.

1. On [render.com](https://render.com), sign in with GitHub, then **New → Blueprint** and pick this repo. Render reads `render.yaml`.
2. Fill in the secret values when Render asks (they are stored only in Render, never in the repo):
   - `SUPABASE_URL` and `SUPABASE_SERVICE_KEY` (Supabase → Project Settings → API Keys, the **secret** key).
   - `ANTHROPIC_API_KEY`: create one at platform.claude.com → API Keys (the server can't use `ant auth login`). Or set `LLM_PROFILE=free` and only `GEMINI_API_KEY`.
   - `GEMINI_API_KEY` (chat search embeddings) and `TRANSCRIPTION_API_KEY` (Groq, for recordings).
3. When the deploy is green, open `https://<service>.onrender.com/health`: it shows `{"status":"ok",...}`. That address is the app's `WORKER_URL` (GitHub repository variable for the installer, see `installer/README.md`).

**Free plan limits:**
- 512 MB of memory: one lecture at a time (`JOB_WORKERS=1`), and no LibreOffice, so PowerPoint citations have no slide picture.
- It sleeps after 15 minutes without requests; the next request waits about a minute. Before a demo, open `/health` to wake it.
- Its disk is wiped on every restart and sleep. With `STORAGE_MIRROR=true` (set in `render.yaml`) the worker keeps a copy of its files (chat index, concept graph, slide images, lecture and job records) in the private Supabase Storage bucket `worker-files` and fetches them back when needed, so chat keeps working after a restart. A lecture that was *being processed* when the worker restarted shows as failed (`internal_error`): upload it again.

Run the same image locally with Docker: `docker build -t sparq-worker worker && docker run -p 8000:8000 --env-file worker/.env sparq-worker`.
