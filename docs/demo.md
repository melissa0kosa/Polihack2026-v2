# Demo: script, setup and fallback plan

Goal: a 3-minute live demo of what works today, on a real account with real Teams/Moodle
courses, that still survives bad Wi-Fi, a slow AI call or a crash. **Show only what is on this
page.** Anything else is a "next step" (section 5), never a live click.

## 1. What we show (all working, all merged)

| Feature | Where in the app |
|---|---|
| Courses found automatically (Teams folder, Moodle) | **Courses**, "Start learning a subject" |
| Notes with a citation on every point; click → the slide number and the exact quote | Course → lecture → **Notes** |
| Course rules (grading, attendance, deadlines, contacts) left out of notes, cards and quizzes (#202) | Visible by *absence*: point it out on a lecture whose first slides are rules |
| Flashcards per lecture **and per course**, scheduled with FSRS | Course → **Review cards** |
| Quiz per lecture **and per course**, wrong answer → slide to re-read | Course → **Course quiz** |
| Chat with your lectures: cited answers + **"Builds on"** (concepts from earlier lectures, one click to open them) | Course → **Ask** |
| Concept map: how the course's key ideas connect | Course → **Concept map** |
| Study plan from exam date + hours per day; re-plans when you fall behind | **Study plan** |
| Today: the plan's lecture, cards and quick quiz, exam countdown | **Today** |
| Works offline; syncs when back | Settings → sync status (**Sync now**) |
| New lecture processed live (PDF/PowerPoint → notes, cards, quiz, ~1–3 min on Haiku) | Drop a PDF into the course's Teams folder |

AI: **Claude Haiku 5.5 only**, on our worker (Docker on Render, `https://sparq-worker-3rhd.onrender.com`).
Input types for the demo: **PDF and PowerPoint**. Do not show recordings.

## 2. The 3-minute script

**One story:** *"I said what I want to study, and everything else happened by itself."*

Start position: app open on **Courses**, signed in, demo courses already processed (section 4).
Keep one new lecture PDF on the desktop, not yet in the course folder.

| Time | On screen | Say |
|---|---|---|
| 0:00 | Title slide | "Every student has folders of lecture slides they never get through. Turning them into something you can study takes hours, every week." |
| 0:15 | Drag the new PDF into the course's Teams folder (Explorer next to Sparq) | "The professor just uploaded a new lecture. I don't do anything with it, watch the end of the demo." |
| 0:20 | **Courses → Start learning a subject**, type the course name → **Add** → goal (exam / revise / catch up), date, hours per day | "All I do is say what I want to learn and by when. That's the only question it asks." |
| 0:40 | **Today** | "This is my day: today's lecture, the cards due, a quick quiz, and how many days to the exam." |
| 0:55 | Course → a lecture → **Notes**; click a citation | "Every point cites its slide, and our code checks the quote is really there. Click, and here's the exact sentence from the slide." Then: "Notice what's missing: the grading rules on slide 2. Admin stuff never ends up in your notes or quizzes." |
| 1:25 | **Review cards** (course) | Flip two cards, grade them. "Flashcards for the whole course, scheduled with FSRS, the algorithm Anki uses: you see a card just before you'd forget it." |
| 1:45 | **Course quiz** | One right, one wrong. "A wrong answer tells you which slide to re-read." |
| 2:00 | **Ask** on **Databases**: *"What is BCNF?"* (backups: *"What is 4NF?"*, *"What is a minimal cover?"*) | "Stuck? Ask your lectures. The answer only uses your slides, with sources, and 'Builds on' shows what you need from earlier lectures." Click one Builds-on chip. |
| 2:25 | **Concept map** (2 seconds) → **Study plan** | "Here's how the course fits together, and here's my plan to the exam. Miss a day and it re-plans." |
| 2:45 | Back to **Courses**: the new lecture | "And the lecture from the start: already notes, flashcards and a quiz. Nobody touched it." |
| 2:55 | Close | "Zero friction: you go to class, Sparq does the rest." |

If the new lecture isn't ready at 2:45: "it's still processing, about a minute per lecture, it'll be there by the time you finish your coffee", and move on. Never wait on stage.

## 3. Judge questions

Short answers are in the tech notes (`Sparq-worker-tech-notes.md`, sections 8 and 8B). The three
ideas that answer almost everything:

1. **Trust:** "Our code checks every quote on the real slide; anything that fails is dropped."
2. **Reliability:** "Nothing is lost: it waits and tries again; studying works offline."
3. **Privacy:** "Your data is yours (row-level security); the AI keys never leave our server."

## 4. Setup

**The day before**
- [ ] Final installer (`Sparq-Setup-<version>.exe` from the repo's Releases) installed on the demo laptop and a second laptop.
- [ ] Signed in with **Stay signed in** on; demo courses fully processed (all lectures "ready"), including at least one lecture whose first slides are course rules.
- [ ] Each step of section 2 clicked once on the final build; anything that misbehaves is cut from the script.
- [ ] The chat question for 2:00 asked once and its answer checked (sources and Builds on appear).
  Databases has a full concept graph (54 links), so these three questions show Builds-on chips.
  Measured on Render (#23): "What is BCNF?" answers in ~9 s with the chip **3NF** (use this one); 4NF and minimal cover under 10 s. **Keep OOP off stage for chat**: its answers take 11–24 s and some chips repeat the same concept.
- [ ] **Rehearsal 1** with a timer; **rehearsal 2** recorded as the backup video (Snipping Tool, Win+Shift+R; trim in Clipchamp). Video saved on the laptop **and** a USB stick or OneDrive.

**30 minutes before**
- [ ] Open `https://sparq-worker-3rhd.onrender.com/health` until it shows `"status":"ok"` (the free server sleeps after 15 min idle; the first request then takes ~1 min). Open it again 5 minutes before.
- [ ] Do Not Disturb on; other apps closed; battery charged; projector scaling checked.
- [ ] Phone hotspot ready as backup internet.
- [ ] App open on **Courses**; Explorer with the course folder and the new PDF next to it.

## 5. Not shown live: say "next step"

Built partly or parked; mention as roadmap, never click:
- Merging the same course from Moodle and Teams into one (app core done, screens after the demo).
- Recordings (audio/video lectures).
- Phone app (same Flutter code).
- Local AI on the laptop; chat that navigates the app.
- Code-signed installer (today Windows shows "More info → Run anyway").

## 6. Fallback plan

| If this fails | Do this |
|---|---|
| The live PDF isn't ready by 2:45 | One line ("about a minute per lecture") and move on; open an already processed lecture instead. |
| Chat is slow (> 10 s) or errors | "You can also ask your lectures questions", skip to Concept map. |
| No Wi-Fi | Hotspot. Without any internet: skip the live PDF and chat; everything else works offline, say so: "this is all running offline." |
| The app crashes | Restart (pinned to the taskbar); the second laptop is open on Courses. |
| Both laptops fail | Play the backup video, narrate over it. |

## 7. Demo mode (offline sample data)

The built-in demo pack (`demo/pack/`, loaded in demo mode) has three sample lectures; it's a
last-resort fallback, not the main demo. Its Operating Systems lecture is a recording: don't open
it. Rebuild instructions: `worker/scripts/build_demo_pack.py`.
