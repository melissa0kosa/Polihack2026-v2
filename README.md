# Sparq – Polihack 2026 🥉

**3rd place at Polihack 2026**, App Development track. Theme: *Zero friction living – smart tools for everyday problems*.

**Sparq** is a desktop-first study app. You tell it what you want to study and by when; it finds your course files (Teams/OneDrive sync folder, Moodle), turns every lecture into cited notes, flashcards and quizzes, and builds a study plan up to your exam. New lectures are processed by themselves as soon as they land in the folder.

> *"You go to class, Sparq does the rest."*

## Download Sparq (Windows)

**[Download Sparq-Setup-0.2.2.exe](https://github.com/melissa0kosa/Polihack2026-v2/releases/download/v0.2.2/Sparq-Setup-0.2.2.exe)** · [all releases](https://github.com/melissa0kosa/Polihack2026-v2/releases/latest)

- Windows 10/11, 64-bit. No administrator rights needed; adds a Start menu entry and a desktop icon.
- Uses the online worker (Render), so there is nothing else to run: install, sign in, add your course folder.
- The installer isn't signed yet: if Windows shows "Windows protected your PC", click **More info → Run anyway**.
- The first lecture or chat after a quiet period takes about a minute longer while the free server wakes up.
- New version: push a tag like `v0.1.1` (or run the *Release* workflow); see [installer/README.md](installer/README.md).

## Features

| Feature | What it does |
|---|---|
| **Automatic course discovery** | Watches the Teams/OneDrive sync folder and reads your Moodle courses; new or changed lecture files are queued and processed without a click. |
| **Cited notes** | Summary, sections, key concepts, glossary and likely exam topics. Every point cites its slide (or timestamp); code checks the quote is really on that slide and drops anything it can't verify. Click a citation to see the slide. |
| **Course rules filtered out** | Grading, attendance, deadlines and contact slides never end up in notes, cards or quizzes. |
| **Flashcards with FSRS** | 10–20 cards per lecture, reviewed per lecture or per course, scheduled with FSRS (the spaced-repetition algorithm Anki uses). |
| **Quizzes** | 8–12 multiple-choice questions per lecture, mixed difficulty (at least a third at Bloom level *apply* or higher); a wrong answer points to the slide to re-read. |
| **Ask your lectures** | Chat answers grounded only in your slides, with sources and *Builds on* links to concepts from earlier lectures. |
| **Concept map** | How the course's key ideas connect across lectures. |
| **Study plan** | From exam date and hours per day; re-plans when you fall behind and drops lower-priority lectures when the work doesn't fit. |
| **Today** | The day's lecture, cards due, a quick quiz and the exam countdown. |
| **Offline first** | Everything is stored locally; studying works offline and syncs between devices when back online. |
| **Accessibility** | Readable fonts (Atkinson Hyperlegible, OpenDyslexic option), notifications for study sessions. |
| **Duplicate detection** | A file whose slides match a lecture you already have (e.g. the PDF export of a PPTX) is skipped with no AI calls. |

## Architecture

```
┌──────────────────────────┐   upload file    ┌──────────────────────────┐
│  Sparq app (Flutter)     │ ───────────────▶ │  Worker (FastAPI)        │
│  • folder watcher        │   job status     │  • extract text/slides   │
│  • Moodle client         │ ◀─────────────── │  • transcribe audio      │
│  • local SQLite (drift)  │                  │  • Claude: notes, cards, │
│  • FSRS + study planner  │                  │    quiz, chat, concepts  │
│  • notifications         │                  │  • citation checks       │
└────────────┬─────────────┘                  └────────────┬─────────────┘
             │ sync (offline first)                        │ writes results
             ▼                                             ▼
        ┌─────────────────────────────────────────────────────────┐
        │  Supabase: Auth, Postgres with row-level security,      │
        │  Storage (lecture files, optional)                      │
        └─────────────────────────────────────────────────────────┘
```

The app never holds AI keys: it signs in with Supabase and sends its user token to the worker, which checks it, calls Claude and writes the results to Supabase for that user only. The shared data models and the worker API are specified in [docs/contracts.md](docs/contracts.md).

## Technical specifications

### Tech stack

| Part | Technologies |
|---|---|
| App | Flutter / Dart 3, Riverpod, go_router, drift (SQLite), `fsrs`, `watcher`, `flutter_local_notifications`, `supabase_flutter`, dio |
| Worker | Python, FastAPI + Uvicorn, Pydantic, PyMuPDF, python-pptx, ffmpeg (`imageio-ffmpeg`), Anthropic SDK |
| AI | Claude Haiku 5.5 (structured output, prompt caching); any OpenAI-compatible Whisper endpoint for speech-to-text |
| Backend | Supabase (Auth, Postgres, row-level security, Storage), SQL migrations + pgTAP tests |
| Hosting & CI | Worker in Docker on Render (Frankfurt); GitHub Actions for lint, tests, builds and the Windows installer release |

### Supported lecture files

| Kind | Formats | Max size | Citations |
|---|---|---|---|
| Slides | PDF, PowerPoint (`.pptx`, incl. speaker notes) | 50 MB | slide number + quote, slide image preview |
| Recordings | MP3, M4A/MP4 audio, OGG, WAV, MP4 video | 200 MB | timestamp range in the recording |

Recordings are converted to 16 kHz mono audio and transcribed in 20-minute chunks; uploaded media is deleted after processing, only text and slide images are kept.

### Performance and limits

- A new PDF/PowerPoint lecture becomes notes, flashcards and a quiz in about **1–3 minutes**.
- Chat answers in about **10 seconds**.
- Each lecture is compared with up to 200 earlier lectures of the course for duplicates (≥ 90% matching slides).

### Security and privacy

- Every table is protected by row-level security: users only ever read and write their own rows.
- AI and service keys live only on the worker; the app has the public Supabase key and the user's token.
- Re-processing a lecture soft-deletes old cards and questions, so review history is never lost.

### Requirements

- **To use:** Windows 10/11 64-bit (macOS build from the same code), an internet connection for processing new lectures and for chat.
- **To develop:** Flutter SDK (Dart ≥ 3.14), Python 3.12 (the worker image uses 3.12), Docker Desktop and Node.js for the local Supabase stack. On Windows, enable Developer Mode for Flutter plugins.

## Repository layout

| Path | What's there |
|---|---|
| [`app/`](app/README.md) | Flutter app: `lib/features/` screens, `lib/core/` data and services (DB, sync, watcher, Moodle, FSRS, planner, notifications) |
| [`worker/`](worker/README.md) | FastAPI worker: extraction, AI generation, API |
| [`supabase/`](supabase/README.md) | Database migrations, RLS policies, pgTAP tests |
| [`installer/`](installer/README.md) | Windows installer and release workflow |
| [`docs/`](docs/) | [Contracts](docs/contracts.md), [demo script](docs/demo.md), [business plan](docs/business-plan.md) |
| `render.yaml` | Render blueprint for the worker |

## Run locally

```bash
# Worker (http://127.0.0.1:8000/health)
cd worker
python -m venv .venv && .venv\Scripts\activate   # macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env                              # fill in the keys
uvicorn app.main:app --reload

# Supabase (optional, local stack)
npx supabase start

# App
cd app
flutter pub get
flutter run -d windows --dart-define=WORKER_URL=http://localhost:8000
```

Without Supabase values the app still starts in local-only mode. Full details and the CI checks are in each part's README.

## Team

Built in 2026 for Polihack by [@melissa0kosa](https://github.com/melissa0kosa) (worker and AI), [@amabarbus](https://github.com/amabarbus) (app data, services and Supabase) and [@nastied](https://github.com/nastied) (app screens and UI).

See [CLAUDE.md](CLAUDE.md) for the rules every AI agent working on this repo must follow.
