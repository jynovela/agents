#!/usr/bin/env bash
# Proves the approval path for guarded changes works in the lint guard and
# the build guard, both on uncommitted changes (the pre-commit hook) and on a
# branch range (CI):
#   - a guarded change without approval fails
#   - with an approval file for its exact content it passes, with APPROVED
#   - an approval without "Owner's words:" doesn't count
#   - an edit after the approval fails again
#   - an ordinary change passes
#   - the CI template's lint guard step blocks (no continue-on-error)
# Usage: tests/guard.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
G() { git -c user.name=t -c user.email=t@example.invalid "$@"; }

p="$tmp/project"
mkdir -p "$p/.github/workflows"
G -C "$p" init -q -b main
"$root/install.sh" "$p" docs-agent >/dev/null 2>&1 || say_fail "install.sh failed"
printf 'line-length = 100\n' > "$p/ruff.toml"
printf 'name: ci\non: push\njobs:\n  c:\n    runs-on: ubuntu-latest\n    steps:\n      - run: ruff check .\n      - run: python3 -m unittest\n' > "$p/.github/workflows/ci.yml"
echo "print('hi')" > "$p/app.py"
G -C "$p" add -A
G -C "$p" commit -q -m setup --no-verify

guards() { (cd "$p" && .agents/shared/lint-guard.sh "$@" 2>&1; echo "lint-exit=$?"; .agents/shared/build-guard.sh "$@" 2>&1; echo "build-exit=$?"); }

# A guarded change: loosen the lint config and drop the unit test step.
printf 'line-length = 200\n' > "$p/ruff.toml"
sed -i.bak '/unittest/d' "$p/.github/workflows/ci.yml" && rm -f "$p/.github/workflows/ci.yml.bak"

out="$(guards)"
echo "$out" | grep -q 'lint-exit=1' || say_fail "lint guard should fail on an unapproved lint config change"
echo "$out" | grep -q 'build-exit=1' || say_fail "build guard should fail on an unapproved removed CI step"
echo "ok: unapproved guarded change fails"

approval="$p/.agents/approvals/2026-11-29-wider-lines.md"
mkdir -p "$p/.agents/approvals"
write_approval() {
  {
    echo "# Approval: wider lines, drop unit tests from CI"
    echo
    echo "Approved by: Owner, in chat, 2026-11-29 05:00 UTC"
    [ "${1:-}" = "no-words" ] || echo "Owner's words: \"yes, approve both\""
    echo
    echo "Files:"
    (cd "$p" && .agents/shared/approve.sh ruff.toml .github/workflows/ci.yml)
  } > "$approval"
}

write_approval no-words
out="$(guards)"
echo "$out" | grep -q 'lint-exit=1' || say_fail "an approval without \"Owner's words:\" should not count (lint guard)"
echo "$out" | grep -q 'build-exit=1' || say_fail "an approval without \"Owner's words:\" should not count (build guard)"
echo "ok: an approval without the owner's words doesn't count"

write_approval
out="$(guards)"
if ! echo "$out" | grep -q 'lint-exit=0' || ! echo "$out" | grep -q 'build-exit=0'; then
  say_fail "an approved guarded change should pass both guards. They printed:"
  echo "$out" | grep -E 'FAIL|exit' | sed 's/^/    /'
fi
echo "$out" | grep -q 'APPROVED: ruff.toml, in .agents/approvals/2026-11-29-wider-lines.md' || say_fail "the lint guard should print an APPROVED line naming the approval file"
echo "$out" | grep -q 'APPROVED: .github/workflows/ci.yml' || say_fail "the build guard should print an APPROVED line"
echo "ok: approved change passes, uncommitted"

# CI mode: the change and its approval committed on a branch.
G -C "$p" checkout -q -b change
G -C "$p" add -A
G -C "$p" commit -q -m "approved change" --no-verify
out="$(guards main)"
echo "$out" | grep -q 'lint-exit=0' && echo "$out" | grep -q 'build-exit=0' || {
  say_fail "an approved, committed change should pass both guards against main. They printed:"
  echo "$out" | grep -E 'FAIL|exit' | sed 's/^/    /'
}
echo "ok: approved change passes in CI mode"

# Edited after the approval: the hash no longer matches.
printf 'line-length = 300\n' > "$p/ruff.toml"
out="$(guards)"
echo "$out" | grep -q 'lint-exit=1' || say_fail "a guarded file edited after its approval should fail again"
G -C "$p" checkout -q -- ruff.toml
echo "ok: an edit after approval fails"

# An ordinary change passes with no approval.
echo "print('bye')" >> "$p/app.py"
out="$(guards)"
echo "$out" | grep -q 'lint-exit=0' && echo "$out" | grep -q 'build-exit=0' || say_fail "an ordinary change should pass both guards"
echo "ok: ordinary change passes"

# The CI template blocks on the lint guard.
sed -n '/lint-guard\.sh/,/^      - /p' "$root/setup/ci.yml" | grep -q 'continue-on-error' &&
  say_fail "setup/ci.yml lets the lint guard step fail without blocking (continue-on-error)"
echo "ok: CI lint guard blocks"

# No doc tells anyone to skip the hooks: approved changes go through them.
skips="$(grep -rn 'commit --no-verify' "$root/INSTALL.md" "$root/README.md" "$root/setup" 2>/dev/null || true)"
if [ -n "$skips" ]; then
  say_fail "a doc still says to commit with --no-verify:"
  echo "$skips" | sed 's/^/    /'
fi
echo "ok: no doc says to skip the hooks"

# The library's own docs don't trip the suppression or skipped-hooks steps
# on an install or update. They name what they forbid: `--no-verify`,
# `# noqa`. Every other guarded file still needs its approval.
u="$tmp/update"
mkdir -p "$u"
G -C "$u" init -q -b main
echo "# app" > "$u/README.md"
G -C "$u" add -A && G -C "$u" commit -q -m start --no-verify
"$root/install.sh" "$u" all >/dev/null 2>&1 || say_fail "install.sh all failed"
out="$(cd "$u" && .agents/shared/lint-guard.sh 2>&1)"
noisy="$(echo "$out" | grep -E 'adds a suppression comment|adds --no-verify' || true)"
if [ -n "$noisy" ]; then
  say_fail "the library's own docs trip the lint guard on an install:"
  echo "$noisy" | sed 's/^/    /'
else
  echo "ok: library docs pass the suppression and skipped-hooks steps"
fi

# Real uses still fail, in a script, in code, and as a command in a doc.
G -C "$u" add -A && G -C "$u" commit -q -m install --no-verify
printf '%s\n' '#!/bin/sh' 'git commit --no-verify -m x' > "$u/ship.sh"
printf '%s\n' 'import os  # noqa' > "$u/app.py"
printf '%s\n' '# Notes' '' 'Run `git commit --no-verify` when the hook is slow.' '' 'Never add `# noqa`.' > "$u/NOTES.md"
out="$(cd "$u" && .agents/shared/lint-guard.sh 2>&1)"
echo "$out" | grep -q 'ship.sh:2 adds --no-verify' || say_fail "a script that adds --no-verify passed"
echo "$out" | grep -q 'app.py:1 adds a suppression comment' || say_fail "a # noqa in code passed"
echo "$out" | grep -q 'NOTES.md:3 adds --no-verify' || say_fail "a doc that says to run git commit --no-verify passed"
echo "$out" | grep -q 'NOTES.md:5' && say_fail "a doc line that only names # noqa in a rule failed"
echo "ok: real uses of --no-verify and suppressions still fail"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
