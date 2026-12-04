#!/usr/bin/env bash
# Keeps the tracker in step with main: a ticket that lands on main is closed,
# and a land that is reverted is reopened. Optional, and off until
# .agents/local/tracker.sh sets TRACKER=linear. See .agents/setup/tracker.md.
#
# Usage, from anywhere in the project:
#   .agents/flow/tracker.sh landed [<commit>] [--dry-run]
#       Run by the project's land script right after it pushes main, with
#       the land commit (default HEAD). Moves each ticket id in that commit's
#       subject to the done state. A ticket that is already closed is left
#       as it is. The commit must already be on TRACKER_MAIN.
#   .agents/flow/tracker.sh reconcile [--fix] [--dry-run]
#       Reads every land and revert on TRACKER_MAIN and lists the tickets
#       whose issue disagrees: landed but still open, or reverted but still
#       done. --fix moves them. Read-only without --fix. For a nightly job.
#   .agents/flow/tracker.sh check
#       Checks the settings, the API key and the done and reopen states,
#       without changing anything. doctor.sh runs it.
#   .agents/flow/tracker.sh history <ticket-id>
#       Prints the issue's state changes: when, who, from and to.
#
# Output: one line per ticket, starting with CLOSED, REOPENED, ALREADY
# CLOSED, WOULD CLOSE, WOULD REOPEN, DRIFT or WARN, then a RESULT line.
# Exit: 0 when the tracker matches main (or the setting is off), 1 when
# reconcile finds drift it didn't fix or a landed ticket isn't in Linear,
# 2 when it couldn't run.
#
# The API key comes from the LINEAR_API_KEY environment variable. It is
# never printed, and it is handed to curl on stdin, so it doesn't show in
# the process list.
#
# Needs git, curl, and python3 (3.9 or later).

set -uo pipefail

root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "TRACKER FAILED: this folder is not a git repository."; exit 2; }
cd "$root" || exit 2

# Off by default. "linear" turns it on.
TRACKER=""

# TAILOR: the ticket ids to look for, as an extended regex matched without
# regard to case, e.g. 'DRI-[0-9]+'. Required when TRACKER is on. Ids are
# read only from land commits, so a branch name like ticket/dri-12 counts.
TRACKER_IDS=""

# TAILOR: a commit on TRACKER_MAIN's first-parent line whose subject matches
# this (extended regex) is a land. dev/land.sh-style merges and GitHub's
# merge button both start with "Merge ". Use '' to count every commit, e.g.
# for squash merges.
TRACKER_LAND='^Merge '

# The branch that counts as landed.
TRACKER_MAIN='origin/main'

# The state a landed ticket moves to, and the state a reverted one moves
# back to. Names as the Linear team shows them.
TRACKER_DONE_STATE='Done'
TRACKER_REOPEN_STATE='Todo'

# TAILOR: the project's land script. doctor.sh checks that it calls
# ".agents/flow/tracker.sh landed". Empty skips that check.
TRACKER_LAND_SCRIPT=''

# Project settings. A value set in .agents/local/tracker.sh replaces the one
# in this script. install.sh never changes that file.
if [ -f .agents/local/tracker.sh ]; then . .agents/local/tracker.sh; fi

if [ -z "$TRACKER" ]; then
  echo "TRACKER OFF: TRACKER is not set in .agents/local/tracker.sh, so nothing was read or changed."
  echo "RESULT: off"
  exit 0
fi
command -v python3 >/dev/null 2>&1 || { echo "TRACKER FAILED: python3 is not installed."; exit 2; }
command -v curl >/dev/null 2>&1 || { echo "TRACKER FAILED: curl is not installed."; exit 2; }

export TRACKER TRACKER_IDS TRACKER_LAND TRACKER_MAIN TRACKER_DONE_STATE TRACKER_REOPEN_STATE TRACKER_LAND_SCRIPT

python3 -I - "$@" <<'PY'
import json
import os
import re
import subprocess
import sys

API = os.environ.get("LINEAR_API_URL") or "https://api.linear.app/graphql"
CLOSED = ("completed", "canceled", "duplicate")
S = {k: os.environ.get(k, "") for k in (
    "TRACKER", "TRACKER_IDS", "TRACKER_LAND", "TRACKER_MAIN",
    "TRACKER_DONE_STATE", "TRACKER_REOPEN_STATE", "TRACKER_LAND_SCRIPT")}


def fail(msg):
    print("TRACKER FAILED: " + msg)
    print("RESULT: failed")
    sys.exit(2)


def git(*args):
    p = subprocess.run(["git"] + list(args), stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, universal_newlines=True)
    if p.returncode != 0:
        fail("git %s: %s" % (" ".join(args), p.stderr.strip()[:200]))
    return p.stdout


def settings():
    if S["TRACKER"] != "linear":
        fail('TRACKER is "%s". The only tracker so far is "linear".' % S["TRACKER"])
    if not S["TRACKER_IDS"]:
        fail("TRACKER_IDS is empty. Set it in .agents/local/tracker.sh, e.g. TRACKER_IDS='DRI-[0-9]+'.")
    try:
        ids = re.compile(S["TRACKER_IDS"], re.I)
        land = re.compile(S["TRACKER_LAND"])
    except re.error as e:
        fail("TRACKER_IDS or TRACKER_LAND is not a valid regex: %s" % e)
    if not os.environ.get("LINEAR_API_KEY"):
        fail("LINEAR_API_KEY is not set in the environment.")
    return ids, land


def api(query, variables):
    body = json.dumps({"query": query, "variables": variables})
    header = "Authorization: %s\nContent-Type: application/json\n" % os.environ["LINEAR_API_KEY"]
    p = subprocess.run(
        ["curl", "-sS", "--max-time", "30", "-H", "@-", "--data-binary", body, API],
        input=header, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        universal_newlines=True)
    if p.returncode != 0:
        fail("couldn't reach %s: %s" % (API, p.stderr.strip()[:200]))
    try:
        out = json.loads(p.stdout)
    except ValueError:
        fail("Linear answered with something that isn't JSON: %s" % p.stdout[:200])
    if out.get("errors"):
        fail("Linear refused the request: %s" % "; ".join(
            str(e.get("message", e)) for e in out["errors"])[:300])
    return out["data"]


ISSUES = """query TrackerIssues($key: String!, $numbers: [Float!]) {
  issues(first: 100, includeArchived: true,
         filter: {team: {key: {eq: $key}}, number: {in: $numbers}}) {
    nodes { id identifier state { name type } team { id key } }
  }
}"""
STATES = """query TrackerStates($id: String!) {
  team(id: $id) { key states { nodes { id name type } } }
}"""
MOVE = """mutation TrackerMove($id: String!, $stateId: String!) {
  issueUpdate(id: $id, input: {stateId: $stateId}) { success issue { identifier state { name } } }
}"""
HISTORY = """query TrackerHistory($id: String!) {
  issue(id: $id) { identifier state { name }
    history(first: 100) { nodes { createdAt actor { name } fromState { name } toState { name } } } }
}"""


def fetch(ids):
    """Returns {identifier: issue} for the ids Linear has."""
    found = {}
    teams = {}
    for i in ids:
        key, num = i.rsplit("-", 1)
        teams.setdefault(key, []).append(float(num))
    for key, nums in sorted(teams.items()):
        for k in range(0, len(nums), 100):
            data = api(ISSUES, {"key": key, "numbers": nums[k:k + 100]})
            for n in data["issues"]["nodes"]:
                found[n["identifier"].upper()] = n
    return found


_states = {}


def state_id(team_id, name):
    if team_id not in _states:
        _states[team_id] = api(STATES, {"id": team_id})["team"]
    for s in _states[team_id]["states"]["nodes"]:
        if s["name"].lower() == name.lower():
            return s["id"]
    fail('team %s has no state named "%s". Its states: %s.' % (
        _states[team_id]["key"], name,
        ", ".join(s["name"] for s in _states[team_id]["states"]["nodes"])))


def move(issue, name, dry):
    if dry:
        return
    data = api(MOVE, {"id": issue["id"], "stateId": state_id(issue["team"]["id"], name)})
    if not data["issueUpdate"]["success"]:
        fail("Linear didn't move %s to %s." % (issue["identifier"], name))


def ids_in(text, ids_rx):
    out = []
    for m in ids_rx.finditer(text):
        i = m.group(0).upper()
        if i not in out:
            out.append(i)
    return out


def unwrap(subject):
    """Strips Revert "..." and Reapply "..." wrappers. Returns (inner, reverted)."""
    depth = 0
    while True:
        m = re.match(r'^(Revert|Reapply) "(.*)"\s*$', subject)
        if not m:
            return subject, depth % 2 == 1
        depth += 1 if m.group(1) == "Revert" else 2
        subject = m.group(2)


def landed(argv):
    ids_rx, land_rx = settings()
    dry = "--dry-run" in argv
    rest = [a for a in argv if a != "--dry-run"]
    commit = rest[0] if rest else "HEAD"
    sha = git("rev-parse", "--verify", "-q", commit + "^{commit}").strip()
    if not sha:
        fail("%s is not a commit." % commit)
    if subprocess.run(["git", "merge-base", "--is-ancestor", sha, S["TRACKER_MAIN"]]).returncode != 0:
        fail("%s is not on %s yet. Run this after the push to main." % (sha[:7], S["TRACKER_MAIN"]))
    subject = git("log", "-1", "--format=%s", sha).strip()
    inner, reverted = unwrap(subject)
    found_ids = ids_in(inner, ids_rx) if land_rx.search(inner) else []
    if reverted or not found_ids:
        why = "it is a revert; reconcile reopens reverted tickets" if reverted else \
            "its subject has no ticket id matching TRACKER_IDS, or doesn't match TRACKER_LAND"
        print("NOTHING TO CLOSE: %s \"%s\": %s." % (sha[:7], subject[:80], why))
        print("RESULT: 0 closed")
        return 0
    issues = fetch(found_ids)
    closed = 0
    missing = 0
    for i in found_ids:
        iss = issues.get(i)
        if not iss:
            print("WARN: %s is not in Linear, or the API key can't see it." % i)
            missing += 1
            continue
        st = iss["state"]
        if st["type"] in CLOSED:
            print("ALREADY CLOSED: %s is %s. Nothing changed." % (i, st["name"]))
            continue
        move(iss, S["TRACKER_DONE_STATE"], dry)
        print("%s: %s %s -> %s (land %s)" % ("WOULD CLOSE" if dry else "CLOSED", i, st["name"],
                                             S["TRACKER_DONE_STATE"], sha[:7]))
        closed += 1
    print("RESULT: %d %s%s" % (closed, "would close" if dry else "closed",
                               ", %d not found" % missing if missing else ""))
    return 1 if missing else 0


def reconcile(argv):
    ids_rx, land_rx = settings()
    fix = "--fix" in argv
    dry = "--dry-run" in argv
    log = git("log", "--first-parent", "--reverse", "--format=%H%x09%cs%x09%s", S["TRACKER_MAIN"])
    last = {}
    for line in log.splitlines():
        parts = line.split("\t", 2)
        if len(parts) < 3:
            continue
        sha, day, subject = parts
        inner, reverted = unwrap(subject)
        if not land_rx.search(inner):
            continue
        for i in ids_in(inner, ids_rx):
            last[i] = ("reverted" if reverted else "landed", sha[:7], day)
    print("== Tickets on %s against Linear: %d with a land or revert" % (S["TRACKER_MAIN"], len(last)))
    issues = fetch(sorted(last)) if last else {}
    drift = fixed = 0
    for i in sorted(last, key=lambda x: (x.rsplit("-", 1)[0], int(x.rsplit("-", 1)[1]))):
        what, sha, day = last[i]
        iss = issues.get(i)
        if not iss:
            print("WARN: %s %s in %s (%s), but it is not in Linear, or the API key can't see it." % (i, what, sha, day))
            continue
        st = iss["state"]
        if what == "landed" and st["type"] not in CLOSED:
            target, verb = S["TRACKER_DONE_STATE"], ("CLOSE", "CLOSED")
        elif what == "reverted" and st["type"] == "completed":
            target, verb = S["TRACKER_REOPEN_STATE"], ("REOPEN", "REOPENED")
        else:
            continue
        if fix:
            move(iss, target, dry)
            print("%s: %s %s in %s (%s): %s -> %s" % (
                "WOULD " + verb[0] if dry else verb[1],
                i, what, sha, day, st["name"], target))
            fixed += 1
        else:
            print("DRIFT: %s %s in %s (%s), but Linear says %s." % (i, what, sha, day, st["name"]))
            drift += 1
    if fix:
        print("RESULT: %d %s" % (fixed, "would be fixed" if dry else "fixed"))
        return 0
    print("RESULT: %d drift" % drift)
    return 1 if drift else 0


def check(argv):
    settings()
    problems = []
    if git("rev-parse", "--verify", "-q", S["TRACKER_MAIN"]).strip() == "":
        problems.append("TRACKER_MAIN %s doesn't exist here. Fetch it first." % S["TRACKER_MAIN"])
    ls = S["TRACKER_LAND_SCRIPT"]
    if ls:
        try:
            with open(ls) as f:
                if ".agents/flow/tracker.sh landed" not in f.read():
                    problems.append("%s doesn't call .agents/flow/tracker.sh landed." % ls)
        except OSError:
            problems.append("TRACKER_LAND_SCRIPT %s doesn't exist." % ls)
    data = api("query TrackerViewer { viewer { id } teams(first: 100) { nodes { id key states { nodes { name } } } } }", {})
    teams = {t["key"].upper(): t for t in data["teams"]["nodes"]}
    m = re.match(r"^\^?\(?([A-Za-z][A-Za-z0-9]*)-", S["TRACKER_IDS"])
    if m and m.group(1).upper() in teams:
        names = [s["name"].lower() for s in teams[m.group(1).upper()]["states"]["nodes"]]
        for setting in ("TRACKER_DONE_STATE", "TRACKER_REOPEN_STATE"):
            if S[setting].lower() not in names:
                problems.append('%s is "%s", but team %s has no such state.' % (setting, S[setting], m.group(1).upper()))
    elif m:
        problems.append("the API key can't see a team with key %s." % m.group(1).upper())
    for p in problems:
        print("TRACKER FAILED: " + p)
    if problems:
        print("RESULT: failed")
        return 2
    print("TRACKER READY: linear, ids %s, lands on %s close to %s, reverts reopen to %s." % (
        S["TRACKER_IDS"], S["TRACKER_MAIN"], S["TRACKER_DONE_STATE"], S["TRACKER_REOPEN_STATE"]))
    print("RESULT: ready")
    return 0


def history(argv):
    settings()
    if not argv:
        fail("give a ticket id: .agents/flow/tracker.sh history DRI-12")
    iss = api(HISTORY, {"id": argv[0]})["issue"]
    print("%s is %s now. State changes, oldest first:" % (iss["identifier"], iss["state"]["name"]))
    for h in sorted(iss["history"]["nodes"], key=lambda h: h["createdAt"]):
        if h.get("toState"):
            print("  %s  %s: %s -> %s" % (h["createdAt"][:19].replace("T", " "),
                                         (h.get("actor") or {}).get("name") or "Linear",
                                         (h.get("fromState") or {}).get("name") or "(new)",
                                         h["toState"]["name"]))
    return 0


cmds = {"landed": landed, "reconcile": reconcile, "check": check, "history": history}
args = sys.argv[1:]
if not args or args[0] not in cmds:
    fail("unknown command. Use landed, reconcile, check, or history.")
sys.exit(cmds[args[0]](args[1:]))
PY
