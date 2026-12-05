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
