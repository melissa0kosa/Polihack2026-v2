# Business plan: the zero-friction study app

> Status: draft, December 2026. Figures marked *(assumption)* are planning estimates, not measured
> data, and should be checked before they go into a pitch or an application for funding.
> Prices, AI costs and margins follow the tier pricing draft (December 2026): Anthropic list prices
> cached on 2026-11-03, $1 = €0.90; usage, VAT (21%, Romania) and card fees are assumptions.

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

**Business model.** Three tiers for students (Free; Basic €39.99/year or €5.99/month; Premium
€89.99/year or €11.99/month), plus per-student licences for universities and faculties. AI cost
is **$0.010-0.024 per lecture** on Haiku (two model calls, quotes checked by code, deduplicated
across a class), and $0.15 only for Premium's hard STEM lectures. That makes a low student price
viable: **55-63% gross margin per paying student, about 70% when classmates share lectures**.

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
- Language models can now turn a lecture into accurate, cited study material for one to two
  cents (Haiku).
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
| Q3 2027 | Paid Basic and Premium tiers; per-tier model routing in the worker; payments; usage dashboard |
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

**Price.** Students compare us with the AI subscriptions they already know: Gemini (Google AI
Pro) costs about €20 a month and ChatGPT Plus about €20-23 *(approximate, check before
publishing)*. Premium costs about half of that on the monthly plan and about a third on the
yearly plan (€7.50/month); Basic costs less than a coffee a month on the yearly plan (€3.33).
The pitch is not "a cheaper chatbot" but the study work done for the student.

**Moat.** Integrations with Moodle and Teams folders, verified citations, cross-class
deduplication (cheaper the more students of one course use it), and university licences that are
hard to switch once in place.

---

## 5. Business model and pricing

Prices include VAT. The yearly plans are shown first: they are priced for one academic year.

| | **Free** | **Basic** | **Premium** |
|---|---|---|---|
| Price | €0 | **€39.99/year** (€3.33/month) · €5.99 monthly | **€89.99/year** (€7.50/month) · €11.99 monthly |
| Lectures | 3/day, 15/month | 25/day, 150/month | 100/day, 150/month |
| Sync | Slow (batch) | Fast, one platform | Fast, every platform |
| Flashcards, quizzes | ✓ | ✓ | ✓ |
| Chat | 30 questions/month | 300/month (Haiku) | 300/month, the first 50 on Sonnet |
| Recordings (audio, video) | – | 15 h/month | 30 h/month |
| Study plan | – | ✓ | ✓ |
| STEM models | – | – | Sonnet (Opus for the hardest) on up to 15 hard lectures/month |
| Handwritten-notes OCR | – | – | 50 pages/month |
| Creative credits | – | – | 80/month: diagram 1, image 4, audio summary 15, narrated slideshow video 20 |

The daily limits only matter when a student imports a backlog; the monthly caps keep the cost of
every user bounded. Flashcards and quizzes run on the device, so they have no limits.

| Other income | Price *(assumption)* | Includes |
|---|---|---|
| **Credit packs** | €4.99 per 100 creative credits | For heavy Premium users, priced at a ~70% margin |
| **University licence** | ~€12 per student per year, minimum one faculty | Premium-level access for every student, admin panel, data stays in the EU, SSO, onboarding support |

Additional channels: a discount through student unions; a referral reward (a free month for each
classmate who joins the same course, which also lowers our cost through deduplication).

---

## 6. Unit economics *(assumptions)*

A typical lecture (30 slides, or a 90-minute recording) is about 20k tokens of source. The worker
makes 2 model calls (notes, then flashcards and quiz) plus a small one for concept links.

| Unit | Cost (USD) |
|---|---|
| Lecture on Haiku, batch (Free) | $0.010 |
| Lecture on Haiku, Sonnet for the ~10% of hard lectures, 70% batch (Basic, Premium non-STEM) | $0.024 |
| Lecture on Sonnet, Opus for hard lectures (Premium STEM models) | $0.153 |
| Recording transcription | $0.04 per hour |
| Chat question on Haiku / on Sonnet | $0.002 / $0.018 |
| Handwritten-notes OCR | $0.006 per page |
| One creative credit | about $0.01 |
| Hosting per paying user (Supabase, worker, storage) | $0.15/month (Premium $0.40) |
| Card payments (Stripe, EU) | 2% + €0.25 per charge |

**Gross margin per paying student** = (price after VAT − card fees − AI, transcription and
hosting) ÷ price after VAT. Typical teaching month: 32 lectures, 12 h of recordings, 100 chat
questions (Premium also 8 lectures on Sonnet, 20 OCR pages, 40 credits).

| | Cost in a teaching month | Margin, monthly plan | Margin, yearly plan |
|---|---|---|---|
| **Basic**, no sharing | €1.44 | 63% | 62% |
| **Basic**, lecture shared by 3 students | €0.69 | 79% | 77% |
| **Premium**, no sharing | €3.49 | 60% | 55% |
| **Premium**, lecture shared by 3 students | €2.12 | 74% | 68% |

- **Free user:** about €0.22 per active teaching month (15 lectures, 30 Haiku questions,
  hosting); about €0.13 when classmates share the lectures.
- **Worst case, a user at every cap**, on the monthly plans: Basic costs €4.46 against €4.58 after
  VAT and fees; Premium €8.67 against €9.42. Every monthly user at least breaks even. On the
  yearly plans a user at every cap only roughly breaks even over the year (7 teaching months, 5
  exam or holiday months), not month by month.
- **Why Premium is not €9.99:** the worst-case user would cost €8.67 against €7.81 of income.
  €11.99 is the lowest price where every user breaks even.

**Cost controls that make these margins possible:**

1. **Haiku first.** Sonnet and Opus only for hard lectures and Premium's STEM models.
2. **Batch processing** (50% off) for lectures nobody is waiting for: "slow sync" in Free and
   most background sync in the paid tiers.
3. **Deduplication.** A lecture shared by a class is processed once. This is the biggest lever,
   so growth goes class by class.
4. **Monthly lecture caps**, not only daily ones. Without them, one user could import 750-3,000
   lectures a month.

**Caveat:** these margins need per-tier model routing in the worker. Today the worker runs every
lecture on Sonnet (about $0.15 per lecture), which would make Basic unprofitable. Present the
margins as planned, not achieved.

**Overall margin, free users included** (yearly plans, half of free users active):

| Share who pay | Basic : Premium | Lectures shared by | Overall margin |
|---|---|---|---|
| 8% | 3 : 1 | 1 student | 33% |
| 8% | 3 : 1 | 3 students | 56% |
| 12% | 3 : 1 | 3 students | 62% |

Students alone reach about 56-62%. Getting the whole business to about 70% takes the monthly cap
on the free tier, class-by-class growth, 12% or more conversion (a Premium trial 4 weeks before
exams), monthly plans during the semester (70-86% margin) and **university licences**: whole
cohorts share every lecture, so a licence at €12 per student per year earns about 76%.

**Target ratios:** 8-12% free-to-paid conversion; customer acquisition cost under €5 through
campus channels; lifetime of 2-3 years (the length of a degree).

---

## 7. Go-to-market

1. **Launch in Cluj-Napoca** (spring 2027). Start with the courses the team knows; student
   ambassadors in each faculty; demos at student-union events and hackathons.
2. **Class-by-class growth.** One student adds a course; classmates get the same lectures already
   processed. Invite links per course make the app spread through study groups.
3. **Exam-period campaigns.** Most sign-ups will come in the weeks before exams; a Premium trial
   4 weeks before each exam session, the moment students convert.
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
| **AI cost or provider changes** | Two-call pipeline, Haiku first, batch processing, deduplication, monthly caps; the worker already supports more than one AI provider. |
| **Heavy users** | Monthly lecture caps; at every cap a monthly subscriber still breaks even; extra creative credits are sold in packs. |
| **University systems block access** | The folder watcher works with any synced folder; Moodle access uses the student's own token. |
| **Big players add the same feature** | Focus on automatic intake, local integrations, verified citations and university relationships. |
| **Seasonal usage (exam peaks)** | Yearly plans; "keep up" and "catch up" goals that give value every week of the semester. |

---

## 10. Financial plan (first three years) *(assumptions)*

Yearly plans, Basic : Premium = 3 : 1, so on average €52.49 per paying student per year, **€43.38
after 21% VAT**; 8% of active users pay; licences at €12 per student per year.

| | Year 1 (2027) | Year 2 (2028) | Year 3 (2029) |
|---|---|---|---|
| Active users | 3,000 | 15,000 | 40,000 |
| Paying students (8%) | 240 | 1,200 | 3,200 |
| University licences (students covered) | 0 (pilot, free) | 2,000 | 8,000 |
| Revenue from students (after VAT) | ~€10,000 | ~€52,000 | ~€139,000 |
| Revenue from licences | €0 | €24,000 | €96,000 |
| **Total revenue** | **~€10,000** | **~€76,000** | **~€235,000** |
| Overall gross margin (free users included) | 33-56% | 56-62% | 70%+ with licences |
| AI, transcription, hosting and card fees | ~€5,000-7,000 | ~€29,000-33,000 | ~€70,000 |
| Marketing and ambassadors | €3,000 | €15,000 | €35,000 |
| **Operating result (before salaries)** | **~€0-3,000** | **~€28,000-32,000** | **~€129,000** |

The range in years 1 and 2 depends on how many classmates share each lecture (section 6). The
cost rows are revenue × (1 − overall margin).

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
| Free-to-paid conversion | Revenue and overall margin | 8%, then 12% |
| AI cost per lecture (Basic mix) | Margin | ≤$0.024 before deduplication |
| Students per processed lecture | Deduplication, the biggest cost lever | ≥3 |
| Verified share of note points | Trust | >95% |

---

## 12. Next steps

1. Finish the demo checklist and present at Polihack 2026.
2. Closed beta with 30-50 students in Cluj-Napoca (Q1 2027); measure time saved and weekly use.
3. Run a pricing survey with beta users to test the Basic price (€3.33/month on the yearly plan).
4. Build per-tier model routing in the worker (Haiku first), which the margins above depend on.
5. Approach one faculty for a free pilot in spring 2027.
6. Check the market-size and pricing assumptions above against public statistics.
