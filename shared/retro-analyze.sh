#!/usr/bin/env bash
# Turns captured build records into tables a retro reads. Every number in a
# retro comes from this script, not from an agent. Part of the optional retro
# capability: see .agents/setup/retro.md.
#
# Usage:
#   .agents/shared/retro-analyze.sh --records <records folder> [--since 2026-12-01] [--until 2026-12-08] [--out DIR]
#
#   --records DIR  the folder retro-capture.sh writes (or RETRO_DEST)
#   --since DATE   start of the window, UTC (default: 7 days ago). "last"
#                  means the date of the newest <records>/retro/YYYY-MM-DD.md,
#                  so the window starts where the last retro ended.
#   --until DATE   end of the window, UTC, exclusive (default: now)
#   --out DIR      where to write (default: <records>/analysis/<since>_<until>/)
#
# It writes:
#   tickets.csv  one row per ticket: start, DONE, elapsed, time waiting for
#                the person, ASKs, returns, failed tries, check runs, captures
#   steps.csv    one row per step: agent, agent time, check time, check exit
#   events.csv   one row per transcript activity: lane, session, agent,
#                ticket, category, start, end, seconds, tokens, detail
#   summary.md   the same, in plain tables
#
# Counting rules:
# - The ticket timeline comes only from the event log (.runs/events.jsonl,
#   written by ticket.sh). A ticket with no event log is listed as "no event
#   log" and never guessed from transcripts.
# - A step runs from its "next" line to its "check_start" line (agent time),
#   then to its "check_end" line (check time).
# - Waiting for the person runs from an "ask" line to the next "resume" line
#   of the same ticket. An ASK still open at the end of the window counts up
#   to the window's end.
# - Transcripts give only activity time and tokens. A tool's time runs from
#   the model's tool call to its result. Model time runs from the previous
#   input to the model's response. Tokens count once per response.
# - A transcript activity belongs to a ticket only when exactly one ticket of
#   that lane was open (started, not yet DONE) at that moment. Otherwise it is
#   "unassigned", and the summary shows it as such.
# - Subagents count separately, so busy time can exceed wall time.
# - Unexplained time is time in the window, between a lane's first and last
#   record, with no transcript activity and no open ticket step. It should be
#   near zero; large values mean missing records.
# - Unreadable transcript lines are counted and reported, not hidden.
#
# Needs python3 (3.9 or later). No network, no model tokens.

set -uo pipefail

command -v python3 >/dev/null 2>&1 || { echo "ANALYSIS FAILED: python3 is not installed."; exit 1; }

python3 -I - "$@" <<'PY'
import argparse
import csv
import json
import os
import re
import sys
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from pathlib import Path

POLL = re.compile(r"\b(until|while)\b.*\b(sleep|grep -q|pgrep)\b", re.S)
BASH_RULES = [
    ("pipeline", re.compile(r"ticket\.sh\s+(start|done|resume|next|status)\b")),
    ("tests", re.compile(r"check\.sh|implementer-run|pytest|playwright|vitest|jest|npm (run )?test|go test|cargo test|unittest")),
    ("environment", re.compile(r"docker|npm ci|npm install|pip install|session-start\.sh|pull-secrets|dev/(start|stop|reset)")),
    ("git", re.compile(r"(^|&&|;|\|)\s*(git|gh)\s")),
]
READ_FIRST = {"cat", "sed", "grep", "rg", "ls", "head", "tail", "find", "wc", "less", "tree", "jq", "diff", "stat"}
TOOL_CATS = {"Read": "read", "Grep": "read", "Glob": "read", "Edit": "edit", "Write": "edit",
             "NotebookEdit": "edit", "MultiEdit": "edit", "Agent": "delegate", "Task": "delegate"}
NOT_BUSY = {"delegate", "waiting"}


def die(msg):
    print("ANALYSIS FAILED: " + msg)
    sys.exit(1)


def ts(s):
    d = datetime.fromisoformat(str(s).replace("Z", "+00:00"))
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)


def day(s):
    return datetime.fromisoformat(s).replace(tzinfo=timezone.utc)


def iso(d):
    return d.astimezone(timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z") if d else ""


def hours(sec):
    return round(sec / 3600.0, 2)


def classify(name, inp):
    if name == "Bash":
        cmd = inp.get("command", "")
        if POLL.search(cmd):
            return "waiting-on-background", cmd
        head = re.sub(r"^\s*(cd\s+\S+\s*&&\s*)+", "", cmd)
        head = re.sub(r"^\s*([A-Z_][A-Z0-9_]*=\S*\s+)+", "", head)
        first = (head.split() or [""])[0]
        for cat, rx in BASH_RULES:
            if rx.search(cmd):
                return cat, cmd
        if first in READ_FIRST:
            return "read", cmd
        return "other-shell", cmd
    if name in ("Monitor", "ScheduleWakeup"):
        return "waiting-on-background", name
    return TOOL_CATS.get(name, "other-tool"), name


# --- the event log ------------------------------------------------------------

def load_events(rec):
    """Event-log lines per lane, from every captured checkout."""
    by_lane = defaultdict(list)
    bad = 0
    lanes_with_runs = set()
    for runs in sorted(rec.glob("lanes/*/*/runs")):
        lane = runs.parent.parent.name
        lanes_with_runs.add(lane)
        log = runs / "events.jsonl"
        if not log.is_file():
            continue
        for line in log.read_text(errors="replace").splitlines():
            try:
                d = json.loads(line)
                d["_t"] = ts(d["t"])
                d["_lane"] = lane
                by_lane[lane].append(d)
            except (ValueError, KeyError, TypeError):
                bad += 1
    for lane in by_lane:
        by_lane[lane].sort(key=lambda d: d["_t"])
    no_log = {}
    for runs in sorted(rec.glob("lanes/*/*/runs")):
        lane = runs.parent.parent.name
        if (runs / "events.jsonl").is_file():
            continue
        for st in runs.glob("*/state"):
            no_log[(lane, st.parent.name)] = True
    return by_lane, no_log, bad


def timeline(by_lane, since, until):
    """Ticket rows, step rows, and each lane's open-ticket intervals."""
    tickets, steps, open_iv, ask_iv = {}, [], defaultdict(list), defaultdict(list)
    for lane, evs in by_lane.items():
        cur = {}
        for d in evs:
            tk = d.get("ticket") or ""
            if not tk:
                continue
            key = (lane, tk)
            r = tickets.get(key)
            typ = d.get("type")
            if typ == "start" or r is None:
                if r is None:
                    r = tickets[key] = dict(lane=lane, ticket=tk, start=None, done=None, asks=0, wait=0.0,
                                            returns=0, failed_tries=0, checks_ticket=0, check_ticket_s=0,
                                            checks_agent=0, check_agent_s=0, checks_cut=0, captures=0,
                                            capture_s=0, open_ask=None, steps=0, last_t=None)
                if typ == "start" and r["start"] is None:
                    r["start"] = d["_t"]
            r["last_t"] = d["_t"]
            s = cur.get(key)
            if typ == "next":
                s = cur[key] = dict(lane=lane, ticket=tk, step=d.get("step", ""), agent=d.get("agent", ""),
                                    mode=d.get("mode", ""), try_=d.get("try", ""), next_t=d["_t"],
                                    check_start=None, check_end=None, check_s="", check_exit="")
                steps.append(s)
                r["steps"] += 1
            elif typ == "check_start" and s:
                s["check_start"] = d["_t"]
            elif typ == "check_end":
                if s:
                    s["check_end"] = d["_t"]
                    s["check_s"] = d.get("seconds", "")
                    s["check_exit"] = d.get("exit", "")
                r["checks_ticket"] += 1
                r["check_ticket_s"] += int(d.get("seconds") or 0)
            elif typ == "check_run_end" and d.get("caller") != "ticket.sh":
                r["checks_agent"] += 1
                r["check_agent_s"] += int(d.get("seconds") or 0)
            elif typ == "ask":
                r["asks"] += 1
                if r["open_ask"] is None:
                    r["open_ask"] = d["_t"]
            elif typ == "resume":
                if r["open_ask"] is not None:
                    r["wait"] += overlap(r["open_ask"], d["_t"], since, until)
                    ask_iv[lane].append((r["open_ask"], d["_t"]))
                    r["open_ask"] = None
            elif typ == "return":
                r["returns"] += 1
            elif typ == "fail_try":
                r["failed_tries"] += 1
            elif typ == "capture":
                r["captures"] += 1
                r["capture_s"] += int(d.get("seconds") or 0)
            elif typ == "done":
                r["done"] = d["_t"]
        # check runs started with no end: cut off
        starts = defaultdict(int)
        for d in evs:
            if d.get("type") == "check_run_start":
                starts[(d.get("ticket"), d.get("pid"))] += 1
            elif d.get("type") == "check_run_end":
                starts[(d.get("ticket"), d.get("pid"))] -= 1
        for (tk, _), n in starts.items():
            if n > 0 and (lane, tk) in tickets:
                tickets[(lane, tk)]["checks_cut"] += n
    for r in tickets.values():
        if r["open_ask"] is not None:
            r["wait"] += overlap(r["open_ask"], until, since, until)
            ask_iv[r["lane"]].append((r["open_ask"], until))
        s0 = r["start"] or r["last_t"]
        s1 = r["done"] or until
        open_iv[r["lane"]].append((s0, s1, r["ticket"]))
    return tickets, steps, open_iv, ask_iv


def overlap(a, b, lo, hi):
    a, b = max(a, lo), min(b, hi)
    return max(0.0, (b - a).total_seconds())


def union_seconds(iv):
    total, cs, ce = 0.0, None, None
    for s, e in sorted(iv):
        if ce is None or s > ce:
            if ce is not None:
                total += (ce - cs).total_seconds()
            cs, ce = s, e
        else:
            ce = max(ce, e)
    if ce is not None:
        total += (ce - cs).total_seconds()
    return total


# --- transcripts --------------------------------------------------------------

def text_of(content):
    if isinstance(content, str):
        return content
    out = []
    for c in content or []:
        if isinstance(c, dict) and c.get("type") == "text":
            out.append(c.get("text", ""))
    return "\n".join(out)


def load_transcript(path):
    rows, bad = [], 0
    with open(path, errors="replace") as f:
        for line in f:
            try:
                d = json.loads(line)
            except ValueError:
                bad += 1
                continue
            if isinstance(d, dict) and d.get("timestamp") and d.get("type") in ("user", "assistant"):
                rows.append(d)
    return rows, bad


def activities(rows, lane, session, agent):
    """Model, tool and waiting intervals of one transcript."""
    out, pending, prev_in, seen = [], {}, None, set()
    last = None
    for d in rows:
        t = ts(d["timestamp"])
        msg = d.get("message") or {}
        content = msg.get("content")
        if d["type"] == "assistant":
            rid = d.get("requestId") or d.get("uuid")
            tok = {}
            if rid not in seen:
                seen.add(rid)
                tok = msg.get("usage") or {}
            if prev_in is not None:
                out.append(dict(lane=lane, session=session, agent=agent, category="model",
                                start=prev_in, end=t, tok=tok, detail=""))
                prev_in = t
            for c in content if isinstance(content, list) else []:
                if isinstance(c, dict) and c.get("type") == "tool_use":
                    pending[c.get("id")] = (t, c.get("name", ""), c.get("input") or {})
            last = t
        else:
            results = [c for c in content if isinstance(c, dict) and c.get("type") == "tool_result"] \
                if isinstance(content, list) else []
            if results:
                for c in results:
                    p = pending.pop(c.get("tool_use_id"), None)
                    if not p:
                        continue
                    t0, name, inp = p
                    cat, detail = classify(name, inp)
                    out.append(dict(lane=lane, session=session, agent=agent, category=cat,
                                    start=t0, end=t, tok={}, detail=detail[:160].replace("\n", " ")))
            elif last is not None and not pending:
                out.append(dict(lane=lane, session=session, agent=agent, category="waiting",
                                start=last, end=t, tok={}, detail=""))
            prev_in = t
            last = t
    return out


def assign(acts, open_iv):
    for a in acts:
        hits = [tk for s, e, tk in open_iv.get(a["lane"], []) if s <= a["start"] < e]
        a["ticket"] = hits[0] if len(hits) == 1 else "unassigned"


# --- main ---------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser(prog="retro-analyze.sh")
    ap.add_argument("--records", default=os.environ.get("RETRO_DEST", ""))
    ap.add_argument("--since", default="")
    ap.add_argument("--until", default="")
    ap.add_argument("--out", default="")
    a = ap.parse_args()
    if not a.records:
        die("give --records or set RETRO_DEST.")
    rec = Path(os.path.expanduser(a.records))
    if not rec.is_dir():
        die("the records folder %s doesn't exist." % rec)
    now = datetime.now(timezone.utc).replace(microsecond=0)
    until = day(a.until) if a.until else now
    if a.since == "last":
        done = sorted(p.stem for p in (rec / "retro").glob("*.md") if re.fullmatch(r"\d{4}-\d{2}-\d{2}", p.stem))
        since = day(done[-1]) if done else until - timedelta(days=7)
    else:
        since = day(a.since) if a.since else until - timedelta(days=7)
    out = Path(a.out) if a.out else rec / "analysis" / ("%s_%s" % (since.date(), until.date()))
    out.mkdir(parents=True, exist_ok=True)

    by_lane, no_log, bad_events = load_events(rec)
    tickets, steps, open_iv, ask_iv = timeline(by_lane, since, until)

    acts, bad_lines = [], 0
    for lane_dir in sorted(p for p in (rec / "sessions").glob("*") if p.is_dir()):
        for f in sorted(lane_dir.rglob("*.jsonl")):
            rows, bad = load_transcript(f)
            bad_lines += bad
            agent = "subagent" if "subagents" in f.parts else "main"
            acts += activities(rows, lane_dir.name, f.stem[:12], agent)
    acts = [x for x in acts if since <= x["start"] < until and x["end"] >= x["start"]]
    assign(acts, open_iv)
    acts.sort(key=lambda x: (x["start"], x["lane"], x["session"]))

    # Tickets in the window: started, or still open, inside it.
    rows = []
    for key in sorted(tickets):
        r = tickets[key]
        s0 = r["start"] or r["last_t"]
        if s0 >= until or (r["done"] is not None and r["done"] < since):
            continue
        end = r["done"] or until
        busy = defaultdict(float)
        tok = 0
        for x in acts:
            if x["lane"] == r["lane"] and x["ticket"] == r["ticket"]:
                busy[x["category"]] += (x["end"] - x["start"]).total_seconds()
                tok += int((x["tok"] or {}).get("output_tokens") or 0)
        rows.append(dict(
            lane=r["lane"], ticket=r["ticket"], start=iso(r["start"]), done=iso(r["done"]),
            finished="yes" if r["done"] else "no",
            elapsed_h=hours(overlap(s0, end, since, until)), wait_person_h=hours(r["wait"]),
            asks=r["asks"], returns=r["returns"], failed_tries=r["failed_tries"], steps=r["steps"],
            ticket_checks=r["checks_ticket"], ticket_check_h=hours(r["check_ticket_s"]),
            agent_checks=r["checks_agent"], agent_check_h=hours(r["check_agent_s"]),
            checks_cut_off=r["checks_cut"], captures=r["captures"], capture_h=hours(r["capture_s"]),
            model_h=hours(busy["model"]), tests_h=hours(busy["tests"]),
            waiting_on_background_h=hours(busy["waiting-on-background"]), output_tokens=tok))
    for lane, tk in sorted(no_log):
        rows.append(dict(lane=lane, ticket=tk, finished="no event log"))

    tfields = ["lane", "ticket", "start", "done", "finished", "elapsed_h", "wait_person_h", "asks", "returns",
               "failed_tries", "steps", "ticket_checks", "ticket_check_h", "agent_checks", "agent_check_h",
               "checks_cut_off", "captures", "capture_h", "model_h", "tests_h", "waiting_on_background_h",
               "output_tokens"]
    with open(out / "tickets.csv", "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=tfields, restval="")
        w.writeheader()
        w.writerows(rows)

    srows = []
    for s in steps:
        if not (since <= s["next_t"] < until):
            continue
        agent_s = (s["check_start"] - s["next_t"]).total_seconds() if s["check_start"] else ""
        srows.append(dict(lane=s["lane"], ticket=s["ticket"], step=s["step"], agent=s["agent"], mode=s["mode"],
                          try_=s["try_"], start=iso(s["next_t"]),
                          agent_min=round(agent_s / 60.0, 1) if agent_s != "" else "",
                          check_min=round(int(s["check_s"]) / 60.0, 1) if s["check_s"] != "" else "",
                          check_exit=s["check_exit"]))
    with open(out / "steps.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["lane", "ticket", "step", "agent", "mode", "try", "start", "agent_min", "check_min", "check_exit"])
        for s in srows:
            w.writerow([s["lane"], s["ticket"], s["step"], s["agent"], s["mode"], s["try_"], s["start"],
                        s["agent_min"], s["check_min"], s["check_exit"]])

    efields = ["lane", "session", "agent", "ticket", "category", "start", "end", "seconds",
               "input_tokens", "cache_read_tokens", "cache_write_tokens", "output_tokens", "detail"]
    with open(out / "events.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(efields)
        for x in acts:
            t = x["tok"] or {}
            w.writerow([x["lane"], x["session"], x["agent"], x["ticket"], x["category"], iso(x["start"]),
                        iso(x["end"]), round((x["end"] - x["start"]).total_seconds(), 1),
                        t.get("input_tokens", 0), t.get("cache_read_input_tokens", 0),
                        t.get("cache_creation_input_tokens", 0), t.get("output_tokens", 0), x["detail"]])

    # summary.md
    tot = defaultdict(float)
    for x in acts:
        tot[x["category"]] += (x["end"] - x["start"]).total_seconds()
    busy_total = sum(v for c, v in tot.items() if c not in NOT_BUSY)
    L = ["# Build records %s to %s" % (since.date(), until.date()), "",
         "Made by retro-analyze.sh from %d event-log lines and %d transcript activities. "
         "Every number is computed; none is estimated by an agent." % (sum(len(v) for v in by_lane.values()), len(acts)),
         "", "## Tickets", "",
         "| Lane | Ticket | Done | Elapsed h | Waiting for person h | ASKs | Returns | Failed tries | "
         "Checks by ticket.sh (h) | Checks by agents (h) | Cut off |",
         "| --- | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"]
    for r in rows:
        if r["finished"] == "no event log":
            L.append("| %s | %s | no event log | | | | | | | | |" % (r["lane"], r["ticket"]))
            continue
        L.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s (%s) | %s (%s) | %s |" % (
            r["lane"], r["ticket"], r["finished"], r["elapsed_h"], r["wait_person_h"], r["asks"], r["returns"],
            r["failed_tries"], r["ticket_checks"], r["ticket_check_h"], r["agent_checks"], r["agent_check_h"],
            r["checks_cut_off"]))
    L += ["", "A ticket with no event log was built before ticket.sh wrote one. Its timeline is not guessed.", "",
          "## Where the agents' time went (hours)", "", "| Activity | Hours | Share of busy time |",
          "| --- | ---: | ---: |"]
    for c, v in sorted(tot.items(), key=lambda kv: (-kv[1], kv[0])):
        share = ("%.0f%%" % (100 * v / busy_total)) if c not in NOT_BUSY and busy_total else "(not busy)"
        L.append("| %s | %.2f | %s |" % (c, v / 3600, share))
    un = sum((x["end"] - x["start"]).total_seconds() for x in acts if x["ticket"] == "unassigned"
             and x["category"] not in NOT_BUSY)
    L += ["", "Subagents count separately, so busy time can exceed wall time. "
          "Busy time outside any one open ticket (unassigned): %.2f h." % (un / 3600), "",
          "## Lanes", "", "| Lane | First record | Last record | Wall h | Unexplained h |", "| --- | --- | --- | ---: | ---: |"]
    for lane in sorted(set(list(by_lane) + [x["lane"] for x in acts])):
        iv = [(x["start"], x["end"]) for x in acts if x["lane"] == lane]
        evt = [d["_t"] for d in by_lane.get(lane, []) if since <= d["_t"] < until]
        pts = [p for p, _ in iv] + [q for _, q in iv] + evt
        if not pts:
            continue
        a0, a1 = min(pts), max(pts)
        steps_iv = [(s["next_t"], s["check_end"] or s["check_start"] or s["next_t"]) for s in steps
                    if s["lane"] == lane]
        known = iv + steps_iv + ask_iv.get(lane, [])
        covered = union_seconds([(max(p, a0), min(q, a1)) for p, q in known if q > p and p < a1 and q > a0])
        wall = (a1 - a0).total_seconds()
        L.append("| %s | %s | %s | %.2f | %.2f |" % (lane, iso(a0), iso(a1), wall / 3600, max(0.0, wall - covered) / 3600))
    L += ["", "Unexplained = time between a lane's first and last record with no transcript activity and no "
          "ticket step running. It should be near zero; large values mean missing records (a lost container, "
          "or a session the capture didn't see).", "",
          "## Longest single activities", "", "| Lane | Ticket | Agent | Activity | Minutes | Detail |",
          "| --- | --- | --- | --- | ---: | --- |"]
    for x in sorted((x for x in acts if x["category"] not in NOT_BUSY),
                    key=lambda x: (-(x["end"] - x["start"]).total_seconds(), x["start"]))[:15]:
        L.append("| %s | %s | %s | %s | %.1f | %s |" % (
            x["lane"], x["ticket"], x["agent"], x["category"], (x["end"] - x["start"]).total_seconds() / 60,
            x["detail"].replace("|", "\\|")[:100]))
    L += ["", "## Records the script couldn't read", "",
          "- Event-log lines: %d" % bad_events, "- Transcript lines: %d" % bad_lines]
    (out / "summary.md").write_text("\n".join(L) + "\n")
    print("ANALYZED: %d tickets, %d steps, %d activities, to %s" % (len(rows), len(srows), len(acts), out))
    return 0


sys.exit(main())
PY
