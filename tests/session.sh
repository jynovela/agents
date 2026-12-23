#!/usr/bin/env bash
# Proves a fresh clone can't run with git hooks off or gitleaks missing, and
# that the CI template runs on pushes to main.
#   1. doctor.sh fails in a fresh clone of a project with .githooks/, and
#      passes after session-start.sh.
#   2. ticket.sh start refuses with hooks off, naming the fix, and starts
#      after session-start.sh.
#   3. session-start.sh exits non-zero with no gitleaks and the install off.
#   4. install.sh creates .claude/settings.json with the SessionStart hook,
#      and never rewrites an existing one.
#   5. setup/ci.yml runs on pull requests and on push to main, and never
#      uses github.base_ref directly in a guard step.
#   6. the sample app's dev/logs.sh exits 0 and says "no app log" when the
#      app never started.
# Usage: tests/session.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
G() { git -c user.name=t -c user.email=t@example.invalid "$@"; }

# A bin folder with a stand-in gitleaks, and a PATH without any gitleaks.
mkdir -p "$tmp/bin-with" "$tmp/bin-without"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin-with/gitleaks"
chmod +x "$tmp/bin-with/gitleaks"
for tool in git bash sh sed grep cat mkdir rm mv cp chmod dirname basename tr head tail cut sort ls mktemp env uname date wc diff printf find awk; do
  p="$(command -v "$tool" 2>/dev/null)" && ln -sf "$p" "$tmp/bin-without/$tool"
done
NOLEAKS="$tmp/bin-without"
WITHLEAKS="$tmp/bin-with:$tmp/bin-without"

# --- a project with the agents and committed hooks, as a person set it up ---
origin="$tmp/origin"
mkdir -p "$origin"
G -C "$origin" init -q -b main
echo "# Sample" > "$origin/README.md"
"$root/install.sh" "$origin" all >/dev/null 2>&1 || say_fail "install.sh all failed"
mkdir -p "$origin/.githooks"
cp "$origin/.agents/setup/githooks/pre-commit" "$origin/.githooks/pre-commit"
chmod +x "$origin/.githooks/pre-commit"
G -C "$origin" add -A
G -C "$origin" commit -q -m setup --no-verify

# 4. install.sh writes the SessionStart hook.
grep -q 'SessionStart' "$origin/.claude/settings.json" 2>/dev/null &&
  grep -q 'session-start\.sh' "$origin/.claude/settings.json" ||
  say_fail "install.sh didn't create .claude/settings.json with a SessionStart hook for session-start.sh"
other="$tmp/other"
mkdir -p "$other/.claude"
G -C "$other" init -q -b main
echo '{ "permissions": {} }' > "$other/.claude/settings.json"
out="$("$root/install.sh" "$other" docs-agent 2>&1)"
[ "$(cat "$other/.claude/settings.json")" = '{ "permissions": {} }' ] ||
  say_fail "install.sh rewrote an existing .claude/settings.json"
grep -q 'ADD BY HAND: .claude/settings.json' <<< "$out" ||
  say_fail "install.sh didn't say to add the SessionStart hook to an existing settings file"
echo "ok: install.sh and .claude/settings.json"

# A fresh clone, as a cloud session gets it.
clone="$tmp/clone"
git clone -q "$origin" "$clone"
G -C "$clone" config user.name t
G -C "$clone" config user.email t@example.invalid

# 1. doctor.sh fails while hooks are off.
out="$(cd "$clone" && PATH="$WITHLEAKS" .agents/shared/doctor.sh 2>&1)"
if [ $? -eq 0 ] || ! grep -q 'FAIL: git hooks are off' <<< "$out"; then
  say_fail "doctor.sh should fail in a fresh clone with hooks off. It printed:"
  echo "$out" | sed 's/^/    /'
fi

# 2. ticket.sh start refuses while hooks are off, and names the fix.
out="$(cd "$clone" && PATH="$WITHLEAKS" .agents/flow/ticket.sh start T-1 2>&1)"
if [ $? -eq 0 ] || ! grep -q 'session-start\.sh' <<< "$out"; then
  say_fail "ticket.sh start should refuse with hooks off and name session-start.sh. It printed:"
  echo "$out" | sed 's/^/    /'
fi
G -C "$clone" rev-parse --verify -q ticket/t-1 >/dev/null && say_fail "ticket.sh start made a branch with hooks off"
echo "ok: a fresh clone with hooks off is refused"

# 3. session-start.sh fails with no gitleaks and the install off.
out="$(cd "$clone" && PATH="$NOLEAKS" GITLEAKS_INSTALL=0 .agents/shared/session-start.sh 2>&1)"
if [ $? -eq 0 ] || ! grep -q 'FAIL: gitleaks' <<< "$out"; then
  say_fail "session-start.sh should fail with no gitleaks and GITLEAKS_INSTALL=0. It printed:"
  echo "$out" | sed 's/^/    /'
fi
echo "ok: session-start.sh fails without gitleaks"

# After session-start.sh (with gitleaks present), everything goes ahead.
out="$(cd "$clone" && PATH="$WITHLEAKS" .agents/shared/session-start.sh 2>&1)" || {
  say_fail "session-start.sh failed with gitleaks present:"
  echo "$out" | sed 's/^/    /'
}
[ "$(G -C "$clone" config --get core.hooksPath)" = ".githooks" ] || say_fail "session-start.sh didn't set core.hooksPath"
out="$(cd "$clone" && PATH="$WITHLEAKS" .agents/shared/doctor.sh 2>&1)"
grep -q 'FAIL: git hooks' <<< "$out" && say_fail "doctor.sh still fails on hooks after session-start.sh"
out="$(cd "$clone" && PATH="$WITHLEAKS" .agents/flow/ticket.sh start T-1 2>&1)"
grep -q '^NEXT: test-agent' <<< "$out" || {
  say_fail "ticket.sh start should go ahead after session-start.sh. It printed:"
  echo "$out" | sed 's/^/    /'
}
echo "ok: session-start.sh turns the hooks on"

# 5. The CI template runs on push to main too.
ci="$root/setup/ci.yml"
grep -q 'pull_request' <<< "$(sed -n '/^on:/,/^[a-z]/p' "$ci")" || say_fail "setup/ci.yml doesn't run on pull_request"
grep -q 'push:' <<< "$(sed -n '/^on:/,/^[a-z]/p' "$ci")" || say_fail "setup/ci.yml doesn't run on push"
grep -q 'branches: \[main\]' <<< "$(sed -n '/^on:/,/^[a-z]/p' "$ci")" || say_fail "setup/ci.yml doesn't run on push to main"
grep -q 'github.event.before' "$ci" || say_fail "setup/ci.yml has no base for push events (github.event.before)"
grep -q 'base_ref' <<< "$(grep -E 'guard\.sh|secret-scan\.sh|spec-diff\.sh' "$ci")" &&
  say_fail "a guard step in setup/ci.yml uses github.base_ref, which is empty on push"
echo "ok: setup/ci.yml triggers"

# 6. The sample app's log script doesn't add a second error.
logs="$tmp/logs-app"
mkdir -p "$logs/dev"
cp "$root/examples/sample-app/base/dev/logs.sh" "$logs/dev/logs.sh"
out="$(bash "$logs/dev/logs.sh" 5 2>&1)" || say_fail "dev/logs.sh exits non-zero when there is no log"
grep -q 'no app log' <<< "$out" || say_fail "dev/logs.sh doesn't say \"no app log\" when there is no log"
echo "ok: dev/logs.sh with no log"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
