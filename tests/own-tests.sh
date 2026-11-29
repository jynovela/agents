#!/usr/bin/env bash
# Checks that a ticket's tests stay on that ticket's own files.
# On a ticket branch the next ticket's tests are red by design, so a test
# that starts the runner on a whole folder breaks every later ticket. That
# happened with DRI-28's c4 ("the API test command passes").
#
# 1. Test-Agent's check fails an added test line that starts the runner on a
#    folder or the whole suite, and passes one that names its own file.
# 2. Planner-Agent's check fails a criterion about the test command or the
#    whole suite, and passes one scoped to the ticket's own tests.
#
# Usage: tests/own-tests.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }

new_repo() {
  rm -rf "$1" && mkdir -p "$1" && cd "$1" || exit 1
  git init -q -b main
  git config user.email t@example.com
  git config user.name t
  echo "# app" > README.md
  mkdir -p .agents/local
  # Nothing to run: only the added-lines step matters here.
  printf '%s\n' "UNIT_CMD='true'" "ACCEPT_CMD=''" "DEV_START=''" "DEV_STOP=''" "DEV_HEALTH=''" "PREPARE_CMD=''" \
    > .agents/local/test-agent.sh
  git add . && git commit -qm base
}

# ---- 1. Test-Agent ------------------------------------------------------------
# $1 = what the case is, $2 = expect "fail" or "pass", $3 = the added line
spawn_case() {
  new_repo "$tmp/t"
  mkdir -p acceptance/api
  printf '%s\n' 'import { test, expect } from "@playwright/test";' "$3" > acceptance/api/dri28.spec.ts
  out="$("$root/agents/test-agent/check.sh" 2>&1 | grep -F 'runs the test runner on a folder' || true)"
  if [ "$2" = fail ] && [ -n "$out" ]; then
    ok "test-agent fails: $1"
  elif [ "$2" = pass ] && [ -z "$out" ]; then
    ok "test-agent passes: $1"
  else
    say_fail "test-agent should $2: $1"
    [ -n "$out" ] && echo "$out" | sed 's/^/  /'
  fi
}

spawn_case "spawnSync on the acceptance/api folder" fail \
  '  const r = spawnSync("npx", ["playwright", "test", "acceptance/api", "--grep", "c[123]_"]);'
spawn_case "execSync with no file" fail \
  '  execSync("npx playwright test");'
spawn_case "python -m pytest on a folder" fail \
  '    subprocess.run(["python3", "-m", "pytest", "acceptance"])'
spawn_case "spawnSync on its own file" pass \
  '  const r = spawnSync("npx", ["playwright", "test", "acceptance/api/dri28.spec.ts"]);'
spawn_case "spawnSync on __filename" pass \
  '  const r = spawnSync("npx", ["playwright", "test", __filename]);'
spawn_case "an import from @playwright/test" pass \
  '// no runner here'

# ---- 2. Planner-Agent ---------------------------------------------------------
# $1 = what the case is, $2 = expect "fail" or "pass", $3 = criterion C1
plan_case() {
  new_repo "$tmp/p"
  mkdir -p .tickets/drafts
  cat > .tickets/drafts/DRAFT-1.md <<EOF
# DRAFT-1: Token check on API calls

Type: Task

## Context

- The API needs a token.

## Acceptance criteria

- C1: $3

## Out of scope

- None

## Depends on

- None

## Assumptions

- None

## Open questions

- None
EOF
  out="$("$root/agents/planner-agent/check.sh" 2>&1 | grep -F 'about the test command or the whole suite' || true)"
  if [ "$2" = fail ] && [ -n "$out" ]; then
    ok "planner fails: $1"
  elif [ "$2" = pass ] && [ -z "$out" ]; then
    ok "planner passes: $1"
  else
    say_fail "planner should $2: $1"
    [ -n "$out" ] && echo "$out" | sed 's/^/  /'
  fi
}

plan_case "the API test command passes" fail \
  'Run `npx playwright test acceptance/api`: the API test command passes and prints `0 failed`.'
plan_case "all tests pass" fail \
  'Run `npm test`: all tests pass and it prints `0 failed`.'
plan_case "the tests for this ticket pass" pass \
  'The tests for this ticket pass with `npx playwright test acceptance/api/token.spec.ts`, which prints `0 failed`.'
plan_case "a criterion with no tests in it" pass \
  'Call `GET /api/v1/items` with no token: it returns `401`.'

echo
if [ "$fail" -eq 0 ]; then
  echo "own-tests: all passed"
else
  echo "own-tests: FAILED"
  exit 1
fi
