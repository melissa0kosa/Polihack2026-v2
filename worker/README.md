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
