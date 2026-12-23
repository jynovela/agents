#!/usr/bin/env bash
# Tests flow/ticket.sh with stand-in agents: each "agent" is this script
# writing a report and a file. Every check script is a stub that passes
# unless FAIL_CHECK names its agent.
# Usage: tests/flow.sh

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }

new_project() {
  local p="$1" a
  mkdir -p "$p/.agents/flow"
  git -C "$p" init -q -b main
  cp "$root/flow/ticket.sh" "$p/.agents/flow/"
  mkdir -p "$p/.agents/shared"
  cp "$root/shared/hooks-check.sh" "$root/shared/lib.sh" "$root/shared/loosen-check.sh" "$root/shared/approve.sh" "$root/shared/events.sh" "$p/.agents/shared/"
  for a in api-agent test-agent implementer-agent lint-agent docs-agent review-agent security-agent; do
    mkdir -p "$p/.agents/skills/$a"
    echo "# $a" > "$p/.agents/skills/$a/SKILL.md"
    echo "title: $a" > "$p/.agents/skills/$a/agent.yaml"
    cat > "$p/.agents/skills/$a/check.sh" <<STUB
#!/usr/bin/env bash
echo "stub check for $a, args: \$*, FIX_TESTS=\${FIX_TESTS:-}"
[ "\${FAIL_CHECK:-}" = "$a" ] && { echo "FAIL: stub"; exit 1; }
exit 0
STUB
    chmod +x "$p/.agents/skills/$a/check.sh"
  done
  printf -- '- API spec is: follows the code\n- Deploy (local or staging only): None\n' > "$p/AGENTS.md"
  git -C "$p" add -A
  git -C "$p" -c user.name=t -c user.email=t@example.invalid commit -q -m start
  git -C "$p" config user.name t
  git -C "$p" config user.email t@example.invalid
}

t() { (cd "$proj" && .agents/flow/ticket.sh "$@" 2>&1); }

# Plays one agent: writes a file (unless told not to) and a report, then "done".
agent() {
  local report="$1" change="${2:-yes}"
  if [ "$change" = "yes" ]; then
    echo "$RANDOM" >> "$proj/work.txt"
  fi
  printf '%s\n' "$report" > "$proj/agent-report.md"
  t done
}

expect() {
  local what="$1" want="$2" got="$3"
  grep -qF "$want" <<< "$got" || { say_fail "$what: expected \"$want\", got:"; echo "$got" | sed 's/^/    /'; }
}

IMPL_OK='Stopped: None
- C1: x | test: t | before: FAIL | after: PASS | evidence: e
Needs approval:
- None

Handoffs:
- Lint-Agent: needed | lint fails
- API-Agent: not needed | none'

# 1. The whole order, with Lint-Agent called by the Implementer's handoff.
proj="$tmp/happy"; new_project "$proj"
out="$(t start ITEM-1 --api)";                    expect "start" "NEXT: api-agent" "$out"; expect "start" "MODE: design" "$out"
out="$(agent 'Mode: design')";                    expect "after api design" "NEXT: test-agent" "$out"; expect "test-agent prompt" "run your check script with --static" "$out"
out="$(agent 'Mode: Write')";                     expect "after write" "NEXT: implementer-agent" "$out"
out="$(agent "$IMPL_OK")";                        expect "after implement" "NEXT: lint-agent" "$out"
out="$(agent 'lint')";                            expect "after lint" "NEXT: docs-agent" "$out"
out="$(agent 'docs')";                            expect "after docs" "MODE: verify" "$out"
out="$(agent '- C1 | result: PASS | e' no)";      expect "after verify" "NEXT: review-agent" "$out"
out="$(agent 'Verdict: APPROVED_WITH_COMMENTS' no)"; expect "after review" "NEXT: security-agent" "$out"
out="$(agent 'Result: REVIEW' no)";               expect "end" "DONE: ticket ITEM-1" "$out"
expect "end flags" "Review-Agent approved with comments" "$out"
expect "end flags" "Security-Agent's result is REVIEW" "$out"
[ "$(git -C "$proj" rev-parse --abbrev-ref HEAD)" = "ticket/item-1" ] || say_fail "happy: not on branch ticket/item-1"
[ "$(git -C "$proj" log --oneline main..HEAD | wc -l | tr -d ' ')" = "5" ] || say_fail "happy: expected 5 commits, one per agent that changed files"
# The agents run --static; ticket.sh's own check is always the full one.
grep -l -- '--static' "$proj"/.runs/ITEM-1/*.check.txt > /dev/null 2>&1 && say_fail "happy: ticket.sh passed --static to a check"
[ -z "$(git -C "$proj" status --porcelain)" ] || say_fail "happy: the tree isn't clean at the end"
grep -q '^ITEM-1: test-agent (write)$' <<< "$(git -C "$proj" log --format=%s main..HEAD)" || say_fail "happy: commit message for the write step is missing"
[ -f "$proj/.runs/ITEM-1/03-implementer-agent.md" ] || say_fail "happy: the Implementer's report wasn't saved"
echo "ok: full order"

# 2. A failing Verify sends the work back, with the report named. Past the limit, it asks.
# Logs left from an earlier ticket are moved at start, so the cap counts only this one.
proj="$tmp/back"; new_project "$proj"
echo "logs/" >> "$proj/.git/info/exclude"
mkdir -p "$proj/logs/implementer"; echo older > "$proj/logs/implementer/run-7.log"
t start ITEM-2 >/dev/null
[ ! -e "$proj/logs/implementer/run-7.log" ] || say_fail "start: earlier implementer logs were not moved"
ls "$proj"/.runs/ITEM-2/implementer-logs-*/run-7.log >/dev/null 2>&1 || say_fail "start: earlier implementer logs were not kept in .runs/ITEM-2/"
agent 'Mode: Write' >/dev/null
agent "$(echo "$IMPL_OK" | sed 's/Lint-Agent: needed/Lint-Agent: not needed/')" >/dev/null
agent 'docs' >/dev/null
mkdir -p "$proj/logs/implementer"; echo old > "$proj/logs/implementer/run-1.log"
out="$(agent '- C1 | result: FAIL | e' no)"
expect "verify fail" "NEXT: implementer-agent" "$out"; expect "verify fail" "This is return 1" "$out"; expect "verify fail" ".runs/ITEM-2/04-test-agent-verify.md" "$out"
[ ! -e "$proj/logs/implementer/run-1.log" ] || say_fail "send-back: earlier implementer logs were not moved"
ls "$proj"/.runs/ITEM-2/implementer-logs-*/run-1.log >/dev/null 2>&1 || say_fail "send-back: earlier implementer logs were not kept in .runs/ITEM-2/"
agent 'Stopped: None' >/dev/null
agent 'docs' >/dev/null
agent '- C1 | result: PASS | e' no >/dev/null
out="$(agent 'Verdict: REJECTED' no)";            expect "review reject" "This is return 2" "$out"
agent 'Stopped: None' >/dev/null
agent 'docs' >/dev/null
agent '- C1 | result: PASS | e' no >/dev/null
agent 'Verdict: APPROVED' no >/dev/null
out="$(agent 'Result: BLOCK' no)";                expect "third return" "ASK: Security-Agent's result is BLOCK" "$out"
out="$(t done)";                                  expect "ask holds" "ASK:" "$out"
out="$(t resume --decision "owner: one more try")"
expect "resume past the limit" "NEXT: implementer-agent" "$out"
echo "ok: send back and limit"

# 3. A failed check retries the same agent once, then asks. Nothing is committed.
proj="$tmp/check"; new_project "$proj"
t start ITEM-3 >/dev/null
out="$(FAIL_CHECK=test-agent agent 'Mode: Write')"; expect "check fail 1" "NEXT: test-agent" "$out"; expect "check fail 1" "RETRY:" "$out"
[ "$(git -C "$proj" log --oneline main..HEAD | wc -l | tr -d ' ')" = "0" ] || say_fail "check: a failed check must not commit"
out="$(FAIL_CHECK=test-agent agent 'Mode: Write')"; expect "check fail 2" "ASK: test-agent failed its check 2 times" "$out"
echo "ok: failed check"

# 3b. After an ASK, "resume --decision" records the person's answer and goes
# on with the same step. It never skips the step or passes its check.
out="$(t next)";                                  expect "ask on next" "ASK: test-agent failed its check 2 times" "$out"
expect "ask names resume" "resume --decision" "$out"
if t resume >/dev/null; then say_fail "resume: ran without --decision"; fi
if t resume --decision "" >/dev/null; then say_fail "resume: ran with an empty --decision"; fi
out="$(t next)";                                  expect "ask holds after refused resume" "ASK:" "$out"
out="$(t resume --decision "owner: rerun, the stub was wrong")"
code=$?
[ "$code" -eq 0 ] || say_fail "resume: exit $code"
expect "resume" "NEXT: test-agent" "$out"; expect "resume" "MODE: write" "$out"
expect "resume prompt" 'The person answered the last stop: "owner: rerun, the stub was wrong"' "$out"
grep -q '^tries=0$' "$proj/.runs/ITEM-3/state" || say_fail "resume: tries was not reset"
grep -qF 'Decision: owner: rerun, the stub was wrong' "$proj/.runs/ITEM-3/decisions.md" || say_fail "resume: decisions.md lacks the decision"
grep -qF 'ASK: test-agent failed its check 2 times' "$proj/.runs/ITEM-3/decisions.md" || say_fail "resume: decisions.md lacks the ASK it answered"
[ "$(git -C "$proj" log --oneline main..HEAD | wc -l | tr -d ' ')" = "0" ] || say_fail "resume: must not commit"
if t resume --decision "again" >/dev/null; then say_fail "resume: ran with no ASK open"; fi
# The check still runs: two more failures ask again.
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
out="$(FAIL_CHECK=test-agent agent 'Mode: Write')"; expect "fail after resume" "ASK: test-agent failed its check 2 times" "$out"
t resume --decision "owner: go on" >/dev/null
out="$(agent 'Mode: Write')";                     expect "pass after resume" "NEXT: implementer-agent" "$out"
msg="$(git -C "$proj" log -1 --format=%B)"
expect "commit records decisions" "Decision: owner: rerun, the stub was wrong" "$msg"
expect "commit records decisions" "Decision: owner: go on" "$msg"
out="$(t next)"
case "$out" in *"The person answered"*) say_fail "resume: the decision stayed in the next agent's prompt" ;; esac
echo "ok: resume after a decision"

# 3c. A standing approval lets the coordinator go on without a fresh answer,
# but only for a listed, unexpired class, and a check fix only when it
# doesn't loosen the check.
proj="$tmp/standing"; new_project "$proj"
t start ITEM-9 >/dev/null
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
chk="$proj/.agents/skills/test-agent/check.sh"
sa="$proj/.agents/local/standing-approvals.md"
refused() { # $1: label, $2: text the refusal must hold, then the resume arguments
  local what="$1" want="$2" o c
  shift 2
  o="$(t resume "$@")"; c=$?
  if [ "$c" -eq 0 ]; then say_fail "standing: $what was accepted"; echo "$o" | sed 's/^/    /'; fi
  expect "standing: $what" "$want" "$o"
  expect "standing: $what keeps the ASK" "ASK:" "$o"
}
commit_sa() { # $1: Expires, $2...: classes
  local e="$1"; shift
  mkdir -p "$proj/.agents/local"
  { echo "Approved by: Juan"; echo "Owner's words: yes, fix check bugs that don't loosen the check"; echo "Expires: $e"; for c in "$@"; do echo "- $c"; done; } > "$sa"
  git -C "$proj" add .agents/local && git -C "$proj" commit -qm "standing approvals" -- .agents/local
}
refused "no file" "there is no .agents/local/standing-approvals.md" --standing check-fix --decision "fix the regex"
commit_sa 2000-01-01 check-fix rerun-after-fix
refused "expired" "expired on 2000-01-01" --standing check-fix --decision "fix the regex"
commit_sa 2999-12-31 rerun-after-fix
refused "class not listed" "doesn't list \"- check-fix\"" --standing check-fix --decision "fix the regex"
commit_sa 2999-12-31 check-fix rerun-after-fix
refused "no fix" "no uncommitted change to .agents/skills" --standing check-fix --decision "fix the regex"
grep -v 'FAIL: stub' "$chk" > "$chk.x"; cat "$chk.x" > "$chk"; rm "$chk.x"
refused "a removed failure" "could loosen a check" --standing check-fix --decision "fix the regex"
git -C "$proj" checkout -q -- .agents/skills/test-agent/check.sh
sed -i.bak '2i\
exit 0' "$chk"; rm -f "$chk.bak"
refused "an early exit 0" "could loosen a check" --standing check-fix --decision "fix the regex"
git -C "$proj" checkout -q -- .agents/skills/test-agent/check.sh
echo x >> "$proj/work.txt"; echo "# reads paths literally" >> "$chk"
out="$(t resume --standing check-fix --decision "the risky-line regex read [id] as a class")"
code=$?
[ "$code" -eq 0 ] || say_fail "standing: a good check fix was refused (exit $code)"
expect "standing check-fix" "NEXT: test-agent" "$out"
grep -qx 'ITEM-9: check fix under standing approval check-fix' <<< "$(git -C "$proj" log -1 --format=%s)" || say_fail "standing: the check fix wasn't committed"
[ "$(git -C "$proj" show --name-only --format= HEAD | grep -cv '^\.agents/')" = 0 ] || say_fail "standing: the check-fix commit holds files other than the fix and its approval"
grep -q 'work.txt' <<< "$(git -C "$proj" status --porcelain)" || say_fail "standing: the agent's own uncommitted work was committed or lost"
grep -qF 'Decision: standing approval check-fix (Juan, expires 2999-12-31): the risky-line regex' <<< "$(git -C "$proj" log -1 --format=%B)" || say_fail "standing: the commit doesn't quote the standing approval"
appr="$(ls "$proj"/.agents/approvals/*-ITEM-9-check-fix.md 2>/dev/null | head -1)"
if [ -n "$appr" ] && grep -q "^Owner's words: yes, fix check bugs" "$appr" \
   && grep -qxF -- "- .agents/skills/test-agent/check.sh $(git -C "$proj" hash-object .agents/skills/test-agent/check.sh)" "$appr"; then
  :
else
  say_fail "standing: no approval file with the owner's words and the fixed file's hash"
fi
grep -qF 'Decision: standing approval check-fix' "$proj/.runs/ITEM-9/decisions.md" || say_fail "standing: decisions.md lacks the standing approval"
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
refused "a rerun with no cause" "name the cause" --standing rerun-after-fix --decision "rerun it"
out="$(t resume --standing rerun-after-fix --decision "cause: a cold app start; fixed by ACCEPT_START")"
expect "standing rerun-after-fix" "NEXT: test-agent" "$out"
# seed-add: new rows in a seed file, nothing else.
printf '%s\n' "INSERT INTO items VALUES (1);" > "$proj/seed.sql"
git -C "$proj" add seed.sql && git -C "$proj" commit -qm "seed" -- seed.sql
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
refused "seed-add not listed" "doesn't list \"- seed-add\"" --standing seed-add --decision "item 2 for C2"
commit_sa 2999-12-31 check-fix seed-add rerun-after-fix
refused "seed-add with no change" "no uncommitted change to a seed file" --standing seed-add --decision "item 2 for C2"
: > "$proj/seed.sql"
refused "seed-add that removes a row" "removed or changed lines" --standing seed-add --decision "item 2 for C2"
git -C "$proj" checkout -q -- seed.sql
echo "DELETE FROM items;" >> "$proj/seed.sql"
refused "seed-add that deletes" "isn't a new row" --standing seed-add --decision "item 2 for C2"
git -C "$proj" checkout -q -- seed.sql
echo "INSERT INTO items VALUES (2); DROP TABLE users;" >> "$proj/seed.sql"
refused "seed-add with a second statement" "isn't a new row" --standing seed-add --decision "item 2 for C2"
git -C "$proj" checkout -q -- seed.sql
echo "INSERT INTO items VALUES (2);" >> "$proj/seed.sql"
out="$(t resume --standing seed-add --decision "C2 needs item 2 in the seed data")"
code=$?
[ "$code" -eq 0 ] || say_fail "standing: a seed row was refused (exit $code)"
expect "standing seed-add" "NEXT: test-agent" "$out"
grep -qx 'ITEM-9: seed rows under standing approval seed-add' <<< "$(git -C "$proj" log -1 --format=%s)" || say_fail "standing: the seed row wasn't committed"
[ "$(git -C "$proj" show --name-only --format= HEAD)" = "seed.sql" ] || say_fail "standing: the seed-add commit holds files other than seed.sql"
grep -q 'work.txt' <<< "$(git -C "$proj" status --porcelain)" || say_fail "standing: seed-add committed or lost the agent's own work"
echo "ok: standing approvals"

# 3d. Each committed step pushes the ticket branch to origin, when there is
# one. A failed push never stops the ticket. PUSH_BRANCH=0 turns it off.
proj="$tmp/push"; new_project "$proj"
git init -q --bare "$tmp/push-remote.git"
git -C "$proj" remote add origin "$tmp/push-remote.git"
t start ITEM-10 >/dev/null
[ -z "$(git -C "$tmp/push-remote.git" branch --list 'ticket/item-10')" ] || say_fail "push: pushed before any step committed"
out="$(agent 'Mode: Write')";                     expect "push after a step" "Pushed ticket/item-10 to origin." "$out"
expect "push after a step" "NEXT: implementer-agent" "$out"
[ "$(git -C "$tmp/push-remote.git" rev-parse ticket/item-10 2>/dev/null)" = "$(git -C "$proj" rev-parse HEAD)" ] \
  || say_fail "push: origin's ticket/item-10 isn't the step's commit"
out="$(FAIL_CHECK=implementer-agent agent "$IMPL_OK")"
case "$out" in *Pushed*) say_fail "push: pushed after a failed check" ;; esac
git -C "$proj" remote set-url origin "$tmp/no-such-remote.git"
out="$(agent "$IMPL_OK")";                        expect "push fails" "PUSH FAILED: ticket/item-10 stays local" "$out"
expect "push fails, ticket goes on" "NEXT: lint-agent" "$out"
mkdir -p "$proj/.agents/local"; echo "PUSH_BRANCH=0" > "$proj/.agents/local/ticket.sh"
echo ".agents/local/" >> "$proj/.git/info/exclude"
out="$(agent 'lint')"
case "$out" in *Pushed*|*"PUSH FAILED"*) say_fail "push: PUSH_BRANCH=0 still pushed" ;; esac
expect "push off" "NEXT: docs-agent" "$out"
echo "ok: push the ticket branch"

# 4. No report, an Implementer that stopped, and a dirty start.
proj="$tmp/misc"; new_project "$proj"
echo x > "$proj/stray.txt"
out="$(t start ITEM-4)";                          expect "dirty start" "ASK: there are uncommitted changes" "$out"
rm "$proj/stray.txt"
t start ITEM-4 >/dev/null
out="$(t done)";                                  expect "no report" "RETRY:" "$out"
agent 'Mode: Write' >/dev/null
out="$(agent 'Stopped: the tests need a database this machine lacks')"
expect "stopped" "ASK: Implementer-Agent stopped" "$out"
out="$(t resume --decision "owner: the database is up now")"
expect "resume after stop" "NEXT: implementer-agent" "$out"
out="$(t status)";                                expect "status" "Ticket: ITEM-4" "$out"
echo "ok: no report, stopped, dirty start"

# 5. A test defect: Implementer-Agent flags a wrong test, Test-Agent fixes only
# that test, then the work goes on from Implementer-Agent. Each defect counts
# as a return.
IMPL_DEFECT='Stopped: None
- C1: x | test: test_c1_x | before: FAIL | after: PASS | evidence: e
- C2: audit log is JSON | test: test_c2_audit | before: FAIL | after: FAIL | evidence: e
Test defects:
- C2 | test: test_c2_audit | test expects: `audit_log: {` | criterion needs: `"audit_log": {` | evidence: logs/implementer/run-2.log:9 `FAIL: test_c2_audit`

Needs approval:
- None

Handoffs:
- Lint-Agent: needed | lint fails'
FIX_OK='Mode: Write
Test fix: C2 | test: test_c2_audit | changed | was: `audit_log: {` | now: `"audit_log": {` | criterion: `"audit_log": {`'
proj="$tmp/defect"; new_project "$proj"
echo "logs/" >> "$proj/.git/info/exclude"
t start ITEM-5 >/dev/null
agent 'Mode: Write' >/dev/null
mkdir -p "$proj/logs/implementer"; echo old > "$proj/logs/implementer/run-1.log"
out="$(agent "$IMPL_DEFECT")"
expect "defect" "NEXT: test-agent" "$out"; expect "defect" "MODE: write" "$out"
expect "defect" "fixing one test" "$out"; expect "defect" "test for C2" "$out"
expect "defect" ".runs/ITEM-5/02-implementer-agent.md" "$out"
[ ! -e "$proj/logs/implementer/run-1.log" ] || say_fail "defect: earlier implementer logs were not moved"
out="$(t status)";                                expect "defect status" "Returns to Implementer-Agent: 1 of 2" "$out"
out="$(t status)";                                expect "defect drops handoffs" "Steps left: test-agent:write implementer-agent docs-agent" "$out"
out="$(agent "$FIX_OK")"
expect "after fix" "NEXT: implementer-agent" "$out"; expect "after fix" "This is return 1: Test-Agent fixed the acceptance test for C2" "$out"
grep -q 'FIX_TESTS=test_c2_audit$' "$proj/.runs/ITEM-5/03-test-agent-write.check.txt" || say_fail "defect: Test-Agent's check didn't get FIX_TESTS=test_c2_audit"
grep -q 'FIX_TESTS=$' "$proj/.runs/ITEM-5/01-test-agent-write.check.txt" || say_fail "defect: the first Write run must not get FIX_TESTS"
out="$(agent "$IMPL_DEFECT")";                    expect "second defect" "NEXT: test-agent" "$out"
out="$(agent "$FIX_OK")";                         expect "second fix" "This is return 2" "$out"
out="$(agent "$IMPL_OK")";                        expect "no defect after fix" "NEXT: lint-agent" "$out"
agent 'lint' >/dev/null
agent 'docs' >/dev/null
agent '- C1 | result: PASS | e' no >/dev/null
out="$(t next)";                                  expect "review hears of the fix" "Test-Agent changed acceptance tests on this branch" "$out"
expect "review hears of the fix" "C2 (defect in .runs/ITEM-5/02-implementer-agent.md, fix in .runs/ITEM-5/03-test-agent-write.md)" "$out"
agent 'Verdict: APPROVED' no >/dev/null
out="$(agent 'Result: PASS' no)";                 expect "defect end" "DONE: ticket ITEM-5" "$out"
expect "defect end flags" "Test-Agent changed the acceptance test for C2" "$out"

# A third defect is past MAX_RETURNS: it asks.
proj="$tmp/defect-limit"; new_project "$proj"
t start ITEM-6 >/dev/null
agent 'Mode: Write' >/dev/null
agent "$IMPL_DEFECT" >/dev/null; agent "$FIX_OK" >/dev/null
agent "$IMPL_DEFECT" >/dev/null; agent "$FIX_OK" >/dev/null
out="$(agent "$IMPL_DEFECT")"
expect "third defect" "ASK: Implementer-Agent reported a test defect for C2, and the work has already gone back 2 times" "$out"

# Test-Agent keeps the test: a person decides. A failing test with no flag still asks.
proj="$tmp/defect-kept"; new_project "$proj"
t start ITEM-7 >/dev/null
agent 'Mode: Write' >/dev/null
agent "$IMPL_DEFECT" >/dev/null
out="$(agent 'Mode: Write
Test fix: C2 | test: test_c2_audit | not changed | why: the criterion asks for this text')"
expect "fix kept" "ASK: Implementer-Agent reported a test defect for C2 on ticket ITEM-7, but Test-Agent kept the test" "$out"
proj="$tmp/defect-other"; new_project "$proj"
t start ITEM-8 >/dev/null
agent 'Mode: Write' >/dev/null
out="$(agent "$(echo "$IMPL_DEFECT" | sed 's/test_c1_x | before: FAIL | after: PASS/test_c1_x | before: FAIL | after: FAIL/')")"
expect "unflagged fail" "ASK: Implementer-Agent couldn't make every acceptance test pass" "$out"
echo "ok: test defect goes back to Test-Agent"

# 5. The event log: one JSON line per event in .runs/events.jsonl, in order,
# each with the fields the retro reads. A re-printed NEXT or ASK isn't logged
# twice, and resume never logs the person's words.
proj="$tmp/events"; new_project "$proj"
# test-agent's check sources lib.sh, so its runs log themselves too.
cat > "$proj/.agents/skills/test-agent/check.sh" <<'STUB'
#!/usr/bin/env bash
. "$(dirname "$0")/../../shared/lib.sh"
[ "${FAIL_CHECK:-}" = "test-agent" ] && say_fail "stub"
finish test-agent
STUB
git -C "$proj" add -A; git -C "$proj" commit -q -m "lib stub"
t start ITEM-9 >/dev/null
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
agent 'Mode: Write' >/dev/null
agent "$(echo "$IMPL_OK" | sed 's/Lint-Agent: needed/Lint-Agent: not needed/')" >/dev/null
agent 'docs' >/dev/null
agent '- C1 | result: FAIL | e' no >/dev/null
t next >/dev/null
agent 'Stopped: needs a secret only the owner has' >/dev/null
t next >/dev/null
t resume --decision "owner: secret words 12345" >/dev/null
agent 'Stopped: None' >/dev/null
agent 'docs' >/dev/null
agent '- C1 | result: PASS | e' no >/dev/null
agent 'Verdict: APPROVED' no >/dev/null
out="$(agent 'Result: PASS' no)";                 expect "events end" "DONE: ticket ITEM-9" "$out"
# The agent's own static run, outside ticket.sh.
(cd "$proj" && .agents/skills/test-agent/check.sh --static agent-report.md >/dev/null 2>&1)
ev="$proj/.runs/events.jsonl"
if [ ! -s "$ev" ]; then
  say_fail "events: .runs/events.jsonl was not written"
else
  bad="$(python3 -c '
import json, sys
need = ["v", "t", "ticket", "type", "checkout", "head", "pid"]
for n, line in enumerate(open(sys.argv[1]), 1):
    try:
        d = json.loads(line)
    except ValueError:
        print("line %d is not JSON" % n); continue
    miss = [k for k in need if k not in d]
    if miss: print("line %d lacks %s" % (n, miss))
    if d.get("ticket") != "ITEM-9": print("line %d has ticket %r" % (n, d.get("ticket")))
' "$ev")"
  [ -z "$bad" ] || { say_fail "events: bad lines:"; echo "$bad" | sed 's/^/    /'; }
  # ticket.sh's own events, in order (the check-side lines filtered out).
  got="$(python3 -c '
import json, sys
for line in open(sys.argv[1]):
    d = json.loads(line)
    if d["type"].startswith("check_run"): continue
    x = d["type"]
    if d["type"] in ("next", "check_end", "return"): x += ":" + d.get("agent", "")
    if d["type"] == "check_end": x += ":%s" % d["exit"]
    print(x)
' "$ev" | grep -v '^check_start$' | tr '\n' ' ')"
  want="start next:test-agent check_end:test-agent:1 fail_try next:test-agent check_end:test-agent:0 commit next:implementer-agent check_end:implementer-agent:0 commit next:docs-agent check_end:docs-agent:0 commit next:test-agent check_end:test-agent:0 return:test-agent next:implementer-agent check_end:implementer-agent:0 commit ask resume next:implementer-agent check_end:implementer-agent:0 commit next:docs-agent check_end:docs-agent:0 commit next:test-agent check_end:test-agent:0 next:review-agent check_end:review-agent:0 next:security-agent check_end:security-agent:0 done "
  [ "$got" = "$want" ] || { say_fail "events: wrong order"; echo "    want: $want"; echo "    got:  $got"; }
  grep -q 'secret words' "$ev" && say_fail "events: resume logged the person's words"
  grep -q '"caller":"ticket.sh","mode":"full","exit":1,.*"verdict":"failed"' <<< "$(grep '"type":"check_run_end"' "$ev")" ||
    say_fail "events: the failed check run under ticket.sh wasn't logged with caller, mode and verdict"
  tail -n 1 "$ev" | grep -q '"type":"check_run_end".*"caller":"agent","mode":"static","exit":0,.*"verdict":"passed"' ||
    say_fail "events: the agent's own static run wasn't logged as caller agent, mode static"
  [ "$(grep -c '"type":"check_run_start"' "$ev")" = "$(grep -c '"type":"check_run_end"' "$ev")" ] ||
    say_fail "events: a check run has a start but no end"
fi
# Off switch, and no log in a folder without .runs/.
proj="$tmp/events-off"; new_project "$proj"
(cd "$proj" && AGENTS_EVENTS=0 .agents/flow/ticket.sh start ITEM-10 >/dev/null 2>&1)
[ ! -e "$proj/.runs/events.jsonl" ] || say_fail "events: AGENTS_EVENTS=0 still wrote the log"
proj="$tmp/events-none"; new_project "$proj"
(cd "$proj" && .agents/skills/test-agent/check.sh agent-report.md >/dev/null 2>&1)
[ ! -e "$proj/.runs" ] || say_fail "events: a check made .runs/ in a project that never ran ticket.sh"
echo "ok: event log"

# 6. RETRO_CAPTURE_CMD runs once at each ASK and at DONE, with the ticket
# and event in its environment. A failing capture never changes the outcome.
proj="$tmp/capture"; new_project "$proj"
mkdir -p "$proj/.agents/local"
echo "RETRO_CAPTURE_CMD='echo \"\$RETRO_TICKET \$RETRO_EVENT\" >> \"$tmp/captures.txt\"; exit \${CAPTURE_EXIT:-0}'" > "$proj/.agents/local/ticket.sh"
git -C "$proj" add -A; git -C "$proj" commit -q -m settings
t start ITEM-11 >/dev/null
FAIL_CHECK=test-agent agent 'Mode: Write' >/dev/null
out="$(FAIL_CHECK=test-agent agent 'Mode: Write')"; expect "capture at ask" "Captured the build records" "$out"
t next >/dev/null
t resume --decision "owner: go on" >/dev/null
agent 'Mode: Write' >/dev/null
agent "$(echo "$IMPL_OK" | sed 's/Lint-Agent: needed/Lint-Agent: not needed/')" >/dev/null
agent 'docs' >/dev/null
agent '- C1 | result: PASS | e' no >/dev/null
agent 'Verdict: APPROVED' no >/dev/null
out="$(CAPTURE_EXIT=1 agent 'Result: PASS' no)"
expect "failed capture" "DONE: ticket ITEM-11" "$out"; expect "failed capture" "CAPTURE FAILED: exit 1" "$out"
got="$(tr '\n' '|' < "$tmp/captures.txt")"
[ "$got" = "ITEM-11 ask|ITEM-11 done|" ] || say_fail "capture: expected one ask and one done capture, got: $got"
[ "$(grep -c '"type":"capture"' "$proj/.runs/events.jsonl")" = "2" ] || say_fail "capture: the event log should have two capture lines"
grep '"type":"capture"' "$proj/.runs/events.jsonl" | tail -n 1 | grep -q '"on":"done","exit":1' || say_fail "capture: the failed capture wasn't logged"
echo "ok: retro capture at ASK and DONE"

# A criterion only a docs change can meet waits for Docs-Agent: the run
# doesn't stop after Implementer-Agent, Docs-Agent hears which criteria, and
# Verify still sends the work back if the doc wasn't fixed.
IMPL_DOCS='Stopped: None
- C1: x | test: test_c1_x | before: FAIL | after: PASS | evidence: e
- C2: README names the test command | test: test_c2_readme | before: FAIL | after: FAIL | evidence: e
Test defects:
- None

Docs criteria:
- C2 | test: test_c2_readme | docs change: `README.md: add the test command`

Needs approval:
- None

Handoffs:
- Lint-Agent: not needed | none'
proj="$tmp/docs-crit"; new_project "$proj"
t start ITEM-12 >/dev/null
agent 'Mode: Write' >/dev/null
out="$(agent "$IMPL_DOCS")";                      expect "docs criterion" "NEXT: docs-agent" "$out"
expect "docs criterion prompt" "criteria that only a docs change can meet: C2" "$out"
expect "docs criterion prompt" ".runs/ITEM-12/02-implementer-agent.md" "$out"
case "$out" in *ASK:*) say_fail "docs criterion: the run asked instead of going on to Docs-Agent" ;; esac
out="$(agent 'docs')";                            expect "docs criterion verify" "MODE: verify" "$out"
out="$(agent '- C2 | result: FAIL | e' no)";      expect "docs criterion still failing" "NEXT: implementer-agent" "$out"
# A failing criterion that isn't a docs criterion still asks.
out="$(agent "$(echo "$IMPL_DOCS" | sed 's/^- C2 | test: test_c2_readme | docs change.*$/- None/')")"
expect "plain failure still asks" "ASK: Implementer-Agent couldn't make every acceptance test pass" "$out"
echo "ok: docs criteria wait for Docs-Agent"

# 7. After Implementer-Agent the script runs the spec command from AGENTS.md
# and commits what it changed. Before Verify it merges the base branch from
# origin, fast-forwards the local base, and asks on a conflict. A conflict
# only in the spec file is solved by running the spec command again.
IMPL_PLAIN="$(echo "$IMPL_OK" | sed 's/Lint-Agent: needed/Lint-Agent: not needed/')"
spec_project() {
  local p="$1"
  new_project "$p"
  printf '#!/usr/bin/env bash\nwc -l < work.txt > openapi.yaml\n' > "$p/gen.sh"; chmod +x "$p/gen.sh"
  printf -- '- API spec is: generated from code by `./gen.sh`\n- Deploy (local or staging only): None\n' > "$p/AGENTS.md"
  echo seed > "$p/work.txt"; (cd "$p" && ./gen.sh)
  git -C "$p" add -A; git -C "$p" commit -q -m spec
  git clone -q --bare "$p" "$p.git"
  git -C "$p" remote add origin "$p.git"; git -C "$p" fetch -q origin
  git clone -q "$p.git" "$p-other"
  git -C "$p-other" config user.name o; git -C "$p-other" config user.email o@example.invalid
}
push_other() { git -C "$1-other" add -A; git -C "$1-other" commit -q -m "$2"; git -C "$1-other" push -q origin main; }

proj="$tmp/spec"; spec_project "$proj"
t start ITEM-20 >/dev/null; agent 'Mode: Write' >/dev/null
out="$(agent "$IMPL_PLAIN")";                     expect "spec regen" "Regenerated the API spec with ./gen.sh" "$out"
expect "spec regen" "NEXT: docs-agent" "$out"
grep -qx 'ITEM-20: regenerate API spec' <<< "$(git -C "$proj" log -1 --format=%s)" || say_fail "spec regen: no regenerate commit"
[ -z "$(git -C "$proj" status --porcelain)" ] || say_fail "spec regen: tree left dirty"
echo new > "$proj-other/other.txt"; push_other "$proj" "other ticket landed"
out="$(agent 'docs')";                            expect "merge base" "Merged origin/main into ticket/item-20" "$out"
expect "merge base" "MODE: verify" "$out"
[ "$(git -C "$proj" rev-parse main)" = "$(git -C "$proj" rev-parse origin/main)" ] || say_fail "merge base: local main not fast-forwarded"
[ -f "$proj/other.txt" ] || say_fail "merge base: other ticket's file missing after merge"
echo "ok: spec regen and merge before Verify"

# A conflict asks, undoes the merge, and resume tries again.
proj="$tmp/conflict"; spec_project "$proj"
t start ITEM-21 >/dev/null; agent 'Mode: Write' >/dev/null; agent "$IMPL_PLAIN" >/dev/null
echo theirs >> "$proj-other/work.txt"; push_other "$proj" "conflicting"
out="$(agent 'docs')";                            expect "merge conflict" "ASK: merging origin/main into ticket/item-21 conflicts in:" "$out"
expect "merge conflict" "work.txt" "$out"
[ ! -f "$proj/.git/MERGE_HEAD" ] || say_fail "merge conflict: merge left in progress"
out="$(t resume --decision "try again")";         expect "merge conflict again" "ASK: merging origin/main" "$out"
git -C "$proj" merge -q -X ours --no-edit origin/main >/dev/null 2>&1 || say_fail "merge conflict: hand merge failed"
out="$(t resume --decision "I merged it")";       expect "merged by hand" "MODE: verify" "$out"

# Only the spec file conflicts: regenerated, no ASK.
proj="$tmp/specconflict"; spec_project "$proj"
t start ITEM-22 >/dev/null; agent 'Mode: Write' >/dev/null; agent "$IMPL_PLAIN" >/dev/null
echo 99 > "$proj-other/openapi.yaml"; echo more > "$proj-other/other.txt"; push_other "$proj" "spec moved"
out="$(agent 'docs')";                            expect "spec-only conflict" "Only openapi.yaml conflicted, so it was regenerated" "$out"
expect "spec-only conflict" "MODE: verify" "$out"
[ "$(cat "$proj/openapi.yaml" | tr -d ' ')" = "$(wc -l < "$proj/work.txt" | tr -d ' ')" ] || say_fail "spec-only conflict: spec not regenerated from merged code"
echo "ok: merge conflicts ask, spec-only conflicts regenerate"

# A Markdown conflict where both sides only added lines keeps both and goes
# on. One where a side changed a line asks.
proj="$tmp/mdadd"; spec_project "$proj"
printf 'top\nend\n' > "$proj-other/README.md"; push_other "$proj" "readme"
git -C "$proj" pull -q origin main
t start ITEM-23 >/dev/null; agent 'Mode: Write' >/dev/null; agent "$IMPL_PLAIN" >/dev/null
printf 'top\nmine\nend\n' > "$proj/README.md"
printf 'top\ntheirs\nend\n' > "$proj-other/README.md"; push_other "$proj" "readme theirs"
out="$(agent 'docs')";                            expect "md add-only" "Both sides only added lines in README.md" "$out"
expect "md add-only" "MODE: verify" "$out"
[ "$(cat "$proj/README.md")" = "$(printf 'top\nmine\ntheirs\nend')" ] || say_fail "md add-only: README.md is $(cat "$proj/README.md")"
[ -z "$(git -C "$proj" status --porcelain)" ] || say_fail "md add-only: tree left dirty"

proj="$tmp/mdchange"; spec_project "$proj"
printf 'top\nend\n' > "$proj-other/README.md"; push_other "$proj" "readme"
git -C "$proj" pull -q origin main
t start ITEM-24 >/dev/null; agent 'Mode: Write' >/dev/null; agent "$IMPL_PLAIN" >/dev/null
printf 'top changed\nend\n' > "$proj/README.md"
printf 'top other\nend\n' > "$proj-other/README.md"; push_other "$proj" "readme theirs"
out="$(agent 'docs')";                            expect "md changed" "ASK: merging origin/main into ticket/item-24 conflicts in: README.md" "$out"
echo "ok: add-only Markdown conflicts keep both sides"

# After the merge, the ticket's own Django migrations that clash with ones
# the base added are renumbered after them, with their companion files and
# references, and committed.
mig() { # mig <file> <dependency or ""> [extra line]
  local deps=""
  [ -n "$2" ] && deps="(\"core\", \"$2\"),"
  printf 'from django.db import migrations\n\n\nclass Migration(migrations.Migration):\n    dependencies = [%s]\n    operations = []\n%s\n' "$deps" "${3:-}" > "$1"
}
mig_project() {
  spec_project "$1"
  cp "$root/shared/migration-renumber.sh" "$1/.agents/shared/"
  git -C "$1" add -A; git -C "$1" commit -q -m renumber; git -C "$1" push -q origin main
  git -C "$1-other" pull -q origin main
  mkdir -p "$1-other/core/migrations"
  : > "$1-other/manage.py"; : > "$1-other/core/migrations/__init__.py"
  mig "$1-other/core/migrations/0001_initial.py" ""
  push_other "$1" "core app"
  git -C "$1" pull -q origin main
}
proj="$tmp/mig"; mig_project "$proj"
t start ITEM-25 >/dev/null; agent 'Mode: Write' >/dev/null
mig "$proj/core/migrations/0002_b.py" 0001_initial 'SQL = "0002_b.sql"'
echo "select 1;" > "$proj/core/migrations/0002_b.sql"
echo "See core/migrations/0002_b.py." > "$proj/NOTES.md"
agent "$IMPL_PLAIN" >/dev/null
# Another ticket lands its own 0002 meanwhile.
mig "$proj-other/core/migrations/0002_a.py" 0001_initial; push_other "$proj" "other ticket's migration"
out="$(agent 'docs')";                            expect "migration renumber" "Renumbered this ticket's migrations" "$out"
expect "migration renumber" "MODE: verify" "$out"
[ -f "$proj/core/migrations/0003_b.py" ] && [ -f "$proj/core/migrations/0003_b.sql" ] || say_fail "migration renumber: files not renamed: $(ls "$proj/core/migrations")"
[ ! -e "$proj/core/migrations/0002_b.py" ] || say_fail "migration renumber: old file left"
grep -q '("core", "0002_a")' "$proj/core/migrations/0003_b.py" || say_fail "migration renumber: dependency not moved to 0002_a"
grep -q '"0003_b.sql"' "$proj/core/migrations/0003_b.py" || say_fail "migration renumber: companion reference not updated"
grep -q '0003_b.py' "$proj/NOTES.md" || say_fail "migration renumber: reference in a changed doc not updated"
grep -qx 'ITEM-25: renumber migrations after merging main' <<< "$(git -C "$proj" log -1 --format=%s)" || say_fail "migration renumber: no renumber commit"
[ -z "$(git -C "$proj" status --porcelain)" ] || say_fail "migration renumber: tree left dirty"

# A clash it can't fix (the base itself has two leaves) asks and changes nothing.
proj="$tmp/migbad"; mig_project "$proj"
t start ITEM-26 >/dev/null; agent 'Mode: Write' >/dev/null
mig "$proj/core/migrations/0002_b.py" 0001_initial
agent "$IMPL_PLAIN" >/dev/null
mig "$proj-other/core/migrations/0002_a.py" 0001_initial
mig "$proj-other/core/migrations/0002_c.py" 0001_initial; push_other "$proj" "two leaves"
out="$(agent 'docs')";                            expect "migration unfixable" "couldn't be renumbered by the script" "$out"
[ -f "$proj/core/migrations/0002_b.py" ] && [ -z "$(git -C "$proj" status --porcelain)" ] || say_fail "migration unfixable: tree changed"
echo "ok: clashing migrations renumbered after a merge"

# 8. wave-check.sh lists open questions and dependencies that haven't landed
# or sit in the same set, and fails until there are none.
proj="$tmp/wave"; new_project "$proj"
git -C "$proj" commit -q --allow-empty -m "T-1: Implementer-Agent"
mkdir -p "$proj/tk"
printf '# T-2\n\n## Depends on\n\n- T-1\n- T-3\n\n## Assumptions\n\n- C1: a limit\n\n## Open questions\n\n- Which address gets\n  the messages?\n- Where do counts live?\n' > "$proj/tk/T-2.md"
printf '# T-3\n\n## Depends on\n\n- None\n\n## Open questions\n\n- None\n' > "$proj/tk/T-3.md"
printf '# T-4\n\n## Depends on\n\n- T-9\n' > "$proj/tk/T-4.md"
cp "$root/flow/wave-check.sh" "$proj/.agents/flow/"
out="$(cd "$proj" && .agents/flow/wave-check.sh tk/T-2.md tk/T-3.md tk/T-4.md 2>&1)"; code=$?
expect "wave check" "  the messages?" "$out"
expect "wave check" "T-1: landed on main" "$out"
expect "wave check" "T-3: NOT READY, it is in this same set" "$out"
expect "wave check" "T-9: NOT READY, no commit for it on main" "$out"
expect "wave check" "QUESTIONS: 2" "$out"
expect "wave check" "NOT READY: 2" "$out"
[ "$code" -eq 1 ] || say_fail "wave check: exit $code with questions open"
out="$(cd "$proj" && .agents/flow/wave-check.sh tk/T-3.md 2>&1)" || say_fail "wave check: a ready ticket failed: $out"
echo "ok: wave check"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
