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

1. The lecture becomes Claude content blocks (`source.py`): slide text + speaker notes (images attached for slides with little text, max 20), or the transcript with `[t=start-end]` markers. The source is prompt-cached, so the verification pass and card generation (#21) reuse it cheaply.
2. One structured-output call (`claude.py`, prompt in `prompts/notes.txt`) returns summary, sections/bullets, key concepts, glossary and exam topics, all with citations, written in `output_language`.
3. Citations are checked: slide numbers must exist, times are snapped to the transcript line they fall in. Items with no valid citation are dropped; ids (`s1`, `s1b2`, `k1`, `e1`) are assigned by code.
4. A verification pass marks each bullet `verified` if the source supports it (`VERIFY_NOTES=false` to skip). If it fails, notes are kept unverified.

Model: `NOTES_MODEL` / `VERIFY_MODEL` (default `claude-opus-5-5`), effort `NOTES_EFFORT` (default `medium`). Server-side refusal fallback is on. Failures raise `GenerationError` (contract code `generation_failed`).

**Credentials:** run `ant auth login` (browser sign-in, nothing to paste), or set `ANTHROPIC_API_KEY` in `.env`.

## Flashcards and quiz (`app/generate/cards.py`)

`generate_cards(extraction, note, course_id)` returns contract `Flashcard`s and `QuizQuestion`s (docs/contracts.md §2.6, §2.9). Run it after `generate_notes`: it reuses the same cached source and the note's key concepts (for `concept_id`) and exam topics (asked about more).

- One structured-output call (prompt in `prompts/cards.txt`): 10-20 flashcards and 8-12 questions, with mixed difficulty and at least a third at Bloom level *apply* or higher.
- Code checks: valid citations, no duplicates, exactly 3 distinct distractors, unknown `concept_id`s cleared. Options are shuffled (seeded by the question id) so the correct answer isn't always `a`.
- A review pass rejects questions whose marked answer is wrong, that have two defensible answers, are ambiguous or give the answer away (`REVIEW_QUESTIONS=false` to skip; non-fatal if it fails).

Settings: `CARDS_MODEL` (default `claude-opus-5-5`), `CARDS_EFFORT` (default `medium`).
