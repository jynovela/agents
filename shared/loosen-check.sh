#!/usr/bin/env bash
# Fails when an uncommitted change to a check script could make it pass more
# than before. A standing approval for check fixes covers only changes that
# pass this: they may tighten a check or fix how it reads its input, never
# drop a failure or end it early.
#
# Usage: .agents/shared/loosen-check.sh
# Reads the uncommitted changes (against HEAD) to check scripts and their
# tools. Exit code 0 means none of them loosens a check.

set -uo pipefail
. "$(dirname "$0")/lib.sh"

# TAILOR: the files that count as checks (extended regex).
CHECK_FILES='^(\.agents/skills|agents)/[^/]+/(check\.sh|tools/[^/]+)$|^(\.agents/)?shared/[^/]+-guard\.sh$'

# Removed lines that fail a run, and added lines that end it with a pass.
FAIL_LINE='say_fail|(^|[^A-Za-z_])err "|FAIL:|exit 1|exit 2'
EARLY_PASS='(^|[^A-Za-z_])exit 0'

if [ -f .agents/local/loosen-check.sh ]; then . .agents/local/loosen-check.sh; fi

echo "== Check files changed"
files="$(changed_files | grep -E "$CHECK_FILES" || true)"
if [ -z "$files" ]; then
  echo "None."
  finish loosen-check
fi
echo "$files"

echo "== Failures removed or early passes added"
hits=0
for f in $files; do
  if [ ! -e "$f" ]; then
    say_fail "$f was deleted"
    hits=$((hits + 1))
    continue
  fi
  diff="$(git diff -U0 HEAD -- "$f" 2>/dev/null)"
  removed="$(echo "$diff" | grep -E '^-[^-]' | sed 's/^-//' | grep -E -- "$FAIL_LINE" || true)"
  added="$(echo "$diff" | grep -E '^\+[^+]' | sed 's/^+//')"
  # A failure line that comes back changed (a fixed pattern on the same line)
  # is fine only when the new line still fails the run the same way.
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    msg="$(echo "$l" | grep -Eo 'say_fail "[^"$]{12}|err "[^"$]{12}' | head -1)"
    if [ -n "$msg" ] && echo "$added" | grep -qF -- "$msg"; then
      continue
    fi
    say_fail "$f: a line that fails the run was removed: $(echo "$l" | sed 's/^[[:space:]]*//' | cut -c1-100)"
    hits=$((hits + 1))
  done <<< "$removed"
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    say_fail "$f: an added line ends the run with a pass: $(echo "$l" | sed 's/^[[:space:]]*//' | cut -c1-100)"
    hits=$((hits + 1))
  done <<< "$(echo "$added" | grep -E -- "$EARLY_PASS" || true)"
done
[ "$hits" -eq 0 ] && echo "None."

finish loosen-check
