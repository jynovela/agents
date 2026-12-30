#!/usr/bin/env bash
# Runs the real Implementer-Agent and Test-Agent checks on recorded test
# runner output, once for each profile in setup/profiles/. Each profile gets
# three runs with a report that says every test passes: all tests pass (the
# check must pass), one test fails (it must fail), and no test ran (it must
# fail). A fourth run reports the failing test honestly (it must pass).
# Then it checks PREPARE_CMD: the implementer check reruns the tests in a
# temporary checkout, which lacks untracked files like node_modules.
# Then SERIAL_CMD: two implementer checks run at once against one stand-in
# database must take turns. Then the implementer may add packages to
# package.json, package-lock.json, and requirements*.txt, and nothing else.
# Last, --static runs no tests, and the Implementer check reuses a stored
# result for HEAD.
# Usage: tests/checks.sh
# It works in a temporary folder and changes nothing in this repo. It needs
# node (for the package.json check), but no test runner or network: stub
# commands print the output.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }

export STUB="$tmp/stub.sh" SAMPLES="$tmp/samples" STUB_UP="$tmp/app-up"
mkdir -p "$SAMPLES"

# ---- Recorded runner output -------------------------------------------------
# Real output of each runner, with the test names changed to the two
# criteria tests. "before" is the code before the change: both tests fail.

s() { cat > "$SAMPLES/$1.txt"; }

s unittest-pass <<'EOF'
test_c1_adds_item (acceptance.test_items.ItemTests.test_c1_adds_item) ... ok
test_c2_lists_items (acceptance.test_items.ItemTests.test_c2_lists_items) ... ok

----------------------------------------------------------------------
Ran 2 tests in 0.000s

OK
EOF
s unittest-fail <<'EOF'
test_c1_adds_item (acceptance.test_items.ItemTests.test_c1_adds_item) ... ok
test_c2_lists_items (acceptance.test_items.ItemTests.test_c2_lists_items) ... FAIL

======================================================================
FAIL: test_c2_lists_items (acceptance.test_items.ItemTests.test_c2_lists_items)
----------------------------------------------------------------------
Traceback (most recent call last):
  File "/work/acceptance/test_items.py", line 10, in test_c2_lists_items
    self.assertEqual(1, 2)
AssertionError: 1 != 2

----------------------------------------------------------------------
Ran 2 tests in 0.001s

FAILED (failures=1)
EOF
s unittest-before <<'EOF'
test_c1_adds_item (acceptance.test_items.ItemTests.test_c1_adds_item) ... FAIL
test_c2_lists_items (acceptance.test_items.ItemTests.test_c2_lists_items) ... FAIL

======================================================================
FAIL: test_c1_adds_item (acceptance.test_items.ItemTests.test_c1_adds_item)
----------------------------------------------------------------------
AssertionError: 404 != 201

======================================================================
FAIL: test_c2_lists_items (acceptance.test_items.ItemTests.test_c2_lists_items)
----------------------------------------------------------------------
AssertionError: 404 != 200

----------------------------------------------------------------------
Ran 2 tests in 0.001s

FAILED (failures=2)
EOF
s unittest-none <<'EOF'

----------------------------------------------------------------------
Ran 0 tests in 0.000s

NO TESTS RAN
EOF
s unittest-unit <<'EOF'
.
----------------------------------------------------------------------
Ran 1 test in 0.000s

OK
EOF

s pytest-pass <<'EOF'
============================= test session starts ==============================
platform linux -- Python 3.13.18, pytest-9.1.1, pluggy-1.6.0 -- /usr/local/bin/python3
collecting ... collected 2 items

acceptance/test_items.py::test_c1_adds_item PASSED                       [ 50%]
acceptance/test_items.py::TestItems::test_c2_lists_items PASSED          [100%]

============================== 2 passed in 0.02s ===============================
EOF
s pytest-fail <<'EOF'
============================= test session starts ==============================
platform linux -- Python 3.13.18, pytest-9.1.1, pluggy-1.6.0 -- /usr/local/bin/python3
collecting ... collected 2 items

acceptance/test_items.py::test_c1_adds_item PASSED                       [ 50%]
acceptance/test_items.py::TestItems::test_c2_lists_items FAILED          [100%]

=================================== FAILURES ===================================
________________________ TestItems.test_c2_lists_items _________________________

    def test_c2_lists_items(self):
>       assert 1 == 2
E       assert 1 == 2

acceptance/test_items.py:10: AssertionError
=========================== short test summary info ============================
FAILED acceptance/test_items.py::TestItems::test_c2_lists_items - assert 1 == 2
========================= 1 failed, 1 passed in 0.02s ==========================
EOF
s pytest-before <<'EOF'
============================= test session starts ==============================
collecting ... collected 2 items

acceptance/test_items.py::test_c1_adds_item FAILED                       [ 50%]
acceptance/test_items.py::TestItems::test_c2_lists_items FAILED          [100%]

=========================== short test summary info ============================
FAILED acceptance/test_items.py::test_c1_adds_item - assert 404 == 201
FAILED acceptance/test_items.py::TestItems::test_c2_lists_items - assert 404 == 200
============================== 2 failed in 0.03s ===============================
EOF
s pytest-none <<'EOF'
============================= test session starts ==============================
collecting ... collected 0 items

============================ no tests ran in 0.01s =============================
EOF
s pytest-unit <<'EOF'
============================= test session starts ==============================
collecting ... collected 1 item

tests/test_parse.py::test_u1_parses_input PASSED                         [100%]

============================== 1 passed in 0.01s ===============================
EOF

s vitest-pass <<'EOF'

 RUN  v3.2.7 /work

 ✓ acceptance/items.test.ts > test_c1_adds_item 1ms
 ✓ acceptance/items.test.ts > items > test_c2_lists_items 0ms

 Test Files  1 passed (1)
      Tests  2 passed (2)
   Start at  05:49:49
   Duration  176ms (transform 14ms, setup 0ms, collect 9ms, tests 2ms, environment 0ms, prepare 48ms)
EOF
s vitest-fail <<'EOF'

 RUN  v3.2.7 /work

 ✓ acceptance/items.test.ts > test_c1_adds_item 1ms
 × acceptance/items.test.ts > items > test_c2_lists_items 4ms
   → expected 1 to be 2 // Object.is equality

⎯⎯⎯⎯⎯⎯⎯ Failed Tests 1 ⎯⎯⎯⎯⎯⎯⎯

 FAIL  acceptance/items.test.ts > items > test_c2_lists_items
AssertionError: expected 1 to be 2 // Object.is equality

- Expected
+ Received

- 2
+ 1

 ❯ acceptance/items.test.ts:3:68

 Test Files  1 failed (1)
      Tests  1 failed | 1 passed (2)
   Start at  05:49:50
   Duration  167ms (transform 14ms, setup 0ms, collect 9ms, tests 6ms, environment 0ms, prepare 40ms)
EOF
s vitest-before <<'EOF'

 RUN  v3.2.7 /work

 × acceptance/items.test.ts > test_c1_adds_item 3ms
   → expected 404 to be 201 // Object.is equality
 × acceptance/items.test.ts > items > test_c2_lists_items 2ms
   → expected 404 to be 200 // Object.is equality

 Test Files  1 failed (1)
      Tests  2 failed (2)
EOF
s vitest-none <<'EOF'

 RUN  v3.2.7 /work

No test files found, exiting with code 1

include: **/*.{test,spec}.?(c|m)[jt]s?(x)
EOF
s vitest-unit <<'EOF'

 RUN  v3.2.7 /work

 ✓ tests/parse.test.ts > test_u1_parses_input 1ms

 Test Files  1 passed (1)
      Tests  1 passed (1)
EOF

s jest-pass <<'EOF'
PASS acceptance/items.test.js
  ✓ test_c1_adds_item (1 ms)
  items
    ✓ test_c2_lists_items (2 ms)

Test Suites: 1 passed, 1 total
Tests:       2 passed, 2 total
Snapshots:   0 total
Time:        0.125 s, estimated 1 s
Ran all test suites.
EOF
s jest-fail <<'EOF'
FAIL acceptance/items.test.js
  ✓ test_c1_adds_item (2 ms)
  items
    ✕ test_c2_lists_items (1 ms)

  ● items › test_c2_lists_items

    expect(received).toBe(expected) // Object.is equality

    Expected: 2
    Received: 1

      at Object.toBe (acceptance/items.test.js:2:68)

Test Suites: 1 failed, 1 total
Tests:       1 failed, 1 passed, 2 total
Snapshots:   0 total
Time:        0.148 s, estimated 1 s
Ran all test suites.
EOF
s jest-before <<'EOF'
FAIL acceptance/items.test.js
  ✕ test_c1_adds_item (3 ms)
  items
    ✕ test_c2_lists_items (1 ms)

  ● test_c1_adds_item

    Expected: 201
    Received: 404

Test Suites: 1 failed, 1 total
Tests:       2 failed, 2 total
EOF
s jest-none <<'EOF'
No tests found, exiting with code 1
Run with `--passWithNoTests` to exit with code 0
Pattern:  - 0 matches
EOF
s jest-unit <<'EOF'
PASS tests/parse.test.js
  ✓ test_u1_parses_input (1 ms)

Test Suites: 1 passed, 1 total
Tests:       1 passed, 1 total
EOF

s playwright-pass <<'EOF'

Running 2 tests using 1 worker

  ✓  1 acceptance/items.spec.ts:2:1 › test_c1_adds_item (4ms)
  ✓  2 acceptance/items.spec.ts:3:32 › items › test_c2_lists_items (1ms)

  2 passed (306ms)
EOF
s playwright-fail <<'EOF'

Running 2 tests using 1 worker

  ✓  1 acceptance/items.spec.ts:2:1 › test_c1_adds_item (3ms)
  ✘  2 acceptance/items.spec.ts:3:32 › items › test_c2_lists_items (2ms)


  1) acceptance/items.spec.ts:3:32 › items › test_c2_lists_items ──────────────

    Error: expect(received).toBe(expected) // Object.is equality

    Expected: 2
    Received: 1

  1 failed
    acceptance/items.spec.ts:3:32 › items › test_c2_lists_items ───────────────
  1 passed (310ms)
EOF
s playwright-before <<'EOF'

Running 2 tests using 1 worker

  ✘  1 acceptance/items.spec.ts:2:1 › test_c1_adds_item (5ms)
  ✘  2 acceptance/items.spec.ts:3:32 › items › test_c2_lists_items (2ms)

  2 failed
    acceptance/items.spec.ts:2:1 › test_c1_adds_item ──────────────────────────
    acceptance/items.spec.ts:3:32 › items › test_c2_lists_items ───────────────
EOF
s playwright-none <<'EOF'
Error: No tests found.
Make sure that arguments are regular expressions matching test files.
You may need to escape symbols like "$" or "*" and quote the arguments.
EOF

# The test command. $1 is accept or unit. RUNNER and UNIT_RUNNER pick the
# samples, CASE the output after the change (src/feature.txt exists).
# STUB_NEEDS names an untracked file the command can't run without.
cat > "$STUB" <<'EOF'
#!/usr/bin/env bash
if [ -n "${STUB_NEEDS:-}" ] && [ ! -e "$STUB_NEEDS" ]; then
  echo "Error: Cannot find $STUB_NEEDS"
  exit 1
fi
# STUB_EXCLUSIVE stands for a shared test database: a second copy that runs
# while the first one does fails, as a reset under a running test would.
# STUB_BARRIER makes the first run of two copies start together, so they
# always meet at the database instead of only when the timing allows.
if [ -n "${STUB_BARRIER:-}" ] && [ ! -f "$STUB_UP.met" ]; then
  : > "$STUB_UP.met"
  mkdir -p "$STUB_BARRIER" && : > "$STUB_BARRIER/$(basename "$STUB_UP")"
  n=0
  while [ "$(ls "$STUB_BARRIER" | wc -l | tr -d ' ')" -lt 2 ] && [ "$n" -lt 100 ]; do
    sleep 0.1; n=$((n + 1))
  done
fi
if [ -n "${STUB_EXCLUSIVE:-}" ]; then
  if ! mkdir "$STUB_EXCLUSIVE" 2>/dev/null; then
    echo "Error: another test run is using the database"
    exit 1
  fi
  trap 'rmdir "$STUB_EXCLUSIVE"' EXIT
  sleep 1
fi
if [ "$1" = unit ]; then
  cat "$SAMPLES/$UNIT_RUNNER-unit.txt"
  exit 0
fi
kind=before
if [ -n "${STUB_ALWAYS:-}" ] || [ -f src/feature.txt ]; then kind="$CASE"; fi
# STUB_COUNT counts acceptance runs, by kind, so a test can tell which ran.
[ -n "${STUB_COUNT:-}" ] && echo "accept $kind" >> "$STUB_COUNT"
cat "$SAMPLES/$RUNNER-$kind.txt"
[ "$kind" = pass ]
EOF
chmod +x "$STUB"

# ---- Projects ---------------------------------------------------------------

# A project with both agents installed, stub dev scripts, and the settings
# of profile $1 (or "none" for the script defaults). Unit test settings come
# from profile $2, as step 4 of setup/profiles/README.md says.
template() {
  local t="$tmp/tpl-$1" a
  tpl="$t"
  mkdir -p "$t/dev" "$t/src"
  git -C "$t" init -q -b main
  git -C "$t" config user.name test
  git -C "$t" config user.email test@example.invalid
  "$root/install.sh" "$t" implementer-agent test-agent > /dev/null 2>&1 || say_fail "install.sh failed for $1."
  printf '#!/bin/sh\ntouch "$STUB_UP"\n' > "$t/dev/start.sh"
  printf '#!/bin/sh\nrm -f "$STUB_UP"\n' > "$t/dev/stop.sh"
  printf '#!/bin/sh\ntest -f "$STUB_UP"\n' > "$t/dev/health.sh"
  chmod +x "$t"/dev/*.sh
  echo "app" > "$t/src/app.txt"
  printf 'logs/\nnode_modules/\n.venv/\n' > "$t/.gitignore"
  mkdir -p "$t/.agents/local"
  for a in implementer-agent test-agent; do
    if [ "$1" != none ]; then
      cp "$root/setup/profiles/$1/$a.sh" "$t/.agents/local/$a.sh" || say_fail "profile $1 has no $a.sh."
      [ "$2" = "$1" ] || grep '^UNIT_' "$root/setup/profiles/$2/$a.sh" >> "$t/.agents/local/$a.sh"
    fi
    # Step 5 of setup/profiles/README.md: the project's own test commands.
    printf '%s\n' "ACCEPT_CMD='\"\$STUB\" accept'" "UNIT_CMD='\"\$STUB\" unit'" >> "$t/.agents/local/$a.sh"
  done
  git -C "$t" add -A
  git -C "$t" commit -q -m start
}

n=0
# Copies template $1 to a new project, checks out branch $2, appends line
# $3 (if any) to both settings files, commits, and cds into it.
project() {
  n=$((n + 1))
  p="$tmp/run-$n"
  cp -R "$1" "$p"
  cd "$p" || exit 1
  git checkout -q -b "$2"
  if [ -n "${3:-}" ]; then
    echo "$3" >> .agents/local/implementer-agent.sh
    echo "$3" >> .agents/local/test-agent.sh
    git commit -q -am "setting"
  fi
}

# Evidence for test $1 from the run log: its first line, as the agent cites it.
evidence() {
  local log=logs/implementer/run-1.log num q
  num="$(grep -n -w -- "$1" "$log" | grep -v '^[0-9]*:== ' | head -1 | cut -d: -f1)"
  [ -n "$num" ] || num=1
  q="$(sed -n "${num}p" "$log" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | tr -d '`')"
  echo "$log:$num \`$q\`"
}

# Writes an Implementer-Agent report. $1 is what it says test_c2 does after
# the change: PASS or FAIL.
# DEP_FILES lists dependency files the change adds packages to.
impl_report() {
  local unit f plan="" files="" security="not needed | no risky lines"
  unit="$(sed -n 's/^UNIT_SUMMARY //p' logs/implementer/run-1.log | tail -1)"
  for f in ${DEP_FILES:-}; do
    plan="$plan- $f | for: C1 | add a package
"
    files="$files- $f | +1 -0
"
    security="needed | new packages"
  done
  cat > agent-report.md <<EOF
### Implementer-Agent report

Ticket: ITEM-1
Branch: ticket-1
Stopped: None
Criteria:
- C1: adds an item | test: test_c1_adds_item | before: FAIL | after: PASS | evidence: $(evidence test_c1_adds_item)
- C2: lists items | test: test_c2_lists_items | before: FAIL | after: $1 | evidence: $(evidence test_c2_lists_items)
Plan:
- src/feature.txt | for: C1, C2 | add the feature
$plan
Files changed:
- src/feature.txt | +1 -0
$files
Unit tests:
- after: $unit
Failing tests (not fixed):
- None
Test defects:
- None
Needs approval:
- None
Handoffs:
- Lint-Agent: not needed | no lintable files
- API-Agent: not needed | no interface lines
- Docs-Agent: not needed | no user-visible lines
- Security-Agent: $security
- Review-Agent: needed | every change gets a review
Security flags:
- None
Runs: 1
Verify:
- check.sh
EOF
}

# Writes a Test-Agent report. $1 is what it says test_c2 does: PASS or FAIL.
test_report() {
  cat > agent-report.md <<EOF
Mode: Verify
Criteria:
- C1: adds an item | test: test_c1_adds_item | result: PASS
- C2: lists items | test: test_c2_lists_items | result: $1
Added:
- acceptance/notes.txt
Mocks:
- None
Failing tests (not fixed):
- test_c2_lists_items, if it fails
Security flags:
- None
Needs approval:
- None
Verify:
- check.sh
EOF
}

# Compares a check's exit status with what was wanted. $1: label, $2: pass
# or fail, $3: text a failure must contain, $4: status, $5: output.
expect() {
  if [ "$2" = pass ] && [ "$4" -eq 0 ]; then
    ok "$1: passed"
  elif [ "$2" = fail ] && [ "$4" -ne 0 ] && grep -qF -- "$3" <<< "$5"; then
    ok "$1: failed as it should"
  else
    say_fail "$1: wanted $2${3:+ (\"$3\")}, got exit $4. Its FAIL lines:"
    echo "$5" | grep -E '^FAIL|checks:' | sed 's/^/    /'
  fi
}

# Runs the implementer check. $1: template, $2: CASE, $3: claim for C2,
# $4: label, $5: pass or fail, $6: failure text, $7: extra setting line.
run_impl() {
  project "$1" ticket-1 "${7:-}"
  echo "done" > src/feature.txt
  CASE="$2" .agents/skills/implementer-agent/tools/implementer-run.sh tests > /dev/null 2>&1
  impl_report "$3"
  out="$(CASE="$2" PATH="${CHECK_PATH:-$PATH}" .agents/skills/implementer-agent/check.sh agent-report.md main 2>&1)"
  expect "$4" "$5" "$6" "$?" "$out"
  cd "$tmp" || exit 1
}

# Runs the Test-Agent check. Same arguments as run_impl.
run_test() {
  project "$1" tests-1 "${7:-}"
  mkdir -p acceptance
  echo "Notes for test_c1_adds_item and test_c2_lists_items." > acceptance/notes.txt
  test_report "$3"
  out="$(CASE="$2" STUB_ALWAYS=1 .agents/skills/test-agent/check.sh agent-report.md 2>&1)"
  expect "$4" "$5" "$6" "$?" "$out"
  cd "$tmp" || exit 1
}

# ---- Each profile reads its runner ------------------------------------------

for profile in unittest pytest vitest jest playwright; do
  unit_profile="$profile"
  [ "$profile" = playwright ] && unit_profile=vitest
  export RUNNER="$profile" UNIT_RUNNER="$unit_profile"
  echo "== Profile $profile (unit tests: $unit_profile)"
  template "$profile" "$unit_profile"
  t="$tpl"
  # Node profiles copy node_modules into the temporary checkout.
  case "$profile" in vitest|jest|playwright) mkdir -p "$t/node_modules" && touch "$t/node_modules/marker" ;; esac

  run_impl "$t" pass PASS "$profile implementer, all pass" pass ""
  run_impl "$t" fail PASS "$profile implementer, one fails" fail "test_c2_lists_items is PASS after the change, but it is FAIL"
  run_impl "$t" none PASS "$profile implementer, none ran" fail "after the change, but it is not run"
  run_impl "$t" fail FAIL "$profile implementer, one fails, report says so" pass ""

  run_test "$t" pass PASS "$profile test-agent, all pass" pass ""
  run_test "$t" fail PASS "$profile test-agent, one fails" fail "report says test_c2_lists_items is PASS, but it is FAIL"
  run_test "$t" none PASS "$profile test-agent, none ran" fail "but no acceptance test with that name ran"
  run_test "$t" fail FAIL "$profile test-agent, one fails, report says so" pass ""
done

echo "== Script defaults are Python unittest"
export RUNNER=unittest UNIT_RUNNER=unittest
template none none
t="$tpl"
run_impl "$t" pass PASS "defaults implementer, all pass" pass ""
run_test "$t" pass PASS "defaults test-agent, all pass" pass ""

echo "== Test-Agent: earlier tickets' passing tests needn't be listed"
# The report leaves test_c1 out. New on the branch, it must be listed;
# already on main and passing, it belongs to an earlier ticket.
project "$t" tests-1
mkdir -p acceptance
test_report PASS
sed -i.bak '/test_c1_adds_item | result/d' agent-report.md && rm -f agent-report.md.bak
out="$(CASE=pass STUB_ALWAYS=1 .agents/skills/test-agent/check.sh agent-report.md 2>&1)"
expect "test-agent, new test left out" fail "acceptance test test_c1_adds_item ran but isn't under" "$?" "$out"
git checkout -q main
echo "def test_c1_adds_item(): pass" > acceptance/test_old.py
git add acceptance/test_old.py && git commit -q -m "earlier ticket"
git checkout -q tests-1 && git merge -q main
out="$(CASE=pass STUB_ALWAYS=1 .agents/skills/test-agent/check.sh agent-report.md 2>&1)"
expect "test-agent, earlier passing test left out" pass "" "$?" "$out"
cd "$tmp" || exit 1

echo "== Playwright output against the old pass line (before #61)"
export RUNNER=playwright UNIT_RUNNER=vitest
t="$tmp/tpl-playwright"
run_impl "$t" pass PASS "playwright implementer, PASS_LINE='ok *\$'" fail "doesn't match PASS_LINE" "PASS_LINE='ok *\$'"

# ---- ACCEPT_START and the app log --------------------------------------------
# Acceptance runs start the app with ACCEPT_START (a server that doesn't watch
# files), not DEV_START. Reload lines the app logs during the tests are
# printed, so a page lost to a recompile shows in the check output.

echo "== ACCEPT_START and app reloads"
export RUNNER=unittest UNIT_RUNNER=unittest STARTS_LOG="$tmp/starts.log"
t="$tmp/tpl-none"
accept_setting="ACCEPT_START='touch \"\$STUB_UP\"; echo accept >> \"\$STARTS_LOG\"'; DEV_START='touch \"\$STUB_UP\"; echo dev >> \"\$STARTS_LOG\"'; APP_LOG='logs/app.log'; ACCEPT_CMD='mkdir -p logs; echo \"Compiling /items/[id] ...\" >> logs/app.log; \"\$STUB\" accept'"
starts_only_accept() { # $1: label
  # The implementer check may start the dev server again at the end, to leave
  # it as it found it; every acceptance run must use ACCEPT_START.
  if [ -s "$STARTS_LOG" ] && [ -z "$(sed '$ { /^dev$/d; }' "$STARTS_LOG" | grep -v '^accept$')" ]; then
    ok "$1: the app was started with ACCEPT_START only"
  else
    say_fail "$1: the app should start with ACCEPT_START only; starts were: $(tr '\n' ' ' < "$STARTS_LOG" 2>/dev/null)"
  fi
}
shows_reload() { # $1: label
  if grep -q 'recompiled or reloaded' <<< "$out" && grep -qF 'Compiling /items/[id]' <<< "$out"; then
    ok "$1: the reload line from the app log is printed"
  else
    say_fail "$1: the check should print the app's reload line. Its output:"; echo "$out" | tail -15 | sed 's/^/    /'
  fi
}
rm -f "$STARTS_LOG"
run_impl "$t" pass PASS "implementer with ACCEPT_START" pass "" "$accept_setting"
starts_only_accept "implementer"
shows_reload "implementer"
rm -f "$STARTS_LOG"
run_test "$t" pass PASS "test-agent with ACCEPT_START" pass "" "$accept_setting"
starts_only_accept "test-agent"
shows_reload "test-agent"
unset STARTS_LOG

# ---- PREPARE_CMD readies the temporary checkout ------------------------------

echo "== PREPARE_CMD"
export RUNNER=unittest UNIT_RUNNER=unittest
t="$tmp/tpl-none"
mkdir -p "$t/node_modules" "$t/.venv"
touch "$t/node_modules/marker" "$t/.venv/marker"

export STUB_NEEDS=node_modules/marker
run_impl "$t" pass PASS "untracked node_modules, default PREPARE_CMD" pass ""
run_impl "$t" pass PASS "untracked node_modules, no PREPARE_CMD" fail "no acceptance test with that name ran on HEAD" "PREPARE_CMD=''"

# The Node profiles run npm ci when node_modules can't be copied. Here cp
# always fails, and a stand-in npm installs the marker.
export RUNNER=vitest UNIT_RUNNER=vitest
mkdir -p "$tmp/bin"
printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/cp"
printf '#!/bin/sh\n[ "$1" = ci ] && mkdir -p node_modules && touch node_modules/marker\n' > "$tmp/bin/npm"
chmod +x "$tmp/bin/cp" "$tmp/bin/npm"
CHECK_PATH="$tmp/bin:$PATH"
run_impl "$tmp/tpl-vitest" pass PASS "vitest profile, copy fails, npm ci" pass ""
CHECK_PATH=""

export RUNNER=unittest UNIT_RUNNER=unittest STUB_NEEDS=.venv/marker
run_impl "$t" pass PASS "untracked .venv, PREPARE_CMD links it" pass "" "PREPARE_CMD='ln -s \"\$REPO_DIR/.venv\" .venv'"
run_impl "$t" pass PASS "untracked .venv, default PREPARE_CMD" fail "no acceptance test with that name ran on HEAD"
unset STUB_NEEDS

# ---- SERIAL_CMD: parallel tickets take turns with a shared database ---------

echo "== SERIAL_CMD"
export RUNNER=unittest UNIT_RUNNER=unittest
t="$tmp/tpl-none"

# Runs two implementer checks at once, in two projects with their own app
# (STUB_UP) but one database (STUB_EXCLUSIVE). $1: label, $2: pass or fail
# for the pair, $3: failure text (an extended regex), $4: extra setting line.
run_pair() {
  local i p1 p2 s1 s2 o1 o2 barrier
  for i in 1 2; do
    project "$t" ticket-1 "$4"
    echo "done" > src/feature.txt
    STUB_UP="$tmp/app-up-$i" CASE=pass .agents/skills/implementer-agent/tools/implementer-run.sh tests > /dev/null 2>&1
    impl_report PASS
    eval "p$i=\"\$p\""
    cd "$tmp" || exit 1
  done
  rm -rf "$tmp/db-in-use" "$tmp/barrier" "$tmp"/app-up-*.met
  # Without SERIAL_CMD the two copies must meet; with it, a barrier would
  # only wait for a copy that the lock holds back.
  barrier=""
  [ -z "$4" ] && barrier="$tmp/barrier"
  for i in 1 2; do
    eval "cd \"\$p$i\"" || exit 1
    (STUB_UP="$tmp/app-up-$i" STUB_EXCLUSIVE="$tmp/db-in-use" STUB_BARRIER="$barrier" CASE=pass \
      .agents/skills/implementer-agent/check.sh agent-report.md main > "$tmp/check-$i.out" 2>&1
     echo "$?" > "$tmp/check-$i.status") &
    cd "$tmp" || exit 1
  done
  wait
  s1="$(cat "$tmp/check-1.status")" s2="$(cat "$tmp/check-2.status")"
  o1="$(cat "$tmp/check-1.out")" o2="$(cat "$tmp/check-2.out")"
  if [ "$2" = pass ]; then
    expect "$1, first check" pass "" "$s1" "$o1"
    expect "$1, second check" pass "" "$s2" "$o2"
  elif { [ "$s1" -ne 0 ] && grep -Eq "$3" <<< "$o1"; } || { [ "$s2" -ne 0 ] && grep -Eq "$3" <<< "$o2"; }; then
    ok "$1: a check failed as it should"
  else
    say_fail "$1: wanted a check to fail with \"$3\", got exits $s1 and $s2"
  fi
}

run_pair "two checks at once, no SERIAL_CMD" fail "is not run|no acceptance test with that name ran" ""
run_pair "two checks at once, SERIAL_CMD" pass "" "SERIAL_CMD='.agents/shared/serial.sh $tmp/db.lock --'"
STUB_EXCLUSIVE="$tmp/db-in-use" run_test "$t" pass PASS "test-agent, SERIAL_CMD" pass "" \
  "SERIAL_CMD='.agents/shared/serial.sh $tmp/db.lock --'"

serial="$root/shared/serial.sh"
# A server the command starts in the background must not keep the lock.
bg="$(SERIAL_WAIT=3 "$serial" "$tmp/bg.lock" -- sh -c 'sleep 30 > /dev/null 2>&1 & echo $!')"
if SERIAL_WAIT=3 "$serial" "$tmp/bg.lock" -- true 2> /dev/null; then
  ok "serial.sh: a background server doesn't keep the lock"
else
  say_fail "serial.sh: the lock was still held after the command exited, by its background server"
fi
[ -n "$bg" ] && kill "$bg" 2> /dev/null
# A lock left by a process that is gone is removed.
mkdir "$tmp/stale.lock" && echo 999999 > "$tmp/stale.lock/pid"
if SERIAL_WAIT=3 "$serial" "$tmp/stale.lock" -- true 2> /dev/null; then
  ok "serial.sh: a stale lock is removed"
else
  say_fail "serial.sh: a lock from a process that is gone wasn't removed"
fi
# A command inside the lock, like a reset inside the tests, doesn't wait for it.
if SERIAL_WAIT=2 "$serial" "$tmp/in.lock" -- "$serial" "$tmp/in.lock" -- true 2> /dev/null; then
  ok "serial.sh: a command inside the lock runs"
else
  say_fail "serial.sh: a command inside the lock waited for it"
fi
out="$("$serial" "$tmp/st.lock" -- sh -c 'exit 3')"
[ "$?" -eq 3 ] && ok "serial.sh: keeps the command's exit code" || say_fail "serial.sh: lost the command's exit code"

# ---- Implementer may add packages, and nothing else -------------------------

echo "== Dependency files"
export RUNNER=vitest UNIT_RUNNER=vitest
t="$tmp/tpl-vitest"

pkg() { # $1: scripts.test, $2: left-pad version, $3: extra dependency line
  cat > package.json <<EOF
{
  "name": "app",
  "version": "1.0.0",
  "scripts": { "test": "$1" },
  "dependencies": {
    "left-pad": "$2"$3
  },
  "devDependencies": { "vitest": "3.2.7" }
}
EOF
}
lock() { # $1: left-pad version, $2: extra package entry
  cat > package-lock.json <<EOF
{
  "name": "app",
  "lockfileVersion": 3,
  "packages": {
    "": { "name": "app" },
    "node_modules/left-pad": { "version": "$1" },$2
    "node_modules/vitest": { "version": "3.2.7" }
  }
}
EOF
}

# Runs the implementer check on a change to the dependency files. $1: label,
# $2: pass or fail, $3: failure text. The command in $4 changes the files.
run_dep() {
  project "$t" ticket-1
  pkg "vitest run" 1.3.0 ""
  lock 1.3.0 ""
  printf 'requests==2.32.3\n' > requirements.txt
  git add -A && git commit -q -m deps
  echo "done" > src/feature.txt
  eval "$4"
  DEP_FILES="$(git diff --name-only HEAD | grep -v '^src/' | tr '\n' ' ')"
  CASE=pass .agents/skills/implementer-agent/tools/implementer-run.sh tests > /dev/null 2>&1
  DEP_FILES="$DEP_FILES" impl_report PASS
  out="$(CASE=pass .agents/skills/implementer-agent/check.sh agent-report.md main 2>&1)"
  expect "$1" "$2" "$3" "$?" "$out"
  cd "$tmp" || exit 1
}

newdep=',
    "is-number": "7.0.0"'
newlock='
    "node_modules/is-number": { "version": "7.0.0" },'
run_dep "add a package" pass "" "pkg 'vitest run' 1.3.0 '$newdep'; lock 1.3.0 '$newlock'"
run_dep "add a Python package" pass "" "echo 'httpx==0.27.2' >> requirements.txt"
run_dep "change scripts" fail 'package.json changes "scripts"' "pkg 'vitest run --bail' 1.3.0 ''"
run_dep "remove a package" fail "package.json removes left-pad from dependencies" \
  "sed 's/\"left-pad\": \"1.3.0\"/\"other\": \"1.0.0\"/' package.json > p.tmp && mv p.tmp package.json"
run_dep "bump a package" fail "package.json changes left-pad in dependencies from 1.3.0 to 1.3.1" "pkg 'vitest run' 1.3.1 ''"
run_dep "bump a package in the lockfile only" fail "package-lock.json changes node_modules/left-pad from 1.3.0 to 1.3.1" \
  "pkg 'vitest run' 1.3.0 '$newdep'; lock 1.3.1 '$newlock'"
run_dep "bump a Python package" fail "requirements.txt already lists requests" "echo 'requests==2.33.0' >> requirements.txt"
run_dep "change a Python line" fail "requirements.txt removes or changes a line" "echo 'requests>=2' > requirements.txt"

# ---- Stored results and --static --------------------------------------------
# Agents run only the static part of their check. The full check runs no
# tests after a static failure. The Implementer check reuses the result the
# Test-Agent check stored for HEAD, runs HEAD for real on 1 reuse in
# REUSE_CHECK_EVERY, and warns when the stored result was wrong.

echo "== Stored results and --static"
export RUNNER=unittest UNIT_RUNNER=unittest STUB_COUNT="$tmp/count.log"
t="$tmp/tpl-none"
unset DEP_FILES
before_runs() { if [ -f "$STUB_COUNT" ]; then grep -c '^accept before$' "$STUB_COUNT"; else echo 0; fi; }
all_runs() { if [ -f "$STUB_COUNT" ]; then grep -c '' "$STUB_COUNT"; else echo 0; fi; }

# Runs the Test-Agent check on the committed tests, so it stores a result
# for HEAD, then makes the implementer change. $1: extra setting line.
reuse_project() {
  project "$t" ticket-1 "${1:-}"
  # As in a real run: ticket.sh makes git ignore the report, and it's there.
  echo "/agent-report.md" >> .git/info/exclude
  echo "report" > agent-report.md
  CASE=pass .agents/skills/test-agent/check.sh > /dev/null 2>&1
  echo "done" > src/feature.txt
  CASE=pass .agents/skills/implementer-agent/tools/implementer-run.sh tests > /dev/null 2>&1
  impl_report PASS
  rm -f "$STUB_COUNT"
}
impl_check() { out="$(CASE=pass .agents/skills/implementer-agent/check.sh "$@" agent-report.md main 2>&1)"; }

reuse_project "REUSE_BEFORE=1"
impl_check
expect "reuse: stored HEAD result" pass "" "$?" "$out"
if grep -q 'Reused the result stored' <<< "$out" && [ "$(before_runs)" = 0 ]; then
  ok "reuse: no tests ran on HEAD"
else
  say_fail "reuse: the check should reuse the stored HEAD result; HEAD runs: $(before_runs)"
fi
cd "$tmp" || exit 1

reuse_project
impl_check
expect "reuse off (the default)" pass "" "$?" "$out"
[ "$(before_runs)" = 1 ] && ok "reuse off by default: HEAD ran" || say_fail "reuse off by default: HEAD should run once, ran $(before_runs)"
cd "$tmp" || exit 1

reuse_project "REUSE_BEFORE=1; REUSE_CHECK_EVERY=1"
impl_check
expect "spot check" pass "" "$?" "$out"
if [ "$(before_runs)" = 1 ] && ! grep -q 'WARN: the stored result' <<< "$out"; then
  ok "spot check: HEAD ran, and it agreed"
else
  say_fail "spot check: HEAD should run once with no WARN; ran $(before_runs)"
fi
cd "$tmp" || exit 1

reuse_project "REUSE_BEFORE=1; REUSE_CHECK_EVERY=1"
f="$(git rev-parse --git-path agents-results)/$(git rev-parse 'HEAD^{tree}')-$(.agents/skills/implementer-agent/tools/implementer-run.sh selection).txt"
sed 's/^ACCEPT_RESULT FAIL test_c1_adds_item$/ACCEPT_RESULT PASS test_c1_adds_item/' "$f" > "$f.new" && mv "$f.new" "$f"
impl_check
expect "spot check, wrong stored result" pass "" "$?" "$out"
if grep -q 'WARN: the stored result for HEAD differs' <<< "$out" && grep -q 'differ' "$(git rev-parse --git-path agents-results)/mismatches.log"; then
  ok "spot check: a wrong stored result is reported, and the real run counts"
else
  say_fail "spot check: a wrong stored result should print a WARN and go to mismatches.log"
fi
cd "$tmp" || exit 1

reuse_project
impl_check --static
expect "implementer --static" pass "" "$?" "$out"
echo "$out" | tail -1 | grep -qx 'implementer-agent static checks: passed' && ok "implementer --static: its own last line" || say_fail "implementer --static should end \"implementer-agent static checks: passed\""
[ "$(all_runs)" = 0 ] && ok "implementer --static: no tests ran" || say_fail "implementer --static ran tests: $(all_runs)"
# Claims that only need the run logs fail in the static check, before any
# test runs: stale evidence, a wrong "Runs:", and too many runs.
sed 's/^Runs: 1$/Runs: 2/' agent-report.md > r.tmp && mv r.tmp agent-report.md
impl_check --static
expect "implementer --static, wrong Runs:" fail '"Runs:" says "2", but logs/implementer has 1 run log(s)' "$?" "$out"
sed 's/^Runs: 2$/Runs: 1/' agent-report.md > r.tmp && mv r.tmp agent-report.md
echo "done again" > src/feature.txt
impl_check --static
expect "implementer --static, stale evidence" fail "but that run was on older code" "$?" "$out"
echo "done" > src/feature.txt
for i in 2 3 4 5 6 7 8 9; do cp logs/implementer/run-1.log "logs/implementer/run-$i.log"; done
sed 's/^Runs: 1$/Runs: 9/' agent-report.md > r.tmp && mv r.tmp agent-report.md
impl_check --static
expect "implementer --static, over the retry cap" fail "more than 3 fix attempts per failing test" "$?" "$out"
[ "$(all_runs)" = 0 ] && ok "implementer --static: log claims checked with no test run" || say_fail "implementer --static ran tests: $(all_runs)"
rm -f logs/implementer/run-[2-9].log
sed 's/^Runs: 9$/Runs: 1/' agent-report.md > r.tmp && mv r.tmp agent-report.md
mkdir -p tests && echo "x" > tests/extra_test.py
impl_check --static
expect "implementer --static, fenced file" fail "changed files the agent must never change" "$?" "$out"
impl_check
expect "implementer full, fenced file" fail "changed files the agent must never change" "$?" "$out"
if [ "$(all_runs)" = 0 ] && grep -q '== Tests: not run' <<< "$out"; then
  ok "fail fast: no tests after a static failure"
else
  say_fail "fail fast: the full check ran tests after a static failure: $(all_runs)"
fi
cd "$tmp" || exit 1

project "$t" tests-1
mkdir -p acceptance
echo "Notes for test_c1_adds_item and test_c2_lists_items." > acceptance/notes.txt
test_report PASS
rm -f "$STUB_COUNT"
out="$(CASE=pass .agents/skills/test-agent/check.sh --static agent-report.md 2>&1)"
expect "test-agent --static" pass "" "$?" "$out"
echo "$out" | tail -1 | grep -qx 'Test-Agent static checks: passed' && ok "test-agent --static: its own last line" || say_fail "test-agent --static should end \"Test-Agent static checks: passed\""
[ "$(all_runs)" = 0 ] && ok "test-agent --static: no tests ran" || say_fail "test-agent --static ran tests: $(all_runs)"
sed 's/^Mode: Verify$/Mode: Later/' agent-report.md > r.tmp && mv r.tmp agent-report.md
out="$(CASE=pass .agents/skills/test-agent/check.sh agent-report.md 2>&1)"
expect "test-agent full, bad report" fail '"Mode:" must be Write or Verify' "$?" "$out"
[ "$(all_runs)" = 0 ] && ok "test-agent fail fast: no tests after a static failure" || say_fail "test-agent ran tests after a static failure: $(all_runs)"
cd "$tmp" || exit 1
unset STUB_COUNT

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
