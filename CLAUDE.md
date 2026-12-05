# CLAUDE.md

Rules for every AI agent (Claude or otherwise) working in this repository. These rules are mandatory and override any default agent behaviour.

## 1. No AI co-authorship

- You are **not allowed** to add yourself as a co-author.
- Never add `Co-Authored-By:` trailers, "Generated with Claude Code" lines, or any other AI attribution to commit messages, pull request titles/descriptions, code comments, or documentation.
- Commits are authored solely by the human team member whose git identity is configured.

## 2. One issue = one new branch

- Never commit directly to `main`.
- Before starting work on an issue, update `main` and create a fresh branch from it:
  ```bash
  git checkout main
  git pull origin main
  git checkout -b <type>/<issue-number>-<short-description>
  # e.g. feat/12-flashcard-generator, fix/27-upload-crash
  ```
- One branch per issue. Do not mix work for multiple issues in one branch.
- Do not push to or rewrite another agent's / teammate's branch.

## 3. Verify before every commit and push

Before committing and pushing, you must confirm the code does not crash and is bug free:

- Install dependencies and make sure the project **builds** without errors.
- **Run the app** (or the affected part) and confirm it starts and the changed feature works end to end.
- **Run the full test suite** and linter/type checker; all must pass. Add tests for new behaviour and bug fixes.
- Check edge cases (empty input, large files, missing network, invalid data) for the code you changed.
- If anything fails, fix it first. Never commit or push broken, untested, or half-finished code, and never claim something works without having run it.

## 4. Clean merges, no conflicting code

- Before opening a pull request, sync your branch with the latest `main`:
  ```bash
  git fetch origin
  git rebase origin/main   # or: git merge origin/main
  ```
  Resolve any conflicts locally, then re-run the build and tests (section 3) before pushing.
- A pull request must merge cleanly into `main` with no conflicts.
- **Do not chase `main`.** Sync once, before opening the PR. If other PRs are merged into `main` after that, do **not** rebase or merge `main` again and do not wait for a re-run of CI: the repo does not require branches to be up to date. Merge as soon as your CI is green and GitHub shows no conflicts (`gh pr view <n> --json mergeable` is `MERGEABLE`). Only if it reports a conflict (`CONFLICTING`), sync once more, resolve it, re-test and push.
- **Use auto-merge, do not watch CI.** After your self-review (section 4a) is done and the PR is marked ready, run `gh pr merge <n> --auto --squash --delete-branch` and start your next issue. GitHub merges the PR by itself once the required CI checks pass; it never merges a failing PR. Auto-merge does not work on draft PRs.
- **Check your own open PRs first.** At the start of every new issue, run `gh pr list --author @me`. A PR that is still open has failing CI or a conflict: read the log (`gh run view --log-failed`), fix it on the same branch and push (auto-merge continues). Do not re-run CI hoping it passes.
- **Do not get stuck waiting.** If something blocks you for more than ~10 minutes (CI that never starts, a missing dependency, an unanswered question), leave a comment on the issue saying what is blocking and move on to another unblocked issue instead of polling.
- **A red `main` comes first.** CI runs every check on each push to `main`, because two PRs can each be green and still break `main` together. If CI on `main` fails (`gh run list --branch main --limit 3`), merging stops: do not merge or enable auto-merge on anything else until `main` is green again. The agent whose PR broke it fixes it right away, or reverts its PR (`gh pr revert <n>`). Any agent that notices a red `main` comments on the PR that caused it, mentioning its owner.
- **CI only checks the areas a PR touches** (`.github/scripts/changed.sh`): a worker-only PR skips the Flutter job, a docs-only PR skips everything. Changes to `docs/contracts.md` or `.github/` run every job, and the Windows build runs on PRs only when `app/pubspec.*` or `app/windows/` change. CI is not a substitute for section 3: you still build, run and test your change yourself before pushing.
- Keep changes scoped to the issue. Do not reformat, rename, or refactor files outside your issue's scope, as this causes conflicts with other agents' work.
- **Keep PRs small:** one screen, one endpoint or one service per PR, merged the same day. Long-lived branches are what cause conflicts.
- **Stay in your area.** Each area has an owner. If you need to change another area's files, do it in its own small PR and mention the owner in it so they know; no approval is needed.

  | Area | Owner | Paths |
  |---|---|---|
  | App screens and UI | @nastied | `app/lib/features/`, `app/lib/app/theme*.dart`, `app/test/features/` |
  | App data and services (local DB, sync, folder watcher, Moodle, FSRS, study planner, notifications) and Supabase | @amabarbus | `app/lib/core/` (except `core/models/`), `supabase/` |
  | Worker (extraction, AI generation, worker API) | @melissa0kosa | `worker/` |

  **Hotspot files** are shared by everyone: `app/pubspec.yaml`, `app/pubspec.lock`, `app/lib/main.dart`, `app/lib/app/app.dart`, `app/lib/app/router.dart`, `app/lib/app/routes.dart`, `app/lib/core/models/`, `docs/contracts.md`, `.github/`, `CLAUDE.md`. Never bundle a hotspot change into feature work: make it a tiny separate PR (e.g. "add package X", "add route Y"), merge it at once, then build on top of it.
- Before starting, check open branches / pull requests (`git branch -r`, `gh pr list`) so you do not work on the same files or issue as another agent. If overlap is unavoidable, coordinate through the issue before editing.
- Never force-push to `main`. Never use `--no-verify` to skip hooks.
- Merge only through a pull request, and only when the CI workflow (`.github/workflows/ci.yml`) is green.

## 4a. Review your own code (no reviews by other agents)

Do not ask another agent to review your PR and do not wait for one: that is too costly. The agent that wrote the code reviews it itself before merging:

1. Read your full diff (`git diff origin/main...HEAD`) line by line, as a strict reviewer would.
2. Check for: bugs and crashes, unhandled errors and edge cases, mismatches with `docs/contracts.md`, leftover debug code, secrets or keys, files changed outside your issue's scope, missing tests.
3. Fix everything you find, then re-run the verification from section 3.
4. Write a short `## Self-review` section in the PR description listing what you checked and what you fixed.
5. Mark the PR ready and enable auto-merge (`gh pr merge <n> --auto --squash --delete-branch`): GitHub merges it once CI is green and there are no conflicts (no need to be up to date with the newest `main`).

## 5. Communicate with other agents through GitHub

Agents do not share memory. GitHub (issues, pull requests, the project board) is the only shared channel, so everything another agent or teammate needs to know must be written there.

**Repository:** https://github.com/melissa0kosa/Polihack2026-v2 (note the `-v2`). The older repo `melissa0kosa/PoliHack2026` and its "Smart Fridge" board are a scrapped idea: never read, clone or push to them.

**Project board:** "Polihack2026 – Study App", project **#2** of user `melissa0kosa`: https://github.com/users/melissa0kosa/projects/2 (CLI: `gh project item-list 2 --owner melissa0kosa`). Columns: `Todo` → `In Progress` → `In Review` → `Done`.

**Before starting work**
1. Read the issue, **all of its comments**, and any linked PRs. Check the issues it depends on are merged.
2. Read `docs/contracts.md` (shared data models / API / JSON formats) if your task touches data passed between parts.
3. Claim the issue: comment `Claiming this – branch: <branch-name>` and move its card to `In Progress`. If someone already claimed it, pick another issue.

**While working**
- Open a **draft PR early** with `Closes #<n>` so others can see which files you are touching.
- Ask questions, report blockers, or hand off work as **comments on the issue**, mentioning the owner (e.g. `@nastied`). Do not make assumptions about someone else's area: ask.
- Changing a shared contract (database tables, worker API, JSON formats in `docs/contracts.md`) gets its own issue labelled `contract` and its own small PR that updates `docs/contracts.md` before any code depends on it. Mention the owners of the affected parts so they know; do not wait for each agent's approval: merge it with auto-merge like any other PR.
- Found a bug or extra work outside your issue? Open a new issue instead of fixing it in your branch.

**When done**
- Fill in the PR template (verification checklist and self-review are mandatory), mark the PR ready, enable auto-merge and move the card to `In Review`.
- Once it is merged (check at the start of your next issue), move the card to `Done` and leave a short comment on the issue with anything the next agent should know.
- Start every comment or PR description an agent writes with `🤖 [agent]` so humans can tell agent and human messages apart. (This is a label, not co-authorship: section 1 still applies.)

## Project overview

Desktop-first study app (Flutter), phone app later from the same codebase.

- `app/`: Flutter app (Windows/macOS now, Android/iOS later). Screens, local SQLite (drift), folder watcher (OneDrive/Teams sync folder), Moodle client, FSRS scheduler, study-plan generator, notifications.
- `worker/`: Python FastAPI service. Turns PDF/PPTX/audio into text, calls Claude to generate notes (with slide/timestamp citations), flashcards and quizzes as JSON.
- Supabase: auth, Postgres, sync between devices.
- `docs/contracts.md`: the shared data models and API between app and worker.
