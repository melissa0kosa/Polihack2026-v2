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
- Keep changes scoped to the issue. Do not reformat, rename, or refactor files outside your issue's scope, as this causes conflicts with other agents' work.
- Before starting, check open branches / pull requests (`git branch -r`, `gh pr list`) so you do not work on the same files or issue as another agent. If overlap is unavoidable, coordinate through the issue before editing.
- Never force-push to `main`. Never use `--no-verify` to skip hooks.
- Merge only through a reviewed pull request.
