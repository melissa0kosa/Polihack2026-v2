# Business plan: the zero-friction study app

> Status: draft, December 2026. Figures marked *(assumption)* are planning estimates, not measured
> data, and should be checked before they go into a pitch or an application for funding.

---

## 1. Executive summary

**The problem.** Every week a university student receives new lecture slides, PDFs and recordings
through Moodle and Microsoft Teams. Turning them into something they can study from (notes,
flashcards, practice questions, a plan) takes hours, so most of it is never processed until the
week before the exam.

**The product.** A desktop-first study app (Windows and macOS now, Android and iOS from the same
Flutter code later) that does that work by itself:

- It **picks up every lecture automatically** from the student's Moodle courses and the folders
  Teams/OneDrive sync to their computer. No uploading.
- It turns each lecture (PDF, PPTX, audio recording) into **notes with citations** to the exact
  slide or timestamp, checked against the source, plus **flashcards** and a **quiz**.
- It schedules reviews with **FSRS** (the spaced-repetition algorithm behind Anki) and builds a
  **personalised study plan** from the exam date and the hours the student has.
- Lectures in one language can be studied in another (e.g. Romanian slides, English notes).
- Studying works **offline**; the AI work happens once, in the background.

**The pitch in one line.** *"You go to class, we do the rest."* Tools like NotebookLM and ChatGPT
wait for the student to upload files and ask questions; this app comes to the student.

**Business model.** Freemium subscription for students, plus per-seat licences for universities
and faculties. AI cost is about **$0.01 per lecture** (two model calls, quotes checked by code,
deduplicated across a class), which makes a low student price viable.

**Ask / next step.** Validate with a pilot at one faculty in Cluj-Napoca in the spring 2027
semester, then launch a paid tier in autumn 2027.

---

## 2. Problem and opportunity

| Pain | What students do today | Cost to them |
|---|---|---|
| Lectures arrive in several places (Moodle, Teams, email) | Download by hand, often late | Missed material, time lost hunting for files |
| Slides are not study material | Rewrite notes, make flashcards by hand | Several hours per course per week |
| Recordings are long | Skip them, or rewatch at 2x | Content they never review |
| No plan until the exam is close | Cram the last week | Worse results, stress |
| Lectures in a second language (e.g. Romanian for international students) | Translate piece by piece | Extra hours, misunderstanding |

**Why now.**
- Universities standardised on Moodle and Teams after 2020, so lecture material is digital and
  reachable through an API or a synced folder.
- Language models can now turn a lecture into accurate, cited study material for about a cent.
- Students already pay for or use AI tools; what they lack is one that runs without effort.

---

## 3. Product

### 3.1 What exists today (built during Polihack 2026)

| Area | Status |
|---|---|
| Folder watcher for Teams/OneDrive sync folders, one course per synced library | Built |
| Moodle client: pick a course, its files are processed | Built |
| Worker: PDF, PPTX and audio to text; notes with slide/timestamp citations; flashcards; quizzes | Built |
| Citation checking by code (a point is "verified" only if its quote is in the source) | Built |
| Cross-source duplicate detection (same lecture from Moodle and Teams is processed once) | Built |
| FSRS flashcard scheduling, quizzes with explanations | Built |
| Study plan goals: exam, catch up, keep up, revise; personalised plan (contract v7) | Built |
| Today screen, daily reminders, offline study, account sync through Supabase | Built |
| Chat with your lectures (answers cite the slide) | Built, behind a switch |
| Phone app | Roadmap |

### 3.2 Architecture in short

- **App** (Flutter): local SQLite database, works offline, syncs through Supabase.
- **Worker** (Python, FastAPI): extraction and AI generation. Runs on a free AI tier for the
  demo and on Claude (Haiku / Sonnet, Opus for hard lectures) in production.
- **Supabase**: authentication, Postgres, sync between devices.
- **Privacy by design:** files stay on the student's computer; only extracted text and compressed
  audio are sent to the worker.

### 3.3 Roadmap

| When | Milestone |
|---|---|
| Q1 2027 | Chat switched on; polish from the hackathon; closed beta with 30-50 students |
| Q2 2027 | Faculty pilot (one faculty, one semester); phone app for reviewing on the go |
| Q3 2027 | Paid Pro tier; payments; usage dashboard |
| Q4 2027 | University licence with admin panel; more LMS connectors (Google Classroom, Canvas) |
| 2028 | Shared class decks, exam-period mock exams, more languages, expansion beyond Romania |

---

## 4. Market

### 4.1 Target customers

| Segment | Who | Why they buy |
|---|---|---|
| **Primary: university students** | Bachelor's and master's students using Moodle/Teams | Save hours per week, better exam results |
| **International students** | Students taught in a language that isn't their first (e.g. English-speaking students in Romanian-taught courses) | Study in their own language with citations to the original |
| **Universities and faculties** | Teaching and learning offices, student unions | Retention and pass rates, accessibility, a sanctioned alternative to ad-hoc AI tools |

### 4.2 Market size *(assumption: check against Eurostat and the Romanian Ministry of Education)*

| Level | Definition | Size |
|---|---|---|
| TAM | Tertiary students in the EU | ~18 million |
| SAM | Students at universities using Moodle or Teams, in markets we can reach at first (Romania, then CEE) | ~2 million |
| SOM (3 years) | 2% of SAM as active users, a share of them paying | ~40,000 users |

Romania alone has roughly 550,000 university students *(assumption)*; Cluj-Napoca, with several
large universities, is the launch city.

### 4.3 Competition

| Competitor | What it does | Our difference |
|---|---|---|
| NotebookLM, ChatGPT, Claude | General AI, works on files the student uploads | We collect the files automatically and keep the material up to date every week |
| Quizlet, Knowt, StudyFetch | Flashcards and AI study sets from uploads | Automatic intake, citations checked against the slide, offline, study plan |
| Anki | Best-in-class spaced repetition, all cards made by hand | Same algorithm family (FSRS), cards made for you |
| Notion AI, OneNote | Note-taking with AI help | Built for studying (review, quiz, plan), not for writing |

**Moat.** Integrations with Moodle and Teams folders, verified citations, cross-class
deduplication (cheaper the more students of one course use it), and university licences that are
hard to switch once in place.

---

## 5. Business model and pricing

| Plan | Price *(assumption)* | Includes |
|---|---|---|
| **Free** | €0 | 1 course, up to ~10 lectures/month, flashcards and quizzes, offline study |
| **Pro** | €4.99/month or €34.99/year | Unlimited courses and lectures, audio recordings, chat with lectures, personalised plan, sync across devices |
| **University licence** | €10-15 per student per year, minimum one faculty | Pro for every student, admin panel, data stays in the EU, SSO, onboarding support |

Additional channels: a discount through student unions; a referral reward (a free month for each
classmate who joins the same course, which also lowers our cost through deduplication).

---

## 6. Unit economics *(assumptions)*

Cost per active student per semester:

| Item | Estimate |
|---|---|
| Lectures per semester (5 courses x 2 lectures/week x 14 weeks) | 140 |
| AI generation at ~$0.01 per lecture | ~$1.40 |
| Saving from deduplication (lectures shared by a class are processed once) | -30% to -70% |
| Audio transcription (a share of lectures are recordings) | ~$0.50 |
| Chat (Pro only, average use) | ~$0.50 |
| Hosting (Supabase, worker), per user | ~$0.30 |
| **Total cost per student per semester** | **~$1.50-3.00** |

Revenue per paying student per semester: ~€17 on the yearly plan, ~€30 on the monthly plan.
Gross margin on paying users is above 85%. The real cost driver is free users: the free tier is
capped so that a free user costs under €0.50 per semester.

**Target ratios:** 5-8% free-to-paid conversion; customer acquisition cost under €5 through
campus channels; lifetime of 2-3 years (the length of a degree).

---

## 7. Go-to-market

1. **Launch in Cluj-Napoca** (spring 2027). Start with the courses the team knows; student
   ambassadors in each faculty; demos at student-union events and hackathons.
2. **Class-by-class growth.** One student adds a course; classmates get the same lectures already
   processed. Invite links per course make the app spread through study groups.
3. **Exam-period campaigns.** Most sign-ups will come in the weeks before exams; free Pro trials
   timed for each session.
4. **Faculty pilot to licence.** Use pilot data (time saved, review streaks, exam results) to sell
   a licence to the faculty, then to the university.
5. **Expand** to other Romanian university cities (Bucharest, Iași, Timișoara), then CEE
   universities on Moodle.

---

## 8. Operations and team

| Role | Area |
|---|---|
| App and UI | Screens, design, onboarding, phone app |
| Data and services | Local database, sync, folder watcher, Moodle, FSRS, study planner, Supabase |
| Worker and AI | Extraction, AI generation, citation checking, worker API |

Next hires or partners: a part-time growth/community lead (student ambassador programme) and,
for the university licence, someone with experience selling to universities.

---

## 9. Risks and mitigations

| Risk | Mitigation |
|---|---|
| **Copyright of lecture material** | Files never leave the student's computer; only extracted text is processed, for that student's own study. Generated material is not published. University licences make it explicit with the institution. |
| **Data protection (GDPR)** | EU hosting, row-level security per user, data deletion on sign-out and on request, no training on user data. |
| **AI errors in notes** | Every point cites its slide or timestamp; points whose quote isn't found in the source are not marked verified. |
| **AI cost or provider changes** | Two-call pipeline, deduplication, cheaper models for simple lectures; the worker already supports more than one AI provider. |
| **University systems block access** | The folder watcher works with any synced folder; Moodle access uses the student's own token. |
| **Big players add the same feature** | Focus on automatic intake, local integrations, verified citations and university relationships. |
| **Seasonal usage (exam peaks)** | Yearly plans; "keep up" and "catch up" goals that give value every week of the semester. |

---

## 10. Financial plan (first three years) *(assumptions)*

| | Year 1 (2027) | Year 2 (2028) | Year 3 (2029) |
|---|---|---|---|
| Active users | 3,000 | 15,000 | 40,000 |
| Paying students (6%) | 180 | 900 | 2,400 |
| University licences (students covered) | 0 (pilot, free) | 2,000 | 8,000 |
| Revenue from students | €6,000 | €30,000 | €80,000 |
| Revenue from licences | €0 | €24,000 | €96,000 |
| **Total revenue** | **€6,000** | **€54,000** | **€176,000** |
| AI and hosting costs | €6,000 | €25,000 | €60,000 |
| Marketing and ambassadors | €3,000 | €15,000 | €35,000 |
| **Operating result (before salaries)** | **-€3,000** | **€14,000** | **€81,000** |

Year 1 is funded by the team, hackathon prizes and student-startup grants or incubators
*(e.g. university incubators and EU programmes for student entrepreneurs)*. Salaries become
possible in year 3; an angel or pre-seed round would only be raised to speed up expansion.

---

## 11. Key metrics

| Metric | Why it matters | Target |
|---|---|---|
| Lectures processed without the student doing anything | Proves "zero friction" | >90% of lectures |
| Weekly active students during the semester (not only at exams) | Value outside exam peaks | >40% of users |
| Flashcard reviews per active student per week | Real studying happens | >50 |
| Free-to-paid conversion | Revenue | 5-8% |
| AI cost per lecture | Margin | <$0.01 after deduplication |
| Verified share of note points | Trust | >95% |

---

## 12. Next steps

1. Finish the demo checklist and present at Polihack 2026.
2. Closed beta with 30-50 students in Cluj-Napoca (Q1 2027); measure time saved and weekly use.
3. Run a pricing survey with beta users before setting the Pro price.
4. Approach one faculty for a free pilot in spring 2027.
5. Check the market-size and pricing assumptions above against public statistics.
