# Shared contracts

**Contract version: 13**

Changes in version 13 (issue #400): a Moodle account can be linked to **several Sparq accounts** (e.g. team members sharing one Moodle login). The rule "one Sparq account per Moodle account" and the error `moodle_account_taken` are removed (§2.18). Still at most one live Moodle account per Sparq user. Apps need no change: they never receive `moodle_account_taken` any more.

Changes in version 12 (issue #338): the user's linked Moodle account is stored in Supabase. New table `moodle_accounts` with the Moodle identity only, never the password or the token (§2.18). At most one live row per user, and a Moodle account is linked to at most one Sparq account. Written only through the functions `link_moodle_account` and `unlink_moodle_account`, with the new error `moodle_account_taken`; clients read it (pull only).

Changes in version 11 (issue #312): the knowledge graph in chat. The chat response gets an optional `builds_on` list: the key concepts the cited sources build on, from the course's concept links (§2.16, §3.3). Optional: an app that doesn't know it ignores it.

Changes in version 10 (issue #179): break dates and several close exams. `study_preferences.break_dates` (§2.15). Overlapping plans are generated together with one shared daily budget, with triage when the work doesn't fit, and `study_plans.pinned_lecture_ids` for "Plan it anyway" (§2.11). New reason codes `break_date`, `exam_clash`, `dropped`, `ai_course_weight` (§2.11). Plan advice gets `course_id` and `other_exams` in and `course_weights` out (§3.3).

Changes in version 9 (issue #188): lecture files in cloud storage. A private Supabase Storage bucket `lecture-files` holds the documents (PDF, PPTX) of every source file, uploaded by the app in the background whether or not the lecture is processed (§2.17). `source_files` gets `storage_path` and `stored_at` (§2.2). A device with no local copy downloads the cloud copy to open or process it (§2.2 "Which file is uploaded"). The worker API is unchanged.

Changes in version 8 (issue #173): course knowledge graph. New table `concept_links` between the key concepts of a course's lectures, written by the worker only (§2.16). New worker endpoint `GET /v1/lectures/{lecture_id}/concept-links` (§3.3).

Changes in version 7 (issue #174): personalised study plan. New table `study_preferences`, one row per user, where a missing row means the defaults (§2.15). `study_tasks.actual_minutes`, measured by the app (§2.12). `study_plans.adjustments` (reason codes for why the plan changed) and `advice_text` (§2.11). Reminders use the preferred time from the preferences; the device keeps only on/off (§2.15). Optional worker endpoint `POST /v1/plan/advice` (§3.3).

Changes in version 6 (issue #140): one course can have several sources. New table `course_sources` (§2.13); `courses.source`, `folder_path`, `moodle_site_url` and `moodle_course_id` are deprecated and dropped in a later release (§2.1). Unlink vs remove a source (§2.13). `merge_courses` with `dry_run`, keeping the most-reviewed copy and done study tasks (§2.14). `source_files` get `course_source_id`, and several source files may point to the same lecture (§2.2). Duplicate check across the whole course (§2.2), merging two courses with `merge_courses` (§2.14). Worker: optional `compare_lecture_ids` on upload, new job and lecture status `duplicate` with `duplicate_of` (§2.3, §3.3). Chat uses the sent `lecture_ids` whatever course they were uploaded under (§3.3).

Changes in version 5 (issue #128): new error code `quota_exceeded` with an optional `retry_at` in the error object (§3.6), used for failed jobs (§3.3) and chat `502` (§3.3, §3.5).

Changes in version 4 (issue #93): study plan goals. A plan has a `goal` (`exam` | `catch_up` | `keep_up` | `revise`), `exam_date` is set only for `exam`, and there's a new optional `target_date` (§2.11). The worker API is unchanged.

Changes in version 3 (issue #71): chat with lectures, `POST /v1/courses/{course_id}/chat` (§3.3), status `502` (§3.5), `not_ready` also covers lectures not indexed for chat (§3.6).

Changes in version 2 (issue #27): server-side sync cursor `server_updated_at` (§1), column ownership on `lectures` and new `suggested_title` (§2.3), nullable `estimated_minutes` (§2.3), who writes generated content (§1, §3.3), re-processing soft-deletes old cards and questions (§3.3), nullable FSRS `stability` / `difficulty` and the `card_states` key (§2.7), worker token verification with the project's public keys (§3.1).

This document is the single source of truth for data passed between the Flutter app (`app/`), the Python worker (`worker/`) and Supabase. Code in any part must match it.

Changing anything here needs an issue labelled `contract` (mentioning the owners of the affected parts) and a PR that updates this file **before** any code depends on the change. No approval from each owner is needed (see CLAUDE.md §5).

---

## 1. Conventions

| Topic | Rule |
|---|---|
| JSON field names | `snake_case` everywhere (API, Supabase columns). Dart models map with `@JsonKey`/`fieldRename: FieldRename.snake`; Python uses Pydantic models with the same names. |
| IDs | UUID v4 strings. Created by **whoever creates the row** (the app creates courses, lectures, source files, reviews, plans; the worker creates notes, flashcards, quiz questions). Client-side IDs let the app work offline. |
| Timestamps | ISO 8601 in UTC with `Z`, e.g. `"2026-12-05T14:03:00Z"`. |
| Calendar dates | `YYYY-MM-DD` in the user's local calendar, e.g. exam dates and study-task dates. |
| Durations | Seconds as numbers (`start_sec`, `duration_sec`), minutes as integers for study time (`estimated_minutes`). |
| Languages | BCP-47 codes: `"en"`, `"ro"`, `"ar"`, `"hi"`, … Right-to-left rendering is decided by the app from the code (`ar`, `he`, `fa`, `ur`). |
| Ownership | Every stored row has `user_id` (Supabase auth user id). Row-level security: users only read their own rows. Users write their own rows in every table **except** `notes`, `flashcards` and `quiz_questions`, which they can only read: those are written by the worker with the Supabase service-role key (§3.3). `concept_links` is written by the worker too (§2.16), and `moodle_accounts` only through its two database functions (§2.18). |
| Sync columns | Every syncable table has `created_at`, `updated_at`, `deleted_at` (nullable; soft delete) and `server_updated_at`. Conflict rule: **last `updated_at` wins**. Never hard-delete synced rows. |
| Sync cursor | `server_updated_at` (timestamp) is set by a Supabase trigger on every insert and update. Clients never send it. Pulls use `server_updated_at > last_pulled`, so a row edited offline and pushed later with an older `updated_at` still reaches other devices. |
| Enums | Lowercase `snake_case` strings, exactly as listed below. Unknown values must be handled gracefully (treat as the safest default, log a warning). |

---

## 2. Entities

Fields marked `?` are nullable / optional. Sync columns (`created_at`, `updated_at`, `deleted_at`, `server_updated_at`) and `user_id` exist on every table unless noted and are omitted from the tables below.

### 2.1 Course

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | |
| `name` | string | e.g. "Algorithms and Data Structures" |
| `code` | string? | e.g. "ADS-101" |
| `color` | string? | Hex, e.g. `"#3B82F6"` |

Where a course's files come from is in `course_sources` (§2.13): a course has **zero or more** sources, e.g. one Moodle course and one Teams folder. A course with no source is a manual course.

*Migration in two steps, so older app builds on other devices keep syncing:* **step 1 (v6)** adds `course_sources` and fills it with one row per existing course from `source`, `folder_path`, `moodle_site_url`, `moodle_course_id`. Those columns stay, are still written for a course's first source, and are deprecated: new code reads `course_sources`. **Step 2 (a later release)** drops them.

### 2.2 SourceFile

A file the app found (watched folder, Moodle, manual upload). One source file produces at most one lecture, but **one lecture may have several source files**: the same lecture found in Moodle and in a Teams folder, or as PPTX and as its PDF export.

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | |
| `course_id` | uuid | |
| `course_source_id` | uuid? | The source it was found in (§2.13). `null` for `origin = upload` |
| `lecture_id` | uuid? | Set once a lecture is created for it, or once it is attached to an existing lecture as a duplicate |
| `origin` | enum | `folder` \| `moodle` \| `upload` |
| `file_name` | string | |
| `mime_type` | string | see supported types in §3.2 |
| `size_bytes` | int | |
| `sha256` | string | Hex. Used to skip duplicates and unchanged files |
| `local_path` | string? | Local only, never synced |
| `moodle_file_url` | string? | Without the token |
| `file_modified_at` | timestamp | From the file system / Moodle |
| `storage_path` | string? | Object path in the `lecture-files` bucket (§2.17), `{user_id}/{sha256}`. `null` = not in the cloud (yet) |
| `stored_at` | timestamp? | When the cloud copy was confirmed |

**Duplicates across sources.** The SHA-256 check covers **the whole course**, all its sources together, not one folder or one Moodle course. When a new file has the same `sha256` as a live source file of the course, the app creates the `source_files` row with the **existing** `lecture_id` and creates no lecture. Files with different bytes but the same content (PPTX vs PDF export, re-saved file) are caught by the worker (§3.3, `compare_lecture_ids`).

**Which file is uploaded.** The app uploads a lecture from **any live source file of that lecture that has a local path on this device** (e.g. the Teams copy when the Moodle copy isn't downloaded here). When none has one but a source file has a `storage_path`, the app first downloads the cloud copy (§2.17). `lectures.source_file_id` is the file the lecture was last processed from; when that file is soft-deleted, the app moves `source_file_id` to another live source file of the lecture. A lecture whose source files are all deleted is soft-deleted.

**PPTX and PDF of the same lecture in one import.** The upload queue doesn't start a file while another lecture of the same course with the **same file name without extension** (e.g. `Curs 3.pptx` / `Curs 3.pdf`) is queued or processing. It waits until that one is `ready`, then uploads with it in `compare_lecture_ids`. App behaviour, no API change.

### 2.3 Lecture

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | Created by the app before upload |
| `course_id` | uuid | |
| `source_file_id` | uuid | |
| `title` | string | Initially the file name. The app may replace it with `suggested_title` (or a user edit) |
| `order_index` | int | Position within the course (0-based). Used by the planner to learn lectures in order |
| `status` | enum | `pending` (found, not uploaded) \| `queued` \| `processing` \| `ready` \| `failed` \| `duplicate`. The app sets only `pending` and `queued`; the worker sets the rest. `duplicate`: the worker found the same content in another lecture (`duplicate_of`) and generated nothing. The app then, **in one local write that is pushed together**, points this lecture's source files to `duplicate_of` and sets this lecture's `deleted_at`, so another device never receives a live `duplicate` lecture (older builds read unknown statuses as `pending` and would upload it again). The app never shows `duplicate` lectures |
| `duplicate_of` | uuid? | Set by the worker with `status = duplicate` |
| `job_id` | uuid? | Current worker job |
| `error_code` | string? | See §3.6 when `status = failed` |
| `source_language` | string? | Detected by the worker |
| `output_language` | string | Language the notes and cards are written in (user setting) |
| `slide_count` | int? | For PDF/PPTX |
| `duration_sec` | number? | For audio/video |
| `estimated_minutes` | int? | Study time for a first pass, set by the worker. Formula: `max(15, round(2 * slide_count + 1.5 * duration_sec / 60))`. `null` until processed; the planner uses 45 minutes for unprocessed lectures |
| `processed_at` | timestamp? | |
| `suggested_title` | string? | Better title proposed by the worker |

**Column ownership.** A lecture row is written by both sides, so each side writes only its own columns. Sync pushes only the columns the pushing side owns, so a stale offline edit cannot reset `ready` to `queued`.

| Owner | Columns |
|---|---|
| App | `title`, `order_index`, `output_language`, `course_id`, `source_file_id`, `deleted_at` (also when handling `duplicate`), and `status` only to `pending` / `queued` |
| Worker | `status` from `processing` on, `job_id`, `error_code`, `source_language`, `slide_count`, `duration_sec`, `estimated_minutes`, `processed_at`, `suggested_title`, `duplicate_of` |

### 2.4 Citation (embedded object, not a table)

Points to where something came from in the lecture. **Every generated bullet, card and question has at least one citation.**

| Field | Type | Notes |
|---|---|---|
| `lecture_id` | uuid | |
| `slide` | int? | 1-based slide / PDF page number |
| `start_sec` | number? | Start of the transcript segment |
| `end_sec` | number? | End of the transcript segment |
| `quote` | string? | Short verbatim excerpt from the source, max 200 characters |

Rule: at least one of `slide` or `start_sec` is set. The app shows `slide` as "Slide 12" and `start_sec` as "mm:ss" (or "h:mm:ss").

```json
{ "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00", "slide": 12, "start_sec": 1834.5, "end_sec": 1872.0, "quote": "A heap is a complete binary tree that satisfies the heap property" }
```

### 2.5 Note

One per lecture (per output language). Stored in Supabase as a row with the content in a `jsonb` column `content`.

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | Created by the worker |
| `lecture_id` | uuid | |
| `language` | string | = lecture `output_language` |
| `content` | NoteContent | see below |
| `verified` | bool | `true` if the faithfulness check passed for every bullet |
| `model` | string | e.g. `"claude-sonnet-5-5"` |
| `generated_at` | timestamp | |

`NoteContent`:

| Field | Type |
|---|---|
| `summary` | `{ text: string, citations: Citation[] }`, 3–6 sentences |
| `sections` | `[{ id: string, heading: string, bullets: [{ id: string, text: string, citations: Citation[], verified: bool }] }]` |
| `key_concepts` | `[{ id: string, term: string, explanation: string, example: string?, citations: Citation[] }]` |
| `glossary` | `[{ term: string, definition: string, original_term: string?, citations: Citation[] }]`. `original_term` keeps the term in the source language when notes are translated |
| `exam_topics` | `[{ id: string, topic: string, why: string, citations: Citation[] }]` |

Item `id`s inside `content` are short stable strings (e.g. `"s1"`, `"s1b3"`, `"k4"`) so flashcards and questions can reference concepts.

### 2.6 Flashcard

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | Created by the worker |
| `lecture_id` | uuid | |
| `course_id` | uuid | |
| `front` | string | Question / prompt. Plain text, may contain inline Markdown (`**bold**`, `` `code` ``) |
| `back` | string | Answer, same format |
| `concept_id` | string? | `key_concepts[].id` from the note |
| `bloom_level` | enum | `remember` \| `understand` \| `apply` \| `analyze` \| `evaluate` \| `create` |
| `citations` | Citation[] | |

### 2.7 CardState (FSRS)

Per user and card. Created by the app when a card is first shown; only the app writes it.

| Field | Type | Notes |
|---|---|---|
| `card_id` | uuid | Primary key together with `user_id`. There is no `id` column |
| `state` | enum | `new` \| `learning` \| `review` \| `relearning` |
| `due` | timestamp | |
| `stability` | number? | FSRS. `null` before the first review |
| `difficulty` | number? | FSRS. `null` before the first review |
| `scheduled_days` | int | FSRS |
| `reps` | int | |
| `lapses` | int | |
| `step` | int? | Learning step index (FSRS-6 implementations) |
| `last_review` | timestamp? | |

If the Dart FSRS package uses different internal fields, map them to these columns in `app/lib/core/fsrs/`. Do not change the columns without a contract issue.

### 2.8 ReviewLog

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | |
| `card_id` | uuid | |
| `rating` | int | `1` again, `2` hard, `3` good, `4` easy |
| `state_before` | enum | Same values as `CardState.state` |
| `reviewed_at` | timestamp | |
| `duration_ms` | int | Time to answer |

### 2.9 QuizQuestion

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | Created by the worker |
| `lecture_id` | uuid | |
| `course_id` | uuid | |
| `question` | string | |
| `options` | `[{ id: string, text: string }]` | 4 options, ids `"a"`–`"d"` |
| `correct_option_id` | string | |
| `explanation` | string | Why the answer is right and the most tempting wrong option is wrong |
| `topic` | string | Short topic label, used for "weak topics" |
| `concept_id` | string? | `key_concepts[].id` |
| `bloom_level` | enum | As in Flashcard |
| `difficulty` | enum | `easy` \| `medium` \| `hard` |
| `citations` | Citation[] | |

### 2.10 QuizAttempt

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | |
| `course_id` | uuid | |
| `lecture_id` | uuid? | `null` = whole-course quiz |
| `started_at` | timestamp | |
| `finished_at` | timestamp? | |
| `answers` | `[{ question_id: uuid, chosen_option_id: string, correct: bool, time_ms: int }]` | jsonb |
| `score` | number | 0.0–1.0 |

Weak topics = topics with accuracy < 0.6 over the user's last 3 attempts that include them. Computed by the app.

### 2.11 StudyPlan

One active plan per course. Regenerated by the app (planner, issue #17) when inputs or progress change. Changing the goal updates the same plan.

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | |
| `course_id` | uuid | Unique for non-deleted plans |
| `goal` | enum | `exam` \| `catch_up` \| `keep_up` \| `revise`. Default `exam` |
| `exam_date` | date? | User input. Required when `goal = exam`, null otherwise |
| `target_date` | date? | Optional "caught up by" (`catch_up`) or "revised by" (`revise`). Null for `exam` and `keep_up` |
| `hours_per_day` | `{ mon, tue, wed, thu, fri, sat, sun }` numbers | User input, `0`–`16`, step `0.5`. Goals asked in hours per week are spread over the chosen days |
| `start_date` | date | Usually today |
| `fits` | bool | `false` if the goal can't be met in the available time (`keep_up`: if a week's new material doesn't fit) |
| `required_hours_per_day` | number | Average hours/day needed to meet the goal |
| `generated_at` | timestamp | |
| `adjustments` | `[{ code: string, … }]` | jsonb, default `[]`. Why this version of the plan differs from the plain one: reason codes with numbers, written by the planner at each regeneration (latest only). See below |
| `advice_text` | string? | The AI's 1–2 sentence suggestion from `POST /v1/plan/advice` (§3.3), in the user's output language. `null` without AI. Shown **in addition to** the app's own text and marked as a suggestion |
| `pinned_lecture_ids` | `[uuid]` | jsonb, default `[]`. Lectures the student chose to "Plan it anyway" (issue #179): triage never drops them |

Database checks: `goal` is one of the four values; `exam_date` is not null exactly when `goal = exam`; `target_date` is null when `goal` is `exam` or `keep_up`.

Goals, using the existing task phases and types (§2.12):
- `exam`: as before, learn → review → final, ending the day before `exam_date`.
- `catch_up`: `learn_lecture` for the lectures not learned yet, in course order, by `target_date` (or as the hours allow), then like `keep_up`.
- `keep_up`: each new lecture in the week it appears, plus `review_cards` for due cards. Open-ended.
- `revise`: mostly `review_cards` and `quiz`, weakest topics first, no learn phase, by `target_date` (or open-ended).

**Reason codes in `adjustments`** (issue #174). The app writes its own sentences from these, so the "why the plan changed" note works offline and without AI. Fields not listed for a code are absent. Unknown codes are ignored by the UI (§1, Enums).

| `code` | Fields | Meaning |
|---|---|---|
| `pace` | `factor` (number, 0.5–2.0) | Learning takes this many times the worker's estimate, so learn tasks are scaled by it |
| `skipped_weekday` | `weekday` (`mon` … `sun`, as in `hours_per_day`) | Tasks on this weekday are usually not done, so less is planned on it |
| `hours_mismatch` | `planned_minutes`, `actual_minutes` (ints, per week) | The hours set don't match the time actually studied |
| `behind` | `minutes`, `lecture_id`? | Unfinished work from earlier days, spread over the next free days. `lecture_id` names the lecture for `learn_lecture` and lecture quiz tasks; it is absent for `review_cards` ("unfinished reviews") and whole-course quizzes |
| `weak_lecture` | `lecture_id` | Low quiz score or often-forgotten cards: extra review sessions |
| `strong_lecture` | `lecture_id` | Fewer review sessions |
| `rest_day` | `weekday` | A rest day from the preferences: nothing planned |
| `ai_weight` | `lecture_id`, `factor` (0.5–2.0) | A weight from `POST /v1/plan/advice`, after the planner's limits |
| `break_date` | `date`, `minutes` | A break date from the preferences: nothing planned that day; `minutes` moved to other days |
| `exam_clash` | `course_id`, `date`, `minutes` | Another course (`course_id`) overlaps and takes `minutes` of this `date`'s budget (see "Plans that overlap") |
| `dropped` | `lecture_id`, `reason` (`low_yield` \| `strong`) | Left out because the work doesn't fit. `low_yield`: no exam topics in its note (§2.5); `strong`: quiz score 0.85+ and no lapses. The student can pin it back (`pinned_lecture_ids`) |
| `ai_course_weight` | `course_id`, `factor` (0.5–2.0) | A course weight from `POST /v1/plan/advice`, after the planner's limits |

**Plans that overlap** (issue #179). Plans stay one per course, and each stores only its own tasks. What changes is that the planner **generates every overlapping plan together, in one pass**, so they share the student's real day instead of each assuming all of `hours_per_day` is its own. The result depends only on synced data, so every device makes the same plans.

- **Active days:** a plan is active from `start_date` until the day before `exam_date` (`exam`) or until `target_date` (`catch_up`, `revise`). Without an end date (`keep_up`, open-ended `revise`) it is active every day. Plans overlap on the dates they are both active.
- **Daily budget** on a date: the **largest** `hours_per_day` of that weekday among the plans active that date. `0` on `rest_days` and `break_dates` (§2.15).
- **Split of each day** between the active plans, in this order:
  1. *Last study day before an exam:* at least **70%** of that day's budget goes to that exam (split by required rate if two exams are on the same next day).
  2. *Interleave:* every plan that still has work gets at least one block per day (`session_minutes`, at least 30 min), as far as the budget allows.
  3. *Urgency:* the rest is shared in proportion to each plan's **required rate**: remaining minutes ÷ remaining study days before its end date. Plans without an end date use the minutes due in the next 7 days ÷ 7. An `ai_course_weight` multiplies a plan's rate.
  4. *Ties:* the earlier end date wins, then the course name (case-insensitive), then `course_id`.

  Each plan's phase split (learn / review / final) then runs inside its share as before. When another plan takes part of a date, the plan gets an `exam_clash` reason code.
- **Triage** when a plan's work doesn't fit its share before its end date: lectures are dropped until it fits, in this order: first `strong` lectures without exam topics, then other lectures without exam topics (`low_yield`), then `strong` lectures with exam topics. Lectures that are weak (§2.15), pinned, or already learned are never dropped. Each dropped lecture gets a `dropped` reason code. If it still doesn't fit, `fits = false` as before.

### 2.12 StudyTask

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | |
| `plan_id` | uuid | |
| `date` | date | |
| `phase` | enum | `learn` \| `review` \| `final` |
| `type` | enum | `learn_lecture` \| `review_cards` \| `quiz` \| `mock_exam` |
| `lecture_id` | uuid? | For `learn_lecture` and lecture quizzes |
| `card_count` | int? | For `review_cards` |
| `estimated_minutes` | int | |
| `done_at` | timestamp? | When the task was ticked off |
| `actual_minutes` | int? | Time actually spent (issue #174). **Measured by the app**, not typed by the student: active time on the screens that belong to the task (notes for `learn_lecture`, the review screen for `review_cards`, the quiz for `quiz` / `mock_exam`). It doesn't count pauses over 5 minutes without input, and is capped at 4× `estimated_minutes`. Added up over several visits. `null` = not measured (older app, or done on another device's older build) |

Planner phase split for `exam` (default): learn ~60%, review ~30%, final ~10% of the days until the exam (final phase at least 1 day).

### 2.13 CourseSource

Where a course's lecture files come from. A course has zero or more sources; each source belongs to exactly one course.

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | Created by the app. A course's **first source** has a fixed id: uuid v5 of the course id (as lowercase text) in namespace `6f0b3d2a-6c64-4b8e-9a51-0c6e1d4b7f10`, Postgres `course_first_source_id(course_id)`. The migration backfills it that way, and a device that finds a course without a source (e.g. made by an older build) creates that same row, so two devices never create two sources for one course. Further sources get random ids |
| `course_id` | uuid | |
| `kind` | enum | `folder` \| `moodle` |
| `name` | string | Shown to the user, e.g. "Teams: Linear Algebra - Documents" or "Moodle: Algebră liniară" |
| `folder_path` | string? | `kind = folder`: the watched folder on **this device**. Local only, never synced: another device sees the source without a path and asks the user to pick the folder there |
| `moodle_site_url` | string? | `kind = moodle`, e.g. `"https://moodle.example.edu"` |
| `moodle_course_id` | int? | `kind = moodle` |

Same RLS and sync columns as every other user table (§1).

- A Moodle course (`moodle_site_url`, `moodle_course_id`) is a source of **at most one** live course (database unique index on the live rows). A folder on one device is a source of at most one course too; that one is **checked by the app**, because `folder_path` is never synced. Adding a source that already belongs to another course moves it (and its source files) instead.
- **Unlink on this device** (default when the student removes a folder, e.g. after moving their OneDrive folder or on a second PC): clears `folder_path` on this device only. Nothing is deleted or synced; the source, lectures and cards stay everywhere.
- **Remove from course** (explicit, with a confirmation that says how many lectures and cards go): soft-deletes the source and its source files; lectures with no live source file left are soft-deleted on every device (their cards and review history stay in the database, §1).
- Onboarding: when the subject matches both a Moodle course and a synced folder, the app offers to add **both** as sources of **one** course: it adds a source to an existing course instead of creating a second course and merging.
- Resync of a course runs over all its sources.

### 2.14 Merging two courses

The user can merge course B into course A (e.g. A from Moodle, B from Teams, created before v6). This runs in **one transaction** in the Supabase function `merge_courses(target_course_id uuid, source_course_id uuid, dry_run boolean default false)`, because users cannot write `flashcards` and `quiz_questions` themselves (§1). The function checks that both courses belong to `auth.uid()` and then:

1. moves every `course_sources`, `source_files`, `lectures`, `flashcards`, `quiz_questions`, `quiz_attempts` row of B to A (`course_id = A`);
2. for each pair of lectures whose source files share a `sha256`, keeps the lecture whose flashcards have **more review history** (`card_states` with at least one review; on a tie, A's), points the other one's source files to it and soft-deletes the other lecture with its flashcards and quiz questions;
3. gives the moved lectures `order_index` after A's lectures, in their old order;
4. moves B's **done** `study_tasks` into A's plan (mapped to the kept lecture), so the planner still counts that study time; then soft-deletes B's study plan and course B. A's plan picks up the new lectures on its next refresh.

It returns `{ "moved_lectures": 9, "removed_duplicates": 3, "kept_reviews": 41 }`. With `dry_run = true` it changes nothing and returns the same counts, for the confirmation dialog ("12 lectures move, 3 duplicates removed, your review history is kept"). Lectures with the same content but different bytes are not merged here; the worker reports them as `duplicate` when they are processed again.

Errors (Postgres exception with this message, shown by the app): `course_not_found` (either course missing, deleted or another user's), `same_course` (A = B). The function needs the network; offline, the app disables the action.

### 2.15 StudyPreferences

How the student likes to study (issue #174). **One row per user**, for every plan and course (a per-plan override may come later). **A missing row means all defaults**, so the planner and screens work before the student opens the preferences. The app creates the row the first time a preference is changed. Every field has a default; an unknown enum value falls back to the default.

| Field | Type | Default | Notes |
|---|---|---|---|
| `id` | uuid | | Created by the app. Unique per user for non-deleted rows |
| `session_minutes` | int | `45` | Length of one study block, `15`–`120`, step `5`. The planner splits longer tasks into blocks of this size |
| `break_minutes` | int | `10` | Break between blocks, `0`–`30` |
| `rest_days` | `[string]` | `[]` | jsonb, weekdays `mon` … `sun` (as in `hours_per_day`). Nothing is planned on them, whatever `hours_per_day` says |
| `preferred_time` | string? | `null` | `"HH:MM"`, 24-hour, in the user's local time. When the daily reminder fires. `null` = `"18:00"` |
| `task_order` | enum | `course_order` | `course_order` \| `hardest_first` |
| `mix` | enum | `balanced` | `balanced` \| `more_cards` (more flashcard reviews, fewer re-reads) \| `more_quizzes` (quizzes, especially before an exam) |
| `adapt_to_activity` | bool | `true` | Use pace, skipped weekdays and weak lectures (§2.11 reason codes). `false` = plan only from the inputs |
| `ai_advice` | bool | `false` | Ask the worker for advice (`POST /v1/plan/advice`, §3.3). Opt-in, because it sends a study summary to the AI provider |
| `break_dates` | `[date]` | `[]` | jsonb, `YYYY-MM-DD` (issue #179). Specific days off: nothing is planned on them for any course, whatever `hours_per_day` and `rest_days` say. That day's work moves to other days like missed tasks (at most +50% on a day); `fits = false` when it no longer fits. The app removes dates more than 30 days in the past |

Same RLS and sync columns as every other user table (§1). Database checks: the ranges above; `preferred_time` matches `^([01][0-9]|2[0-3]):[0-5][0-9]$`; `rest_days` has only `mon` … `sun`, each once; `break_dates` are valid dates, each once, at most 120.

**Reminders.** The daily reminder fires at `preferred_time`, so every device uses the same time. Whether reminders are **on** stays a local setting per device (Settings), so a student can turn them off on one PC only. The time picker moves from Settings to the preferences.

**What the planner learns from activity** (when `adapt_to_activity`). This uses local data only and makes no AI call:
- **pace**: `actual_minutes / estimated_minutes` over the last 20 done `learn_lecture` tasks that have `actual_minutes`, clamped to 0.5–2.0. Not used with fewer than 3 such tasks.
- **skipped weekdays**: over the last 4 weeks, a weekday on which fewer than 30% of the planned tasks got done, with at least 3 planned days.
- **weak / strong lectures**: weak = best quiz score below 0.6 over the last 3 attempts, or flashcards with an average of 2+ lapses (§2.7); strong = quiz score 0.85+ and no lapses.
- **missed tasks**: tasks with a past `date` and no `done_at` move to the next days that have free time, at most +50% on any one day.

### 2.16 ConceptLink

A link between two key concepts (`notes.content.key_concepts[].id`, §2.5) of one course, inside one lecture or across two of its lectures (issue #173). The course's concept map is drawn from these. **Written by the worker only** (service key, §1); clients can only read them (RLS `select` by `user_id`).

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | Stable: derived from `from_lecture_id`, `from_concept_id`, `to_lecture_id`, `to_concept_id`, `type`, so reprocessing writes the same row. Upserts are on `id` |
| `course_id` | uuid | |
| `from_lecture_id` | uuid | The lecture that **owns** the link: reprocessing it soft-deletes its old links and writes new ones |
| `from_concept_id` | string | `key_concepts[].id` in that lecture's note |
| `to_lecture_id` | uuid | Same as `from_lecture_id` for a link inside one lecture; an earlier lecture of the course for `same_as` |
| `to_concept_id` | string | `key_concepts[].id` in that lecture's note |
| `type` | enum | `prerequisite` (`from` must be understood before `to`) \| `part_of` (`from` is a component of `to`) \| `related` \| `same_as` (the same concept in two lectures) |
| `evidence` | Citation? (§2.4) | Where the lecture states the link, with a verbatim quote the worker checked; `null` when the lecture implies it |

Plus the sync columns of every user table (§1): `user_id`, `created_at`, `updated_at`, `deleted_at`, `server_updated_at`.

- **How links are made.** Inside a lecture: one call to a fast model, after the flashcards, on the lecture text, naming links between the note's own concepts (at most 3 per concept, one per pair, never a concept to itself). Across lectures: each concept is matched with the course's earlier `ready` lectures, by the same term or by embedding similarity, giving at most one `same_as` per concept, with no model call. Failing to make links never fails the lecture; it just has none.
- **Dangling ids.** A note is regenerated when its lecture is reprocessed, so a link from another lecture may point at a `to_concept_id` that no longer exists. Clients skip such links, and links to lectures that are not `ready`.
- **Deleted lectures.** When a lecture is soft-deleted, its links on both sides are soft-deleted too (database trigger).
- **Drawing (app).** `same_as` concepts are one node listing every lecture that has the concept; `prerequisite` is an arrow, `related` a line, `part_of` a dashed line into the bigger concept.

### 2.17 Lecture files in cloud storage

The files themselves (issue #188), so a lecture opens and can be processed on every device, even if it was never processed. Only metadata is in `source_files`; the bytes are in **Supabase Storage**.

- **Bucket:** `lecture-files`, **private**. Object path `{user_id}/{sha256}`: identical bytes are stored once, even when found in Moodle and in a Teams folder. Storage RLS: a user can read, write and delete only objects under their own `{user_id}/` folder. No public URLs.
- **What is uploaded (v1):** documents the worker accepts (§3.2: PDF, PPTX) of **live** source files, at most **50 MB** each. Audio and video are not uploaded in v1. Larger files and other types stay "only on this device".
- **When:** the app uploads in the background **independently of processing**, as soon as a file is found (folder watcher, Moodle download), so the cloud copy exists even when processing fails, waits for the AI limit or never starts. Before uploading, it checks whether `{user_id}/{sha256}` already exists; if so it only sets `storage_path`. After a confirmed upload it sets `storage_path` and `stored_at` on every live `source_files` row of the user with that `sha256`, and they sync as usual. Failures retry with backoff; offline waits.
- **Switch (per device, local, not synced):** "Upload lecture files to the cloud", **on by default**. Turning it off stops new uploads from this device; it does not delete cloud copies.
- **Status for the UI (app, derived):** *in the cloud* (`storage_path` set) · *uploading* / *waiting* (offline or switch off) / *failed* (core stream, local only) · *only on this device* (no `storage_path`, local copy here) · *too large or not a document* (rules above).
- **Opening and processing on another device:** the app downloads the object into its own data folder; the sign-out wipe removes those copies.
- **Deleting:** when the last live `source_files` row of the user with that `sha256` is soft-deleted, the app deletes the object. Deleting the account deletes the user's whole folder.
- **Worker:** unchanged in v1 (the app still uploads the bytes in `POST /v1/lectures`). Later, the app may send the `storage_path` instead, and the worker downloads it with the service key (its own contract change).

### 2.18 MoodleAccount

The Moodle account a Sparq user has linked (issue #338), so every device and the server know which Moodle account belongs to which Sparq account. **Identity only:** the password is never stored anywhere, and the Moodle **token never leaves the device**: it stays in the OS credential store (Windows Credential Manager, macOS Keychain). Another device still signs in to Moodle once to get its own token.

| Field | Type | Notes |
|---|---|---|
| `id` | uuid | Created by `link_moodle_account` |
| `site_url` | string | Normalised the way the app does it: `https` added when missing, no query, fragment, trailing slash or `/login/index.php`, lower-case host, e.g. `"https://moodle.example.edu"` |
| `site_name` | string? | From Moodle's site info |
| `moodle_user_id` | int | Moodle's `userid` on that site |
| `username` | string | The Moodle username the user signed in with |
| `full_name` | string? | Moodle's `fullname` |
| `linked_at` | timestamp | When it was (last) linked |

Plus `user_id` and the sync columns (§1).

- **One per user.** At most one live row per `user_id` (unique index on live rows): the app supports one Moodle connection at a time. Linking another Moodle account replaces the user's row (the old one is soft-deleted).
- **Shared Moodle accounts are allowed** (v13). Several Sparq accounts may each have a live row for the same `(site_url, moodle_user_id)`. (v12 refused this with `moodle_account_taken`; that error no longer exists.)
- **Written only through two functions** (security definer, in one transaction, checking `auth.uid()`), never by a normal sync push, because a cross-user check can't be an upsert and a rejected push would retry forever. RLS: users can only `select` their own rows; there are no insert, update or delete policies.
  - `link_moodle_account(site_url text, site_name text, moodle_user_id int, username text, full_name text) returns moodle_accounts`: normalises nothing (the app sends the normalised URL) but compares the host case-insensitively. When the user already has this same account live, it updates `site_name`, `username`, `full_name` and `linked_at` and keeps the `id`. Otherwise it soft-deletes the user's live row, if any, and inserts a new one. Errors (Postgres exceptions with these messages): `invalid_request` (empty `site_url` or `username`, `moodle_user_id` < 1), `unauthorized` (no signed-in user).
  - `unlink_moodle_account() returns void`: soft-deletes the user's live row; does nothing when there is none.
- **When the app calls them.**
  - **Moodle sign-in** (Sources, onboarding): after Moodle accepts the username and password and the site info is read, and **before** the token is stored. Without a Sparq session (local-only app) or when Supabase can't be reached, the sign-in still succeeds and the link is made later (next point).
  - **Pending links:** at start-up and after each sync round, when this device has a Moodle token but the user has no live row for that account, the app links it. This also covers devices connected before v12, and devices that v12 paused with `moodle_account_taken`: they link at their next start.
  - **Disconnecting Moodle** on a device calls `unlink_moodle_account()` (when signed in) after deleting the token. Other devices keep their own token until they disconnect too; their next start re-links the account (previous point).
  - **Deleting the Sparq account** deletes the rows (foreign key to `auth.users` with `on delete cascade`).
- **Sync.** The table is pulled like every other table (pull only, like `notes`), so each device knows the linked account, e.g. to pre-fill the site address and username on the Moodle sign-in form.

---

## 3. Worker HTTP API

Base path `/v1`. JSON responses use `Content-Type: application/json`.

### 3.1 Authentication

Every request except `GET /health` sends `Authorization: Bearer <Supabase access token>`. Missing or invalid token → `401 unauthorized`.

Supabase signs access tokens with an asymmetric key (`ES256` on new projects). The worker verifies them against the project's public keys at `<SUPABASE_URL>/auth/v1/.well-known/jwks.json`:

- Keys are cached; a token with an unknown `kid` refetches the key set once, so key rotation works.
- Only asymmetric algorithms from the key set are accepted (`ES256`, `RS256`), never `none` or an algorithm picked by the token.
- Checks `aud = "authenticated"`, `iss = <SUPABASE_URL>/auth/v1` and `exp` (30 s leeway), then uses `sub` as `user_id`.
- Local development only: if `SUPABASE_JWT_SECRET` is set, `HS256` tokens signed with it are also accepted (the local `supabase start` stack may issue those). It stays empty for the hosted project.

### 3.2 Supported files

| Kind | MIME types | Max size |
|---|---|---|
| PDF | `application/pdf` | 50 MB |
| PowerPoint | `application/vnd.openxmlformats-officedocument.presentationml.presentation` | 50 MB |
| Audio | `audio/mpeg`, `audio/mp4`, `audio/ogg`, `audio/wav` | 200 MB |
| Video | `video/mp4` | 200 MB |

For video the app **should** extract audio locally with ffmpeg (mono, 16 kHz, Opus/OGG or MP3) and upload the audio instead. The worker deletes uploaded media after processing; only text and slide images are kept.

### 3.3 Endpoints

| Method & path | Purpose |
|---|---|
| `GET /health` | Liveness check. No auth |
| `POST /v1/lectures` | Upload a file and start processing |
| `GET /v1/jobs/{job_id}` | Processing status |
| `GET /v1/lectures/{lecture_id}/notes` | The Note |
| `GET /v1/lectures/{lecture_id}/flashcards` | Flashcards |
| `GET /v1/lectures/{lecture_id}/quiz` | Quiz questions |
| `GET /v1/lectures/{lecture_id}/concept-links` | The lecture's concept links (§2.16), for demo mode and offline |
| `GET /v1/lectures/{lecture_id}/slides/{slide}` | Slide image (PNG), for citation previews |
| `POST /v1/plan/advice` | Optional AI advice for the study plan (issue #174) |

Generated content (notes, flashcards, quiz questions, the worker-owned lecture columns from §2.3) is **written by the worker to Supabase with the service-role key**, always with `user_id` = the token's `sub` and only for rows of that lecture. The token is checked once at upload, so a long job does not fail when the user's token expires. The GET endpoints read it back so the app can fetch it right after a job finishes without waiting for sync. The app stores it in its local DB.

#### `GET /health` → `200`

```json
{ "status": "ok", "contract_version": 8 }
```

#### `POST /v1/lectures` → `202`

`multipart/form-data` with two parts:

- `file`: the file
- `metadata`: JSON string:

```json
{
  "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
  "course_id": "9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b",
  "title": "Lecture 5 - Heaps and priority queues.pdf",
  "order_index": 4,
  "output_language": "en",
  "source_language": "auto",
  "compare_lecture_ids": ["0015abfe-2fec-532b-b597-6af72d7fcc92", "7a3c9e10-4b2d-4f6a-8c1e-5d9b0a2f3e4c"]
}
```

`compare_lecture_ids` (optional, at most 200): the course's other live lectures that are `ready` (lectures still in progress are not compared; the upload queue's same-name rule in §2.2 covers the PPTX + PDF case). Before any AI call, the worker compares the extracted text of the new file with those of these lectures it has processed for this user. If at least 90% of the new file's slides (or, for recordings, of its transcript) match one of them, ignoring title, agenda and "Questions?" slides that appear in every lecture, the job ends with `status = duplicate` and `duplicate_of` set, with no AI calls and nothing written except the lecture's worker columns. Omitted or empty: no comparison.

Response:

```json
{
  "job_id": "e2a1c9b8-7d6f-4e5a-9b8c-1d2e3f4a5b6c",
  "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
  "status": "queued"
}
```

Uploading again with the same `lecture_id` re-processes the lecture. The worker **soft-deletes** the old flashcards and quiz questions (sets `deleted_at`) and inserts new ones, so `card_states` and `review_logs` keep valid references; the app hides soft-deleted rows. The note for that lecture and language is replaced.

#### `GET /v1/jobs/{job_id}` → `200`

```json
{
  "job_id": "e2a1c9b8-7d6f-4e5a-9b8c-1d2e3f4a5b6c",
  "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
  "status": "processing",
  "stage": "generating_notes",
  "progress": 0.55,
  "error": null,
  "duplicate_of": null
}
```

- `status`: `queued` \| `processing` \| `ready` \| `failed` \| `duplicate` (same values the app stores in `Lecture.status`)
- `duplicate_of`: the lecture with the same content when `status = duplicate`, else `null`. The app then sets this lecture's source files' `lecture_id` to `duplicate_of` and soft-deletes this lecture. The GET result endpoints return `404` for a `duplicate` lecture
- `stage`: `queued` \| `extracting` \| `transcribing` \| `generating_notes` \| `generating_cards` \| `saving` \| `done`
- `progress`: 0.0–1.0, approximate
- `error`: `null` or an error object (§3.6) when `status = failed`: `{ "code": "...", "message": "..." }`, plus `retry_at` for `quota_exceeded`

The app polls every 3 s while the lecture is visible, otherwise every 15 s.

#### `GET /v1/lectures/{lecture_id}/notes` → `200`

Returns the lecture metadata set by the worker together with the Note.

```json
{
  "lecture": {
    "id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
    "suggested_title": "Heaps and Priority Queues",
    "source_language": "ro",
    "output_language": "en",
    "slide_count": 34,
    "duration_sec": null,
    "estimated_minutes": 68
  },
  "note": {
    "id": "1f2e3d4c-5b6a-4978-8695-a4b3c2d1e0f9",
    "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
    "language": "en",
    "verified": true,
    "model": "claude-sonnet-5-5",
    "generated_at": "2026-12-05T14:03:00Z",
    "content": {
      "summary": {
        "text": "This lecture introduces binary heaps and how they implement priority queues efficiently.",
        "citations": [{ "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00", "slide": 2 }]
      },
      "sections": [
        {
          "id": "s1",
          "heading": "What is a heap?",
          "bullets": [
            {
              "id": "s1b1",
              "text": "A binary heap is a complete binary tree where each parent is smaller than or equal to its children (min-heap).",
              "citations": [{ "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00", "slide": 5, "quote": "Un heap este un arbore binar complet" }],
              "verified": true
            }
          ]
        }
      ],
      "key_concepts": [
        {
          "id": "k1",
          "term": "Heap property",
          "explanation": "Every parent node is ordered relative to its children, so the minimum (or maximum) is always at the root.",
          "example": "In [1, 3, 2, 7, 4], every parent at index i is <= its children at 2i+1 and 2i+2.",
          "citations": [{ "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00", "slide": 6 }]
        }
      ],
      "glossary": [
        {
          "term": "Sift-down",
          "definition": "Moving a node down the tree until the heap property holds again.",
          "original_term": "cernere în jos",
          "citations": [{ "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00", "slide": 14 }]
        }
      ],
      "exam_topics": [
        {
          "id": "e1",
          "topic": "Time complexity of insert and extract-min",
          "why": "The lecturer said this is asked every year.",
          "citations": [{ "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00", "slide": 30 }]
        }
      ]
    }
  }
}
```

#### `GET /v1/lectures/{lecture_id}/flashcards` → `200`

```json
{
  "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
  "flashcards": [
    {
      "id": "7a8b9c0d-1e2f-4a3b-8c4d-5e6f7a8b9c0d",
      "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
      "course_id": "9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b",
      "front": "What is the time complexity of `extract-min` in a binary heap?",
      "back": "**O(log n)**: remove the root, move the last element to the root, then sift it down.",
      "concept_id": "k1",
      "bloom_level": "understand",
      "citations": [{ "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00", "slide": 18 }]
    }
  ]
}
```

#### `GET /v1/lectures/{lecture_id}/concept-links` → `200`

The links **owned** by this lecture (§2.16). An empty list when it has none (lectures processed before v8, or making links failed). `409 not_ready` while the lecture is not `ready`, like the other result endpoints.

```json
{
  "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
  "links": [
    {
      "id": "6a1f2b3c-4d5e-5f60-8a7b-9c0d1e2f3a4b",
      "course_id": "9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b",
      "from_lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
      "from_concept_id": "k1",
      "to_lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
      "to_concept_id": "k2",
      "type": "prerequisite",
      "evidence": {
        "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
        "slide": 6,
        "start_sec": null,
        "end_sec": null,
        "quote": "Sift up: while x < parent, swap x with its parent"
      }
    }
  ]
}
```

#### `GET /v1/lectures/{lecture_id}/quiz` → `200`

```json
{
  "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
  "questions": [
    {
      "id": "0c9b8a7d-6e5f-4a3b-9c2d-1e0f9a8b7c6d",
      "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00",
      "course_id": "9d1e7a40-2c3b-4e5f-8a9b-0c1d2e3f4a5b",
      "question": "Where is the smallest element stored in a min-heap?",
      "options": [
        { "id": "a", "text": "At the root" },
        { "id": "b", "text": "In the last leaf" },
        { "id": "c", "text": "In the leftmost leaf" },
        { "id": "d", "text": "It can be anywhere" }
      ],
      "correct_option_id": "a",
      "explanation": "The heap property makes every parent <= its children, so the minimum is at the root. The leftmost leaf is tempting because of BST intuition, but heaps are not search trees.",
      "topic": "Heap property",
      "concept_id": "k1",
      "bloom_level": "remember",
      "difficulty": "easy",
      "citations": [{ "lecture_id": "4b6f0c2e-8a1d-4f3b-9c7e-2d5a6b8e1f00", "slide": 6 }]
    }
  ]
}
```

#### `GET /v1/lectures/{lecture_id}/slides/{slide}` → `200`

`image/png`, max 1600 px wide. `404 not_found` if the slide does not exist or the lecture has no slides.

#### `POST /v1/courses/{course_id}/chat` → `200`

Answers a question from the user's own processed lectures of the course, with citations (issue #71). The worker keeps **no chat history**: the app stores the conversation locally (not synced) and sends the recent turns with every request.

Request:

```json
{
  "messages": [
    { "role": "user", "content": "What are the four deadlock conditions?" },
    { "role": "assistant", "content": "Mutual exclusion, hold and wait, no preemption and circular wait [1]." },
    { "role": "user", "content": "How does prevention use them?" }
  ],
  "lecture_ids": ["0015abfe-2fec-532b-b597-6af72d7fcc92"],
  "output_language": "en"
}
```

| Field | Rules |
|---|---|
| `messages` | 1–12 items, oldest first; `role` is `user` or `assistant`; the last one must be `user`; `content` 1–4000 characters. The app sends the last 12 turns and cuts longer messages before sending |
| `lecture_ids` | The lectures to answer from. **The app always sends them**: the course's live (`deleted_at` null), `ready` lectures from its local database, or one lecture for "ask this lecture". At most 100. `null` means every lecture the worker has for this course and user (fallback only: the worker does not know about lectures deleted in the app). Since v6 the worker uses the sent lectures of this user **whatever `course_id` they were uploaded under**, so lectures moved by `merge_courses` (§2.14) still work |
| `output_language` | BCP-47 language of the answer, whatever the language of the lectures or the question. Until there is a user setting, the app sends the course's lecture language or `en` |

Response:

```json
{
  "answer": "Prevention makes deadlock impossible by breaking one of the four conditions in advance [1], for example numbering resources so circular wait cannot form [2].",
  "citations": [
    { "lecture_id": "0015abfe-2fec-532b-b597-6af72d7fcc92", "slide": null, "start_sec": 31.2, "end_sec": 74.0, "quote": "If you break any one of these four conditions, deadlock becomes impossible." },
    { "lecture_id": "0015abfe-2fec-532b-b597-6af72d7fcc92", "slide": null, "start_sec": 74.0, "end_sec": 112.5, "quote": "we give every resource a number, and processes must always request resources in increasing order" }
  ],
  "grounded": true,
  "model": "gemini-3.7-flash",
  "builds_on": [
    { "lecture_id": "0015abfe-2fec-532b-b597-6af72d7fcc92", "concept_id": "k2", "term": "Resource allocation graph", "link": "prerequisite" }
  ]
}
```

- `builds_on` (v11, optional, 0–3 items, may be absent): key concepts the answer's cited sources **build on**, found by following the course's concept links (§2.16) from the concepts whose citations point into the cited sources. `link` is how: `prerequisite` (must be understood first), `part_of` (the cited concept is a part of it) or `same_as` (the same concept, taught in an earlier lecture). `lecture_id` + `concept_id` name a key concept of that lecture's note (`key_concepts[].id`, §2.5); `term` is its term, for display. A foundation is listed even when a cited source teaches it too (the answer may cite both a concept and what it builds on). The worker also gives the model those concepts' source passages, so the answer can explain the foundation; any part of the answer that uses them cites them as usual. Empty when `grounded` is `false`, or when the lectures have no concept links (processed before v8, or building the links failed). The app shows each as a chip that opens that lecture's notes, and skips items for lectures it does not have.
- `answer`: Markdown. A marker `[n]` refers to `citations[n-1]`. The worker only returns markers that have a citation; the app shows any other `[n]` (or one inside a code span) as plain text.
- `citations`: §2.4 objects, each with `slide` or `start_sec`/`end_sec` set and a `quote` of at most 200 characters, checked against the lecture text. A citation to a lecture the app does not have locally is shown as plain text.
- `grounded`: `false` when the lectures do not cover the question. The answer then says so instead of guessing, and `citations` is empty.
- `model`: for display and debugging only.

The worker answers within 50 seconds or returns `502` (the app waits up to 60 s). Errors: `400 invalid_request` (message rules above), `404 not_found` (no ready lectures of this course and user among `lecture_ids`), `409 not_ready` (lectures exist but none is indexed for chat yet, e.g. processed before chat existed: re-process them), `502 generation_failed` (the model was unavailable after retries).

#### `POST /v1/plan/advice` → `200`

Optional (issue #174): called only when `study_preferences.ai_advice` is on, at most **once per plan per day**, after the planner's own adjustments. The app sends a **short summary with no file content**. The worker keeps nothing, and has no other state for this. The planner stays in charge: it clamps every weight, ignores unknown lecture ids, and on any error or timeout keeps the plan without advice.

Request (`application/json`):

```json
{
  "course_id": "9a1e…",
  "goal": "exam",
  "days_left": 12,
  "output_language": "en",
  "pace": 1.4,
  "weekday_done_rate": { "mon": 0.2, "tue": 0.9, "wed": 0.8, "thu": 0.7, "fri": 0.5, "sat": 1.0, "sun": 0.0 },
  "preferences": { "session_minutes": 45, "task_order": "course_order", "mix": "balanced" },
  "lectures": [
    { "lecture_id": "5d0c…", "title": "Curs 4: Heaps", "learned": true, "quiz_score": 0.5, "avg_lapses": 2.3, "planned_minutes": 90 }
  ],
  "other_exams": [
    { "course_id": "77b2…", "course_title": "Operating Systems", "exam_date": "2026-12-18", "remaining_minutes": 420, "avg_quiz_score": 0.8 }
  ]
}
```

| Field | Notes |
|---|---|
| `course_id` | The plan's course (v10). Lets `course_weights` refer to it |
| `goal` | As `study_plans.goal` |
| `days_left` | int? Days until `exam_date` / `target_date`; `null` when open-ended |
| `pace` | number? As the `pace` reason code; `null` when unknown |
| `weekday_done_rate` | Share of planned tasks done per weekday over the last 4 weeks, 0.0–1.0; `null` for a weekday with nothing planned |
| `lectures` | 1–100 items. `quiz_score` (best of the last 3 attempts) and `avg_lapses` may be `null`. `title` is the lecture title only |
| `other_exams` | v10, optional, 0–10 items: the other plans that overlap this one (§2.11), as a summary only. `avg_quiz_score` may be `null`. Absent or `[]` when nothing overlaps |

Response:

```json
{
  "weights": [ { "lecture_id": "5d0c…", "factor": 1.5 } ],
  "course_weights": [ { "course_id": "9a1e…", "factor": 1.3 } ],
  "advice_text": "You're behind on Heaps and rarely study on Mondays, so two Heaps sessions moved to the weekend."
}
```

| Field | Notes |
|---|---|
| `weights` | 0 or more, one per lecture at most, `factor` 0.5–2.0 (more or less review time for that lecture). Lectures not listed keep `1.0` |
| `course_weights` | v10, optional, 0 or more, one per course at most: `course_id` must be the request's `course_id` or one of `other_exams`, `factor` 0.5–2.0. Multiplies that plan's required rate when the day is split (§2.11). Unknown ids are dropped by the worker and ignored by the planner |
| `advice_text` | 1–2 sentences, at most 300 characters, in `output_language`. Stored in `study_plans.advice_text`. May explain the split, e.g. "Algorithms is in 2 days and you're weaker there, so today is 70% Algorithms" |

The worker answers within 20 seconds (the app waits up to 30 s). It uses the fast tier. Errors: `400 invalid_request`, `401 unauthorized`, `502 generation_failed`, or `502 quota_exceeded` with `retry_at` (§3.6). After `quota_exceeded` the app doesn't ask again before `retry_at`.

### 3.4 Generation targets

| Item | Per lecture |
|---|---|
| Note sections | 3–8, each 2–8 bullets |
| Key concepts | 4–12 |
| Flashcards | 10–20 |
| Quiz questions | 8–12, mixed difficulty, at least 30% at `apply` level or higher |

### 3.5 Status codes

| Code | When |
|---|---|
| `200` | OK |
| `202` | Upload accepted, job queued |
| `400` | Invalid request (bad metadata JSON, missing part) |
| `401` | Missing or invalid token |
| `404` | Unknown job, lecture or slide, or belongs to another user |
| `409` | Results requested before the lecture is `ready`, or chat asked about lectures not indexed yet |
| `413` | File too large |
| `415` | Unsupported file type |
| `500` | Unexpected worker error |
| `502` | Chat or plan advice: the model was unavailable after retries (`generation_failed`), or its quota is used up (`quota_exceeded` with `retry_at`) |

### 3.6 Error format

All non-2xx responses:

```json
{ "error": { "code": "unsupported_file_type", "message": "Only PDF, PPTX, MP3, MP4, OGG and WAV files are supported." } }
```

| `code` | Meaning |
|---|---|
| `invalid_request` | Malformed metadata or missing field |
| `unauthorized` | Bad or missing token |
| `not_found` | Unknown or not owned resource |
| `not_ready` | Lecture still processing, or (chat) not indexed for chat yet |
| `file_too_large` | Above the limits in §3.2 |
| `unsupported_file_type` | MIME type not in §3.2 |
| `extraction_failed` | Could not read the file (corrupt, password-protected) |
| `transcription_failed` | Speech-to-text failed |
| `generation_failed` | Claude call failed or output did not validate after retries |
| `quota_exceeded` | The AI provider's quota is used up (daily or per-minute). Not the file's fault: retry after `retry_at` |
| `internal_error` | Anything else |

`message` is human-readable English; the app shows its own localized text based on `code`.

For `quota_exceeded` the error object also has `retry_at` (ISO 8601 UTC), when the worker expects the quota back: for Gemini's daily quota the next midnight US Pacific time, for a per-minute limit the provider's suggested delay or about a minute. `retry_at` is absent for every other code. Example:

```json
{ "error": { "code": "quota_exceeded", "message": "The AI's daily limit is used up.", "retry_at": "2026-12-06T08:00:00Z" } }
```

A job that fails this way has `status = failed` with this error object in `error` (§3.3), like any other failure; the lecture's `error_code` is `quota_exceeded`. The app puts the lecture back in its queue and uploads it again after `retry_at`. Older workers report quota problems as `generation_failed`, so the app keeps recognising those by their message as a fallback.

---

## 4. Where each part lives

| Contract item | Dart (app) | Python (worker) | Supabase |
|---|---|---|---|
| Entities §2 | `app/lib/core/models/` | `worker/app/models.py` (Pydantic) | `supabase/migrations/` |
| Worker API §3 | `app/lib/core/worker_client/` | `worker/app/api/` | – |
| File storage §2.17 | `app/lib/core/sync/` | – | bucket `lecture-files` + storage policies in `supabase/migrations/` |
| Moodle account §2.18 | `app/lib/core/moodle/`, `app/lib/core/sync/` | – | table and functions in `supabase/migrations/` |

Table names in Supabase: `courses`, `source_files`, `lectures`, `notes`, `flashcards`, `card_states`, `review_logs`, `quiz_questions`, `quiz_attempts`, `study_plans`, `study_tasks`, `study_preferences`, `concept_links`, `moodle_accounts`. Local-only fields (`folder_path`, `local_path`) are not created in Supabase.
