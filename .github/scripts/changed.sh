#!/usr/bin/env bash
# Decides whether a CI job has work to do, and writes `run=true|false` to $GITHUB_OUTPUT.
#
#   changed.sh <name> <project-file> <path-regex>
#
# run=false only when BOTH hold:
#   - the area exists (<project-file> is present), and
#   - this is a pull request that changes no file matching <path-regex> and no shared file.
# Pushes to main, manual runs and any error always run the job (fail safe).
set -uo pipefail

name="$1"
project_file="$2"
pattern="$3"
# Files whose change can break any area: run every job.
shared='^(docs/contracts\.md|\.github/)'

out() {
  echo "run=$1" >> "$GITHUB_OUTPUT"
  echo "$name: run=$1 ($2)"
}

if [ ! -e "$project_file" ]; then
  out false "no $project_file yet"
  exit 0
fi

if [ "${GITHUB_EVENT_NAME:-}" != "pull_request" ]; then
  out true "event ${GITHUB_EVENT_NAME:-unknown} runs everything"
  exit 0
fi

# For pull requests the checkout is GitHub's merge commit: its first parent is the current
# main, so this diff is exactly what merging the PR would change.
if ! files=$(git diff --name-only HEAD^1 HEAD 2>&1); then
  out true "could not compute the diff, running to be safe: $(echo "$files" | head -1)"
  exit 0
fi

echo "Changed files:"
echo "$files" | sed 's/^/  /'

if echo "$files" | grep -Eq "$shared"; then
  out true "a shared file changed"
elif echo "$files" | grep -Eq "$pattern"; then
  out true "files in this area changed"
else
  out false "no changes in this area"
fi
