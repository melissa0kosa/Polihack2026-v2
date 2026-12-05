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
demo/pack/lectures/<id>/index.json     chat search index (worker only, see below)
```

IDs are stable UUIDs (derived from the course key and file name), so rebuilding keeps them.

**Rebuild or add a lecture.** Put the file in `demo/sources/`, add it to `demo/sources.json`, then
from `worker/` (needs `worker/.env`; the free profile costs nothing):

```
.venv/Scripts/python scripts/build_demo_pack.py           # only new or changed lectures
.venv/Scripts/python scripts/build_demo_pack.py --force   # everything
```

A lecture that fails (for example Gemini overloaded, see #57) keeps its last good version; just
run the script again. A lecture whose only missing part is its chat index gets just the index
(no notes or quiz regeneration, so no model quota).

**Chat is coming back** (#144, decided by @melissa0kosa): the app connects to the worker (#169);
the switch (`chatEnabled`, today only on with `--dart-define=CHAT=true`) is still to be turned on
by @nastied. Chat answers come from the worker, so for the demo account the pack must be loaded
into the worker: from `worker/`, `.venv/Scripts/python scripts/load_demo_pack.py --user <demo
user id>`. The chat indexes are already in the pack.

**Known gaps.**
- The PPTX has no slide images: rendering PowerPoint slides needs LibreOffice on the machine
  that builds the pack (`winget install TheDocumentFoundation.LibreOffice`, then rebuild with
  `--force`). Its citations still work, with the quoted Romanian text.
- Swapping in a real lecture from our own courses makes the demo more convincing. Check that
  the lecturer is fine with it being shown.

## 2. The 3-minute script

**One story, done flawlessly:** *"I said I want to study Linear Algebra, and everything else
happened by itself."* The demo shows the problem we solve (the student does nothing; the
studying is ready), not a list of features. Anything not in this table is not shown on stage.

**App layout (after the redesign, #155):** the sidebar is **Today, Courses, Study plan,
Settings**. The app opens on **Today**. Sources now live inside **Courses** (the "Lectures come
from" panel). Before going on stage, open **Courses**, so the demo starts there.

| Time | On screen | Say |
|---|---|---|
| 0:00 | Title slide | "Every student has a folder of lecture slides and recordings they never get through. Turning them into something you can study takes hours, every week." |
| 0:15 | **Courses → Start learning a subject** (#79): type *Linear Algebra* | "All I do is say what I want to learn." Results appear while typing: the app finds the Moodle course; click **Add**. Pick **Exam coming up**, set the date and 2 h/day. "That's the only question it asks." |
| 0:40 | **Courses** | "Everything was picked up on its own: Moodle, and the Teams folder for my other courses. New lectures keep arriving without me doing anything." Point at the source shown on each course card and the **Lectures come from** panel. |
| 0:55 | **Linear Algebra → Curs 9** notes | "This lecture is in Romanian; the notes are in English, my language." Tap a citation: "Every point links to the exact slide, and is checked against it: if the quote isn't on the slide, the point isn't marked verified." |
| 1:25 | **Operating Systems → Deadlocks** | "This one was a recording. Tap a citation and you jump to the moment it was said." (Keep it short.) |
| 1:40 | **Flashcards** | Flip two cards, grade them. "Scheduled with FSRS, the spaced-repetition algorithm behind Anki: you review just before you'd forget." |
| 2:00 | **Quiz** | Answer one right, one wrong; show the explanation and the citation. "A wrong answer tells you which slide to re-read." |
| 2:20 | **Study plan** (sidebar) | "And this is my plan, planned from the exam date I gave at the start: new lectures first, then my weakest topics, then mock exams." |
| *(optional, 2:30)* | **Ask** on Linear Algebra: *"What is an eigenvector, in English?"* | Only once chat is switched on (#144) and passed both rehearsals, with Wi-Fi. "And if I'm stuck, I ask my lectures: the answer cites the Romanian slide." Skip it if anything is slow. |
| 2:40 | Turn Wi-Fi off, keep studying | "It all works offline. The AI work happens once, in the background; studying happens on your device." |
| 2:50 | Close | "Zero friction: you go to class, we do the rest." |

Backup lines for judges:
- **"Why not NotebookLM / ChatGPT?"** They wait for you to upload files and ask questions. Ours
  comes to you: every lecture is picked up and turned into notes, cards and a plan without you
  doing anything.
- **Cost:** free AI tiers for the demo; about $0.01 per lecture on Claude Haiku (2 model calls,
  quotes checked by code), with caching and deduplication: a lecture shared by a whole class is
  processed once.
- **"Everyday"?** The everyday problem is the lecture itself: every day there's a new one
  you haven't processed. Exams are when it pays off.
- **Privacy:** files stay on the student's computer; only extracted text and compressed
  audio go to the worker.
- **Phone?** Same Flutter code; the phone app is for reviewing on the go (roadmap slide).

## 3. Fallback plan

| If this fails | Do this |
|---|---|
| Live processing (optional) is slow or fails | Say "this takes about a minute, here's one I prepared" and open the same lecture from the pack. |
| No Wi-Fi at the venue | The demo runs from the pack; only the optional chat step needs the internet: skip it. |
| Chat is slow or says the AI limit is reached | Skip the chat step ("you can also ask your lectures questions") and move on. Avoid heavy chat testing on demo day: the free Gemini quota is shared. |
| The app crashes on the demo laptop | Restart it (keep it pinned to the taskbar). Second laptop with the same build, already open on the Courses screen. |
| Both laptops fail | Screen recording of the full demo (record it after the second rehearsal) on a USB stick and in the cloud. |
| A screen isn't finished by demo day | Cut its row from the script; do not demo half-working features. If onboarding (#79) isn't ready, start at **Courses** with: "I connected Moodle and my Teams folder once." |

## 4. Before demo day (checklist)

- [ ] The app loads the demo pack offline (see "Open work" below).
- [ ] The onboarding in demo mode finds **Linear Algebra** and the plan it creates matches the
      "Today" screen shown at 2:20.
- [ ] The app starts on Today: open **Courses** before going on stage.
- [ ] Today's tools still show the built-in sample lecture: don't open them on stage until they
      use the demo pack.
- [ ] If the chat step stays in: chat is switched on in the build, the demo pack is loaded into
      the worker for the demo account (`load_demo_pack.py --user <id>`), and the question at 2:30
      was answered in both rehearsals.
- [ ] Release build of the app installed on both laptops; Wi-Fi off test passed.
- [ ] Rehearsal 1 end to end, with a timer. Fix whatever ran over.
- [ ] Rehearsal 2 end to end, recorded as the backup video.
- [ ] Notifications muted, battery charged, display scaling checked on the projector.

## 5. Open work for the demo

Done: flashcard review (#10), study plan (#12, #17), FSRS (#15), folder
watcher (#14), Moodle (#16), the real demo pack in the app (#121), onboarding (#79), the
redesign with Today first and Sources inside Courses (#155).

- **Chat switch** (#144, @nastied): turn `chatEnabled` on; then the optional chat step can be
  rehearsed.
- **Today's tools use the demo pack** (@nastied): they still show the built-in sample lecture.
  Until then they are not shown on stage.
- **Rehearsals** (everyone): two timed run-throughs, the second recorded as the backup video.
