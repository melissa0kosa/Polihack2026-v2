# Demo: script, demo data and fallback plan

Goal: a 3-minute demo that never depends on live AI processing, a university login or the
venue's Wi-Fi. Everything shown is pre-processed into the **demo pack** (`demo/pack/`); live
processing is an optional extra that we drop the moment anything looks slow.

## 1. Demo data (the demo pack)

Three short lectures, one per course and one per input type, written by us (no copyright
issues):

| Course | Lecture | Shows |
|---|---|---|
| Algorithms and Data Structures (folder) | `Lecture 7 - Heaps.pdf`, 8 slides | Slide citations with slide images |
| Linear Algebra (Moodle) | `Curs 9 - Valori proprii.pptx`, **Romanian**, with speaker notes | Romanian lecture → English notes, quotes kept in Romanian |
| Operating Systems (folder) | `Lecture 5 - Deadlocks (recording).mp3`, 2 min | Transcription with timestamp citations |

Each lecture has verified notes (summary, sections, key concepts, glossary, exam topics),
13–14 flashcards and 9 quiz questions.

**Layout.** Every file uses the contract shapes (`docs/contracts.md`), the same JSON the worker
API returns, so the app can load it with its existing models:

```
demo/sources.json                      what goes into the pack (courses, files, titles)
demo/sources/                          the lecture files
demo/pack/manifest.json                courses (§2.1) and lectures (§2.3, status "ready")
demo/pack/lectures/<id>/notes.json     = GET /v1/lectures/{id}/notes
demo/pack/lectures/<id>/flashcards.json= GET /v1/lectures/{id}/flashcards
demo/pack/lectures/<id>/quiz.json      = GET /v1/lectures/{id}/quiz
demo/pack/lectures/<id>/slides/<n>.png = GET /v1/lectures/{id}/slides/{n}
```

IDs are stable UUIDs (derived from the course key and file name), so rebuilding keeps them.

**Rebuild or add a lecture.** Put the file in `demo/sources/`, add it to `demo/sources.json`, then
from `worker/` (needs `worker/.env`; the free profile costs nothing):

```
.venv/Scripts/python scripts/build_demo_pack.py           # only new or changed lectures
.venv/Scripts/python scripts/build_demo_pack.py --force   # everything
```

A lecture that fails (for example Gemini overloaded, see #57) keeps its last good version; just
run the script again.

**Known gaps.**
- The PPTX has no slide images: rendering PowerPoint slides needs LibreOffice on the machine
  that builds the pack (`winget install TheDocumentFoundation.LibreOffice`, then rebuild with
  `--force`). Its citations still work, with the quoted Romanian text.
- Swapping in a real lecture from our own courses makes the demo more convincing. Check that
  the lecturer is fine with it being shown.

## 2. The 3-minute script

| Time | On screen | Say |
|---|---|---|
| 0:00 | Title slide | "Every student has a folder of lecture slides and recordings they never get through. We turn every lecture into notes, flashcards and a study plan, automatically, from the tools students already use." |
| 0:20 | App: **Courses** | "I connected my Teams folder and Moodle once. Every new lecture is picked up on its own." Point at the three courses and their source badges. |
| 0:40 | **Linear Algebra → Curs 9** notes | "This lecture is in Romanian. The notes are in English, my language." Tap a citation: "Every point links back to the exact slide. Nothing is made up: a second AI pass checks each point against the source." |
| 1:15 | **Operating Systems → Deadlocks** | "This one was a recording. Tap a citation and you get the exact moment in the lecture." |
| 1:35 | **Flashcards** | Flip two cards. "Cards are scheduled with FSRS, the spaced-repetition algorithm behind Anki, so you review just before you'd forget." |
| 1:55 | **Quiz** | Answer one right, one wrong, show the explanation and the citation. "Wrong answers tell you which slide to re-read." |
| 2:20 | **Study plan** | Enter the exam date and hours per day. "It plans every day until the exam: new lectures first, then reviews of your weakest topics, then mock quizzes." |
| 2:45 | Turn Wi-Fi off, keep studying | "And it all works offline. The heavy AI work runs once in the cloud; studying happens on your device." |
| 2:55 | Close | "Zero friction: you just go to class. We do the rest." |

Backup lines for judges:
- **Cost:** free AI tiers for the demo; about $0.02 per lecture on the cheap model tier,
  with caching and deduplication (a lecture shared by a whole class is processed once).
- **"Everyday"?** The everyday problem is the lecture itself: every day there's a new one
  you haven't processed. Exams are when it pays off.
- **Privacy:** files stay on the student's computer; only extracted text and compressed
  audio go to the worker.

## 3. Fallback plan

| If this fails | Do this |
|---|---|
| Live processing (optional) is slow or fails | Say "this takes about a minute, here's one I prepared" and open the same lecture from the pack. |
| No Wi-Fi at the venue | Nothing changes: the demo runs from the pack. Skip any live step. |
| The app crashes on the demo laptop | Restart it (keep it pinned to the taskbar). Second laptop with the same build, already open on the Courses screen. |
| Both laptops fail | Screen recording of the full demo (record it after the second rehearsal) on a USB stick and in the cloud. |
| A screen isn't finished by demo day | Cut its row from the script; do not demo half-working features. |

## 4. Before demo day (checklist)

- [ ] The app loads the demo pack offline (see "Open work" below).
- [ ] Release build of the app installed on both laptops; Wi-Fi off test passed.
- [ ] Rehearsal 1 end to end, with a timer. Fix whatever ran over.
- [ ] Rehearsal 2 end to end, recorded as the backup video.
- [ ] Notifications muted, battery charged, display scaling checked on the projector.

## 5. Open work for the demo

- **Load the pack in the app** (@nastied, @amabarbus): a demo mode that reads `demo/pack/` (as
  Flutter assets or from disk) into the existing repositories instead of the hard-coded demo
  data. `Course.fromJson`, `Lecture.fromJson`, `Note.fromJson` and `QuizQuestion.fromJson` already
  parse every file (checked); `WorkerSlideImageLoader` has the same interface as a pack-based
  slide loader would.
- Flashcard review (#10), study plan (#12, #17) and FSRS (#15) screens are needed for their
  script rows.
