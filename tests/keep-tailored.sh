#!/usr/bin/env bash
# Checks that an update keeps the commands a project tailored in a SKILL.md.
# A sync once put Lint-Agent back on ruff, took npm audit out of
# Security-Agent, and nothing failed.
#
# 1. A block the project changed under a TAILOR comment survives an update.
# 2. A block the project left alone takes the library's new default.
# 3. When the library drops that TAILOR comment, install.sh stops, installs
#    nothing, and names the block. KEEP_TAILORED=0 replaces it anyway.
#
# Usage: tests/keep-tailored.sh
# It works on a copy of this repo in a temporary folder and changes nothing here.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }

g() { git -c user.name=t -c user.email=t@example.invalid "$@"; }

# A copy of the library with its own history, so .agents/VERSION names a
# commit the update can read the old defaults from.
lib="$tmp/lib"
mkdir -p "$lib"
(cd "$root" && tar cf - --exclude=.git --exclude=.claude/worktrees .) | (cd "$lib" && tar xf -)
g -C "$lib" init -q -b main
g -C "$lib" add -A && g -C "$lib" commit -qm lib

new_project() {
  mkdir -p "$1"
  g -C "$1" init -q -b main
  echo "# app" > "$1/README.md"
  "$lib/install.sh" "$1" lint-agent security-agent >/dev/null 2>&1 || say_fail "first install into $1 failed"
  g -C "$1" add -A && g -C "$1" commit -qm install
}

lint="/.agents/skills/lint-agent/SKILL.md"
sec="/.agents/skills/security-agent/SKILL.md"

# ---- 1 and 2 ----------------------------------------------------------------
p="$tmp/p1"; new_project "$p"
sed -i.bak 's/^ruff check --fix /npx eslint --fix /' "$p$lint" && rm -f "$p$lint.bak"
g -C "$p" commit -qam tailor
# The library improves both defaults.
sed -i.bak 's/^ruff format /ruff format --quiet /' "$lib/agents/lint-agent/SKILL.md"
sed -i.bak 's/^\.agents\/shared\/secret-scan\.sh main /.agents\/shared\/secret-scan.sh main --new /' "$lib/agents/security-agent/SKILL.md"
rm -f "$lib"/agents/*/SKILL.md.bak
g -C "$lib" commit -qam "new defaults"
out="$("$lib/install.sh" "$p" lint-agent security-agent 2>&1)" || say_fail "update failed: $out"
if grep -q '^npx eslint --fix ' "$p$lint"; then ok "a tailored block survives an update"; else say_fail "the tailored lint command was replaced by the default"; fi
echo "$out" | grep -qF 'Kept your block in .agents/skills/lint-agent/SKILL.md' || say_fail "the update didn't say which block it kept"
if grep -q 'secret-scan.sh main --new' "$p$sec"; then ok "an untouched block takes the new default"; else say_fail "an untouched block kept the old default"; fi
grep -q 'Kept your block in .agents/skills/security-agent' <<< "$out" && say_fail "it claims to keep an untouched block"
grep -q '^## Tools' "$p$lint" || say_fail "text after the kept block went missing"

# The same without .agents/VERSION: a changed block is still kept.
p="$tmp/p2"; new_project "$p"
sed -i.bak 's/^ruff check --fix /npx eslint --fix /' "$p$lint" && rm -f "$p$lint.bak"
rm -f "$p/.agents/VERSION"
out="$("$lib/install.sh" "$p" lint-agent 2>&1)" || { say_fail "update with no VERSION failed:"; echo "$out" | tail -5; }
grep -q '^npx eslint --fix ' "$p$lint" && ok "kept with no VERSION file" || say_fail "with no VERSION file the tailored block was replaced"

# ---- 3 ----------------------------------------------------------------------
p="$tmp/p3"; new_project "$p"
sed -i.bak 's/^ruff check --fix /npx eslint --fix /' "$p$lint" && rm -f "$p$lint.bak"
g -C "$p" commit -qam tailor
sed -i.bak 's/^<!-- TAILOR: Set the linter, format, and unit test commands\./<!-- TAILOR: Set the lint commands./' "$lib/agents/lint-agent/SKILL.md"
rm -f "$lib/agents/lint-agent/SKILL.md.bak"
g -C "$lib" commit -qam "renamed comment"
before="$(cd "$p" && git status --porcelain)"
if out="$("$lib/install.sh" "$p" lint-agent security-agent 2>&1)"; then
  say_fail "install went ahead although a tailored block would be lost"
else
  echo "$out" | grep -qF 'STOP: .agents/skills/lint-agent/SKILL.md' || say_fail "the stop doesn't name the file: $out"
  [ "$(cd "$p" && git status --porcelain)" = "$before" ] && ok "a block that would be lost stops the install, nothing changed" ||
    say_fail "the stopped install still changed files"
fi
KEEP_TAILORED=0 "$lib/install.sh" "$p" lint-agent >/dev/null 2>&1 || say_fail "KEEP_TAILORED=0 failed"
grep -q '^npx eslint' "$p$lint" && say_fail "KEEP_TAILORED=0 kept the block" || ok "KEEP_TAILORED=0 replaces the block"

echo
if [ "$fail" -eq 0 ]; then
  echo "keep-tailored: all passed"
else
  echo "keep-tailored: FAILED"
  exit 1
fi
