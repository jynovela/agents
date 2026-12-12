#!/usr/bin/env python3
"""Findings log and stop rule for the experiment-plan loop.

The log is findings.md beside the plan. Python 3.9, standard library only.
Every command prints one result line last, starting with "RESULT:", and
exits 1 when that result is a failure.

Commands:
  check-plan <plan>
      Checks the plan has every section in order, a Stakes line, numbers in
      the decision rule, no template placeholders, and well-formed L<n>
      lines under "Threats and limitations".
  add-round <plan>
      Reads rigor-report.md beside the plan and adds its findings to the log
      as a new round, each with a log id (F1, F2, ...) and status open.
  close <plan> <F-id> fixed --quote "<text now in the plan>"
  close <plan> <F-id> rejected --reason "<the person's reason>"
  close <plan> <F-id> accepted --reason "<the person's reason>"
      Closes one finding. "fixed" needs a quote that is in the plan now.
      "rejected" and "accepted" add an L<n> line to the plan's "Threats and
      limitations" section, so the next fresh critic sees the reason.
  status <plan> [--max-rounds 4]
      Prints what to do next: CLOSE FINDINGS, RUN ROUND, STOP READY, or
      STOP CAP.
"""
import argparse
import os
import re
import sys

SECTIONS = [
    "Decision", "Stakes", "Claim", "Decision rule", "What would change my mind",
    "Arms", "Test items", "Measures", "Judges and raters", "Runs", "Analysis",
    "Threats and limitations",
]
FIND_RE = re.compile(
    r"^\s*-\s*(R\d+)\s*\|\s*(Fatal|Major|Minor)\s*\|\s*rule:\s*([a-z-]+)\s*\|"
    r"\s*([^|]+?)\s*\|\s*quote:\s*`([^`]*)`\s*\|\s*threatens:\s*([^|]*?)\s*\|"
    r"\s*problem:\s*([^|]*?)\s*\|\s*fix:\s*(.*?)\s*$")
LOG_RE = re.compile(r"^- (F\d+) \| round (\d+) (R\d+) \| (Fatal|Major|Minor) \| rule: ([a-z-]+) \| status: (.*)$")
LIM_RE = re.compile(r"^\s*-\s*L\d+\s*\|\s*(rejected|accepted)\s*\|\s*[^|]+\|\s*reason:\s*\S")


class Fail(Exception):
    pass


def read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def write(path, text):
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)


def log_path(plan):
    return os.path.join(os.path.dirname(plan) or ".", "findings.md")


def report_path(plan):
    return os.path.join(os.path.dirname(plan) or ".", "rigor-report.md")


def section_body(text, name):
    m = re.search(r"^## +" + re.escape(name) + r" *\n(.*?)(?=^## |\Z)", text, re.M | re.S)
    return m.group(1) if m else None


def check_plan(plan):
    text = read(plan)
    problems = []
    found = [m.group(1).strip() for m in re.finditer(r"^## +(.+?) *$", text, re.M)]
    order = [h for h in found if h in SECTIONS]
    for name in SECTIONS:
        if name not in found:
            problems.append(f'section "## {name}" is missing')
    if not problems and order != SECTIONS:
        problems.append("sections are out of order; use the order in ref/plan-template.md")
    if not re.search(r"^Stakes: *(low|medium|high)\b", text, re.M):
        problems.append('no line starting "Stakes: low", "Stakes: medium", or "Stakes: high"')
    rule = section_body(text, "Decision rule")
    if rule is not None and not re.search(r"\d", rule):
        problems.append('"Decision rule" has no numbers; say which result leads to which choice')
    for name in SECTIONS[:-1]:
        body = section_body(text, name)
        if body is not None and not body.strip():
            problems.append(f'section "{name}" is empty')
    for n, line in enumerate(text.splitlines(), 1):
        if re.search(r"\{[^{}]{3,}\}", line):
            problems.append(f"line {n} still has a template placeholder in braces")
    lims = section_body(text, "Threats and limitations") or ""
    for line in lims.splitlines():
        if re.match(r"^\s*-\s*L\d+", line) and not LIM_RE.match(line):
            problems.append(f'limitation line is malformed: "{line.strip()[:50]}"')
    for p in problems:
        print(f"FAIL: {p}")
    if problems:
        raise Fail(f"{len(problems)} problem(s) in {plan}")
    return f"plan {plan} has every section"


def load_log(plan):
    path = log_path(plan)
    if not os.path.exists(path):
        return path, f"# Findings log\n\nPlan: {plan}\n", [], 0
    text = read(path)
    entries = [m.groups() for m in (LOG_RE.match(l) for l in text.splitlines()) if m]
    rounds = len(re.findall(r"^## Round \d+", text, re.M))
    return path, text, entries, rounds


def add_round(plan):
    rpath = report_path(plan)
    if not os.path.exists(rpath):
        raise Fail(f"{rpath} not found; run a Rigor-Agent round first")
    report = read(rpath)
    vm = re.search(r"^Verdict: *(NOT READY|READY)\s*$", report, re.M)
    if not vm:
        raise Fail('report has no "Verdict: READY" or "Verdict: NOT READY" line')
    path, text, entries, rounds = load_log(plan)
    if any(e[5] == "open" for e in entries):
        raise Fail("close every open finding before adding a round")
    rnd = rounds + 1
    next_id = len(entries) + 1
    lines = [f"\n## Round {rnd}\n\n", f"Verdict: {vm.group(1)}\n\n"]
    count = 0
    for line in report.splitlines():
        m = FIND_RE.match(line)
        if not m:
            continue
        rid, sev, rule, _, quote, threatens, problem, fix = m.groups()
        lines.append(f"- F{next_id} | round {rnd} {rid} | {sev} | rule: {rule} | status: open\n")
        lines.append(f"  - quote: `{quote}`\n  - threatens: {threatens}\n  - problem: {problem}\n  - fix: {fix}\n")
        next_id += 1
        count += 1
    write(path, text.rstrip("\n") + "\n" + "".join(lines))
    return f"round {rnd} added to {path} with {count} finding(s), verdict {vm.group(1)}"


def close(plan, fid, how, quote, reason):
    path, text, entries, _ = load_log(plan)
    entry = next((e for e in entries if e[0] == fid), None)
    if entry is None:
        raise Fail(f"{fid} isn't in {path}")
    if entry[5] != "open":
        raise Fail(f"{fid} is already closed: {entry[5]}")
    plan_text = read(plan)
    if how == "fixed":
        if not quote or len(quote) < 5:
            raise Fail("fixed needs --quote with at least 5 characters of the new plan text")
        if quote not in plan_text:
            raise Fail("the quote isn't in the plan; edit the plan first, then quote it exactly")
        status = f"fixed: `{quote}`"
    else:
        if not reason or len(reason.strip()) < 5:
            raise Fail(f"{how} needs --reason in the person's own words")
        reason = " ".join(reason.split()).replace("|", "/")
        what = re.search(r"- problem: (.*)", text.split(f"- {fid} |", 1)[1]).group(1).strip()
        lims = section_body(plan_text, "Threats and limitations")
        if lims is None:
            raise Fail('the plan has no "## Threats and limitations" section')
        nums = [int(x) for x in re.findall(r"^\s*-\s*L(\d+)", lims, re.M)]
        lid = f"L{max(nums, default=0) + 1}"
        new_line = f"- {lid} | {how} | {fid} {entry[4]}: {what.replace('|', '/')[:120]} | reason: {reason}\n"
        kept = "\n".join(l for l in lims.splitlines() if l.strip() and l.strip() != "None yet.")
        new_body = "\n" + (kept + "\n" if kept else "") + new_line + "\n"
        start = re.search(r"^## +Threats and limitations *\n", plan_text, re.M).end()
        end = start + len(lims)
        write(plan, plan_text[:start] + new_body + plan_text[end:].lstrip("\n"))
        status = f"{how}: {reason} -> {lid}"
    old = next(l for l in text.splitlines() if l.startswith(f"- {fid} |"))
    write(path, text.replace(old, old.rsplit("status: ", 1)[0] + "status: " + status, 1))
    return f"{fid} closed as {how}"


def status(plan, max_rounds):
    _, text, entries, rounds = load_log(plan)
    open_ids = [e[0] for e in entries if e[5] == "open"]
    if open_ids:
        return f"CLOSE FINDINGS: {', '.join(open_ids)} still open"
    if rounds == 0:
        return "RUN ROUND: no rounds yet"
    last = re.findall(r"^## Round \d+\n+Verdict: (NOT READY|READY)", text, re.M)
    if last and last[-1] == "READY":
        return f"STOP READY: round {rounds} found nothing at Fatal or Major"
    if rounds >= max_rounds:
        return (f"STOP CAP: {rounds} rounds and the last still found Fatal or Major problems. "
                "Rethink the experiment before another round")
    return f"RUN ROUND: round {rounds + 1} of at most {max_rounds}"


def main(argv):
    ap = argparse.ArgumentParser(description="Findings log and stop rule for experiment plans.")
    sub = ap.add_subparsers(dest="cmd", required=True)
    for name in ("check-plan", "add-round"):
        sub.add_parser(name).add_argument("plan")
    p = sub.add_parser("close")
    p.add_argument("plan")
    p.add_argument("fid")
    p.add_argument("how", choices=["fixed", "rejected", "accepted"])
    p.add_argument("--quote")
    p.add_argument("--reason")
    p = sub.add_parser("status")
    p.add_argument("plan")
    p.add_argument("--max-rounds", type=int, default=4)
    a = ap.parse_args(argv)
    try:
        if not os.path.exists(a.plan):
            raise Fail(f"plan {a.plan} not found")
        if a.cmd == "check-plan":
            out = check_plan(a.plan)
        elif a.cmd == "add-round":
            out = add_round(a.plan)
        elif a.cmd == "close":
            out = close(a.plan, a.fid, a.how, a.quote, a.reason)
        else:
            out = status(a.plan, a.max_rounds)
    except Fail as e:
        print(f"RESULT: FAIL {e}")
        return 1
    print(f"RESULT: {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
