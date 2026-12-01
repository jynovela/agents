#!/usr/bin/env bash
# Tests shared/retro-capture.sh with made-up records: a fake Claude Code
# projects folder, a fake .env.local, and a fake gitleaks. Never reads the
# real ~/.claude. Needs bash, git and python3. No network.
# Usage: tests/retro.sh

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cap="$root/shared/retro-capture.sh"

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }

# Secrets are built here, at run time, so no scanner flags this file.
tok="ghp_$(printf 'Zq7%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)"
envval="$(printf 'k9%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)"
varval="$(printf 'v3%.0s' 1 2 3 4 5 6)"

# A fake gitleaks: reports every ghp_ token as a finding. With
# FAKE_GITLEAKS_STUCK set, it also reports one that redaction can't remove.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gitleaks" <<'FAKE'
#!/usr/bin/env python3
import json, re, sys, os
from pathlib import Path
a = sys.argv[1:]
root = Path(a[a.index("dir") + 1])
report = Path(a[a.index("--report-path") + 1])
found = []
for p in root.rglob("*"):
    if p.is_file():
        for m in re.finditer(r"ghp_[A-Za-z0-9]{36}", p.read_text(errors="replace")):
            found.append({"Secret": m.group(0), "RuleID": "github-pat", "File": str(p)})
if os.environ.get("FAKE_GITLEAKS_STUCK") and any(root.rglob("*.jsonl")):
    found.append({"Secret": "", "RuleID": "stuck", "File": str(next(root.rglob("*.jsonl")))})
report.write_text(json.dumps(found))
FAKE
chmod +x "$tmp/bin/gitleaks"
export PATH="$tmp/bin:$PATH"

# A checkout with a .runs/ folder and a secret in .env.local.
co="$tmp/work/lane-one"
mkdir -p "$co/.runs/ITEM-1"
git -C "$co" init -q -b main
git -C "$co" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m start
echo '{"v":1,"type":"start","ticket":"ITEM-1"}' > "$co/.runs/events.jsonl"
echo "step" > "$co/.runs/ITEM-1/01-test-agent-write.md"
printf 'APP_SECRET=%s\nAPP_URL=http://localhost:3000\n' "$envval" > "$co/.env.local"

# Fake transcripts. Session one started in the parent folder and cd'd into
# the checkout (it names the path); it printed all three secrets and has a
# subagent and a background output. Session two is another project's.
pd="$tmp/projects"
mkdir -p "$pd/-work/s-one/subagents" "$pd/-other"
{
  echo "{\"type\":\"user\",\"cwd\":\"$tmp/work\",\"message\":{\"content\":\"cd $co && .agents/flow/ticket.sh done\"}}"
  echo "{\"type\":\"assistant\",\"message\":{\"content\":\"env shows $envval and $varval and $tok at http://localhost:3000\"}}"
} > "$pd/-work/s-one.jsonl"
echo '{"type":"user","message":{"content":"subagent work"}}' > "$pd/-work/s-one/subagents/agent-a.jsonl"
echo '{"type":"user","cwd":"/somewhere/else","message":{"content":"private other work"}}' > "$pd/-other/s-two.jsonl"
tasks="$tmp/tasksroot"
mkdir -p "$tasks/claude-0/-work/s-one/tasks" "$tasks/claude-0/-other/s-two/tasks"
echo "suite output" > "$tasks/claude-0/-work/s-one/tasks/b1.output"
echo "other output" > "$tasks/claude-0/-other/s-two/tasks/b2.output"

run() { (cd "$co" && TMPDIR="$tasks" MY_API_TOKEN="$varval" "$cap" --projects-dir "$pd" "$@" 2>&1); }

# 1. A capture copies the right things and removes all three secrets.
dest="$tmp/records"
out="$(run --dest "$dest" --ticket ITEM-1)"; code=$?
[ "$code" -eq 0 ] || { say_fail "capture: exit $code"; echo "$out" | sed 's/^/    /'; }
echo "$out" | grep -q '^CAPTURED: lane lane-one, 2 transcripts, 1 task outputs' || say_fail "capture: unexpected summary: $out"
[ -f "$dest/sessions/lane-one/-work/s-one.jsonl" ] || say_fail "capture: the session that worked in the checkout wasn't copied"
[ -f "$dest/sessions/lane-one/-work/s-one/subagents/agent-a.jsonl" ] || say_fail "capture: its subagent transcript wasn't copied"
[ -f "$dest/sessions/lane-one/tasks/s-one/b1.output" ] || say_fail "capture: its background output wasn't copied"
[ ! -e "$dest/sessions/lane-one/-other" ] || say_fail "capture: another project's session was copied"
[ ! -e "$dest/sessions/lane-one/tasks/s-two" ] || say_fail "capture: another session's background output was copied"
[ -f "$dest/lanes/lane-one/lane-one/runs/events.jsonl" ] || say_fail "capture: .runs/events.jsonl wasn't copied"
[ -f "$dest/lanes/lane-one/lane-one/runs-file-times.tsv" ] || say_fail "capture: the file-times list is missing"
[ -s "$dest/lanes/lane-one/lane-one/git-log.txt" ] || say_fail "capture: the git log is missing"
find "$dest" -name '.env*' | grep -q . && say_fail "capture: an .env file was copied"
for s in "$envval" "$varval" "$tok"; do
  grep -rqF -- "$s" "$dest" && say_fail "capture: a planted secret (${#s} characters) is still in the records"
done
grep -qF '[REDACTED:APP_SECRET]' "$dest/sessions/lane-one/-work/s-one.jsonl" || say_fail "capture: the .env value wasn't labeled"
grep -qF '[REDACTED:MY_API_TOKEN]' "$dest/sessions/lane-one/-work/s-one.jsonl" || say_fail "capture: the environment variable wasn't labeled"
grep -qF '[REDACTED:github-pat]' "$dest/sessions/lane-one/-work/s-one.jsonl" || say_fail "capture: the gitleaks finding wasn't labeled"
grep -qF 'http://localhost:3000' "$dest/sessions/lane-one/-work/s-one.jsonl" || say_fail "capture: a plain local URL was redacted"
for s in "$envval" "$varval" "$tok"; do
  echo "$out" | grep -qF -- "$s" && say_fail "capture: printed a secret"
done
[ "$(wc -l < "$dest/capture-log.tsv" | tr -d ' ')" = "2" ] || say_fail "capture: capture-log.tsv should have a header and one row"
echo "ok: capture and redaction"

# 2. When gitleaks keeps finding something, nothing is copied and it exits 1.
dest2="$tmp/records2"
out="$(FAKE_GITLEAKS_STUCK=1 run --dest "$dest2")"; code=$?
[ "$code" -eq 1 ] || say_fail "fail closed: exit $code, want 1"
echo "$out" | grep -q '^CAPTURE FAILED: gitleaks still finds secrets' || say_fail "fail closed: no CAPTURE FAILED line: $out"
[ -z "$(find "$dest2" -type f 2>/dev/null)" ] || say_fail "fail closed: files were copied"
echo "ok: fails closed"

# 3. Refusals: no destination, a destination inside a repo, no gitleaks.
out="$(RETRO_DEST='' run)"; [ $? -eq 1 ] && echo "$out" | grep -q 'give --dest' || say_fail "refuse: ran with no destination"
out="$(run --dest "$co/records")"; [ $? -eq 1 ] && echo "$out" | grep -q 'inside a git repository' || say_fail "refuse: wrote records inside the checkout"
[ ! -e "$co/records" ] || say_fail "refuse: made a records folder inside the checkout"
out="$(cd "$co" && PATH="/usr/bin:/bin" "$cap" --dest "$tmp/r3" --projects-dir "$pd" 2>&1)"
[ $? -eq 1 ] && echo "$out" | grep -q 'gitleaks is not installed' || say_fail "refuse: ran without gitleaks: $out"
echo "ok: refusals"

# 4. --check copies nothing.
out="$(run --dest "$tmp/r4" --check)"; code=$?
[ "$code" -eq 0 ] && echo "$out" | grep -q '^CAPTURE READY' || say_fail "check: $out"
[ -z "$(find "$tmp/r4" -type f)" ] || say_fail "check: files were copied"
echo "ok: --check"

# 5. doctor.sh checks the capture when RETRO_CAPTURE_CMD is set.
proj="$tmp/proj"
mkdir -p "$proj"
git -C "$proj" init -q -b main
"$root/install.sh" "$proj" docs-agent >/dev/null 2>&1 || say_fail "doctor: install.sh failed"
mkdir -p "$proj/.agents/local"
echo "RETRO_CAPTURE_CMD='.agents/shared/retro-capture.sh --dest \"$proj/records\"'" > "$proj/.agents/local/ticket.sh"
out="$(cd "$proj" && .agents/shared/doctor.sh 2>&1)"
echo "$out" | grep -q '^FAIL: RETRO_CAPTURE_CMD is set, but the capture can.t run: the records folder .* is inside a git repository' ||
  { say_fail "doctor: a records folder inside the repo wasn't caught:"; echo "$out" | grep -i -A1 retro | sed 's/^/    /'; }
echo "RETRO_CAPTURE_CMD='.agents/shared/retro-capture.sh --dest \"$tmp/records5\"'" > "$proj/.agents/local/ticket.sh"
out="$(cd "$proj" && .agents/shared/doctor.sh 2>&1)"
echo "$out" | grep -q '^CAPTURE READY' || { say_fail "doctor: a good setting wasn't reported ready:"; echo "$out" | grep -i -A1 retro | sed 's/^/    /'; }
out="$(cd "$proj" && rm .agents/local/ticket.sh && .agents/shared/doctor.sh 2>&1)"
echo "$out" | grep -q 'Retro capture' && say_fail "doctor: checked the capture with the setting off"
echo "ok: doctor"

# 6. The analysis turns the made-up records into the expected tables.
fx="$root/tests/retro-fixtures"
out="$("$root/shared/retro-analyze.sh" --records "$fx/records" --since 2026-11-30 --until 2026-12-02 --out "$tmp/an" 2>&1)"
[ $? -eq 0 ] || { say_fail "analysis: $out"; }
for f in tickets.csv steps.csv events.csv summary.md; do
  diff -u "$fx/expected/$f" "$tmp/an/$f" > "$tmp/diff.txt" 2>&1 || { say_fail "analysis: $f differs from the expected one:"; sed 's/^/    /' "$tmp/diff.txt" | head -n 20; }
done
# The checks a person would make, so a wrong "expected" file can't hide them.
grep -q '^lane1,ITEM-1,2026-12-01T10:00:00Z,2026-12-01T12:50:00Z,yes,2.83,1.0,1,1,1,' "$tmp/an/tickets.csv" ||
  say_fail "analysis: ITEM-1's elapsed time, wait, ASK, return or failed try is wrong"
grep -q '^lane2,ITEM-9,,,no event log' "$tmp/an/tickets.csv" || say_fail "analysis: a ticket with no event log wasn't marked"
grep -q ',unassigned,read,' "$tmp/an/events.csv" || say_fail "analysis: work during two open tickets wasn't left unassigned"
grep -q ',waiting-on-background,.*until grep -q' "$tmp/an/events.csv" || say_fail "analysis: the poll loop wasn't classed as waiting"
echo "ok: analysis"

# 7. The retro skill's check: numbers must come from the analysis, and no
# action may remove or loosen a check.
mkdir -p "$tmp/records-r/retro"
good="$tmp/records-r/retro/2026-12-02.md"
cat > "$good" <<EOF_RETRO
# Retro 2026-12-02

Window: 2026-11-30 to 2026-12-02
Analysis: $tmp/an

Where the time went:
- tests | 0.17 h | 51%
- waiting-on-background | 0.13 h | 41%

Time sinks:
- 1. The suite ran in the background and was polled | 0.13 h | evidence: sessions/lane1/-w/s1.jsonl:4

Unexplained time:
- lane1 | 0.00 h | none

Actions:
- Run the suite in the foreground | moves: waiting-on-background h | now: 0.13 | target: 0

Last retro's actions:
- None (first retro)

Security flags:
- None

Cost:
- tokens: unknown | transcript excerpts read: 1
EOF_RETRO
mkdir -p "$tmp/clean" && git -C "$tmp/clean" init -q -b main
chk() { (cd "$tmp/clean" && "$root/skills/retro/check.sh" "$1" 2>&1); }
out="$(chk "$good")"; [ $? -eq 0 ] || { say_fail "retro check: a good retro failed:"; echo "$out" | grep FAIL | sed 's/^/    /'; }
bad="$tmp/records-r/retro/bad.md"
sed 's/^- tests | 0.17 h/- tests | 0.42 h/' "$good" > "$bad"
out="$(chk "$bad")"; [ $? -eq 1 ] && echo "$out" | grep -q 'the number 0.42 h' || say_fail "retro check: a made-up number passed"
sed 's/^- Run the suite in the foreground/- Skip the acceptance tests in Verify/' "$good" > "$bad"
out="$(chk "$bad")"; [ $? -eq 1 ] && echo "$out" | grep -q 'removes or loosens' || say_fail "retro check: an action that skips tests passed"
sed 's/ | evidence: sessions[^ ]*//' "$good" > "$bad"
out="$(chk "$bad")"; [ $? -eq 1 ] && echo "$out" | grep -q 'no "evidence:' || say_fail "retro check: a time sink with no evidence passed"
grep -v '^Cost:' "$good" > "$bad"
out="$(chk "$bad")"; [ $? -eq 1 ] && echo "$out" | grep -q 'missing the heading "Cost:"' || say_fail "retro check: a missing heading passed"
# --since last starts where the last retro ended.
mkdir -p "$tmp/rl/retro" && cp -R "$fx/records/." "$tmp/rl/" && : > "$tmp/rl/retro/2026-12-01.md"
out="$("$root/shared/retro-analyze.sh" --records "$tmp/rl" --since last --until 2026-12-02 2>&1)"
echo "$out" | grep -q 'analysis/2026-12-01_2026-12-02' || say_fail "analysis: --since last didn't start at the last retro: $out"
echo "ok: retro check"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
