#!/usr/bin/env bash
# Copies this checkout's build records to a records folder outside the repo,
# with secrets removed, for a retro to read later. Part of the optional retro
# capability: see .agents/setup/retro.md. Off unless a project turns it on.
#
# Usage, from the project root:
#   .agents/shared/retro-capture.sh --dest <records folder> [options]
#   .agents/shared/retro-capture.sh --dest <records folder> --check
#
#   --dest DIR          the records folder (or RETRO_DEST). It must be outside
#                       every git repository, so records are never committed.
#   --lane NAME         a short name for this checkout's lane (default: the
#                       checkout folder's name, lowercased)
#   --repo PATH         a checkout to copy (repeat for each worktree; default:
#                       this one)
#   --ticket ID         the ticket that just stopped, for the log only
#                       (default: RETRO_TICKET, which ticket.sh sets)
#   --projects-dir DIR  where Claude Code keeps transcripts (default:
#                       $CLAUDE_CONFIG_DIR/projects, else ~/.claude/projects)
#   --check             check the setup (python3, gitleaks, the records
#                       folder) and copy nothing. doctor.sh runs this.
#
# What it copies, into <dest>:
#   lanes/<lane>/<checkout>/runs/         .runs/ (the event log, reports, check output)
#   lanes/<lane>/<checkout>/runs-file-times.tsv, git-reflog.txt, git-log.txt
#   sessions/<lane>/<project>/<id>.jsonl  Claude Code transcripts of the
#                                         sessions that worked in a checkout:
#                                         those whose transcript names its
#                                         path. Other projects' sessions are
#                                         never copied, even in the same folder.
#   sessions/<lane>/<project>/<id>/       those sessions' subagent transcripts
#   sessions/<lane>/tasks/<id>/           those sessions' background command
#                                         output, when Claude Code kept it
#                                         under <temp>/claude-*/ (not a
#                                         documented location; skipped if absent)
# It never copies .env files, the app, or anything else.
#
# Secrets are removed in four layers before anything reaches <dest>:
#   1. values in the checkouts' .env* files that look like a key, token,
#      secret or password, or are 20 characters or longer (plain local URLs
#      such as http://localhost:3000 are kept);
#   2. the same for environment variables with such names;
#   3. everything gitleaks finds;
#   4. a second gitleaks scan must come back clean, or nothing is copied and
#      it exits 1.
# It never prints a secret. It appends its own cost (seconds, bytes,
# redactions) to <dest>/capture-log.tsv.
#
# Exit code 0: copied (or --check passed). 1: nothing copied; the line starting
# "CAPTURE FAILED:" says why. Needs python3 (3.9 or later) and gitleaks.

set -uo pipefail

command -v python3 >/dev/null 2>&1 || { echo "CAPTURE FAILED: python3 is not installed. Nothing was copied."; exit 1; }

python3 -I - "$@" <<'PY'
import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timezone
from pathlib import Path

SECRET_NAME = re.compile(r"(KEY|TOKEN|SECRET|PASSWORD|PASSWD|PRIVATE|CREDENTIAL|DATABASE_URL|DSN)", re.I)
MIN_LEN = 8
MAX_TASK_OUTPUT = 50_000_000


def die(msg):
    print("CAPTURE FAILED: " + msg)
    sys.exit(1)


def git(repo, *args):
    r = subprocess.run(["git", "-C", str(repo)] + list(args), capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else ""


def in_git_repo(path):
    """True when path, or its nearest existing parent, is inside a git work tree."""
    p = path
    while not p.exists() and p != p.parent:
        p = p.parent
    r = subprocess.run(["git", "-C", str(p), "rev-parse", "--is-inside-work-tree"],
                       capture_output=True, text=True)
    return r.returncode == 0 and r.stdout.strip() == "true"


def parse_env_file(p):
    out = {}
    try:
        lines = p.read_text(errors="replace").splitlines()
    except OSError:
        return out
    for line in lines:
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.replace("export ", "").strip()
        v = v.strip().strip('"').strip("'")
        if len(v) >= MIN_LEN:
            out[k] = v
    return out


def looks_secret(name, value):
    """A plain URL with no password in it is not a secret. Anything else
    counts when its name says key, token, secret or password, or when it is
    long enough to be one."""
    v = value.strip()
    if re.match(r"^https?://", v) and "@" not in v:
        return False
    return bool(SECRET_NAME.search(name)) or len(v) >= 20


def collect_secrets(repos):
    secrets = {}
    for repo in repos:
        for p in list(repo.glob(".env*")) + list(repo.glob("*/.env*")):
            if p.is_file() and not p.name.endswith(".example"):
                for k, v in parse_env_file(p).items():
                    if looks_secret(k, v):
                        secrets[v] = k
    for k, v in os.environ.items():
        if SECRET_NAME.search(k) and len(v) >= MIN_LEN and looks_secret(k, v):
            secrets[v] = k
    return secrets


def files_under(root):
    return [p for p in root.rglob("*") if p.is_file()]


def replace_in_tree(root, mapping):
    """mapping: secret value -> label. Returns the number of replacements."""
    if not mapping:
        return 0
    values = sorted(mapping, key=len, reverse=True)
    pattern = re.compile("|".join(re.escape(v) for v in values))
    count = 0
    for p in files_under(root):
        try:
            s = p.read_text(errors="surrogateescape")
        except OSError:
            continue
        new, n = pattern.subn(lambda m: "[REDACTED:" + re.sub(r"[^A-Za-z0-9_.-]", "_", mapping[m.group(0)]) + "]", s)
        if n:
            p.write_text(new, errors="surrogateescape")
            count += n
    return count


def gitleaks_findings(root, workdir):
    report = workdir / "gitleaks.json"
    r = subprocess.run(
        ["gitleaks", "dir", str(root), "--no-banner", "--log-level", "error",
         "--report-format", "json", "--report-path", str(report), "--exit-code", "0"],
        capture_output=True, text=True)
    if r.returncode != 0:
        die("gitleaks failed to run (exit %d). Nothing was copied." % r.returncode)
    try:
        data = json.loads(report.read_text() or "[]")
    except (OSError, ValueError):
        die("gitleaks wrote no readable report. Nothing was copied.")
    finally:
        try:
            report.unlink()
        except OSError:
            pass
    return data or []


def checkout_needles(repo):
    """The strings that show a transcript worked in this checkout: its path
    as given and as resolved (macOS /tmp is /private/tmp), as JSON writes it."""
    out = set()
    for p in (str(repo), os.path.realpath(str(repo))):
        out.add(p)
        out.add(json.dumps(p)[1:-1])
    return [n.encode() for n in out if len(n) > 1]


def mentions(path, needles):
    keep = max(len(n) for n in needles)
    tail = b""
    try:
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                buf = tail + chunk
                if any(n in buf for n in needles):
                    return True
                tail = buf[-keep:]
    except OSError:
        pass
    return False


def stage_sessions(src, out, needles):
    """Main transcripts that name a checkout, with their subagent folders.
    Returns the session ids and the number of files copied."""
    ids, n = [], 0
    if not src.is_dir():
        return ids, n
    for proj in sorted(p for p in src.iterdir() if p.is_dir()):
        for main in sorted(proj.glob("*.jsonl")):
            if not mentions(main, needles):
                continue
            ids.append(main.stem)
            dst = out / proj.name / main.name
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(main, dst)
            n += 1
            sub = proj / main.stem
            if sub.is_dir():
                for f in sub.rglob("*.jsonl"):
                    d = out / proj.name / main.stem / f.relative_to(sub)
                    d.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copy2(f, d)
                    n += 1
    return ids, n


def stage_tasks(out, ids):
    """Background command output of the chosen sessions only."""
    n = 0
    want = set(ids)
    roots = {Path("/tmp"), Path(tempfile.gettempdir())}
    for root in roots:
        for p in root.glob("claude-*/*/*/tasks/*.output"):
            sid = p.parent.parent.name
            try:
                if sid not in want or not p.is_file() or p.stat().st_size > MAX_TASK_OUTPUT:
                    continue
            except OSError:
                continue
            d = out / "tasks" / sid / p.name
            d.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(p, d)
            n += 1
    return n


def stage_runs(repo, out):
    runs = repo / ".runs"
    if not runs.is_dir():
        return
    shutil.copytree(runs, out / "runs", symlinks=False, dirs_exist_ok=True)
    rows = []
    for p in sorted(runs.rglob("*")):
        if p.is_file():
            st = p.stat()
            t = datetime.fromtimestamp(st.st_mtime, timezone.utc).isoformat(timespec="seconds")
            rows.append("%s\t%d\t%s" % (t, st.st_size, p.relative_to(runs)))
    (out / "runs-file-times.tsv").write_text("mtime_utc\tbytes\tpath\n" + "".join(r + "\n" for r in rows))


def stage_git(repo, out):
    (out / "git-reflog.txt").write_text(git(repo, "reflog", "--all", "--date=iso-strict", "--format=%H\t%gd\t%gs"))
    (out / "git-log.txt").write_text(git(repo, "log", "--all", "--date=iso-strict",
                                         "--format=%H\t%P\t%aI\t%cI\t%D\t%s", "-n", "2000"))


def main():
    ap = argparse.ArgumentParser(prog="retro-capture.sh")
    ap.add_argument("--dest", default=os.environ.get("RETRO_DEST", ""))
    ap.add_argument("--lane", default="")
    ap.add_argument("--repo", action="append", default=[])
    ap.add_argument("--ticket", default=os.environ.get("RETRO_TICKET", ""))
    conf = os.environ.get("CLAUDE_CONFIG_DIR") or str(Path.home() / ".claude")
    ap.add_argument("--projects-dir", default=str(Path(conf) / "projects"))
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()

    if not a.dest:
        die("give --dest or set RETRO_DEST: the records folder, outside the repo.")
    dest = Path(os.path.abspath(os.path.expanduser(a.dest)))
    if in_git_repo(dest):
        die("the records folder %s is inside a git repository. Records must never be committed: pick a folder outside every repo." % dest)
    top = git(".", "rev-parse", "--show-toplevel").strip()
    repos = [Path(os.path.abspath(os.path.expanduser(r))) for r in a.repo] or ([Path(top)] if top else [])
    if not repos:
        die("this folder is not a git checkout. Run it from the project root, or give --repo.")
    for r in repos:
        if not (r / ".git").exists():
            die("%s is not a git checkout." % r)
    lane = (a.lane or repos[0].name).lower()
    lane = re.sub(r"[^a-z0-9-]+", "-", lane).strip("-") or "lane"
    if not shutil.which("gitleaks"):
        die("gitleaks is not installed, so the copy can't be scanned. Nothing was copied. See .agents/setup/security.md.")
    try:
        dest.mkdir(parents=True, exist_ok=True)
        probe = dest / ".write-test"
        probe.write_text("")
        probe.unlink()
    except OSError:
        die("can't write to the records folder %s." % dest)
    if a.check:
        print("CAPTURE READY: python3 %d.%d, gitleaks found, records folder %s is writable and outside every repo."
              % (sys.version_info[0], sys.version_info[1], dest))
        return 0

    t0 = time.time()
    work = Path(tempfile.mkdtemp(prefix="retro-capture-"))
    stage = work / "stage"
    try:
        needles = []
        for r in repos:
            needles += checkout_needles(r)
        sess_out = stage / "sessions" / lane
        ids, n_sessions = stage_sessions(Path(a.projects_dir), sess_out, needles)
        n_tasks = stage_tasks(sess_out, ids)
        for r in repos:
            out = stage / "lanes" / lane / r.name
            out.mkdir(parents=True, exist_ok=True)
            stage_runs(r, out)
            stage_git(r, out)

        redacted = replace_in_tree(stage, collect_secrets(repos))
        found = gitleaks_findings(stage, work)
        extra = {f["Secret"]: f.get("RuleID", "gitleaks") for f in found if f.get("Secret")}
        redacted += replace_in_tree(stage, extra)
        left = gitleaks_findings(stage, work)
        if left:
            where = sorted({"%s (%s)" % (os.path.relpath(f.get("File", "?"), str(stage)), f.get("RuleID", "?"))
                            for f in left})
            die("gitleaks still finds secrets after redaction, in: %s. Nothing was copied." % ", ".join(where[:5]))

        files = files_under(stage)
        nbytes = sum(p.stat().st_size for p in files)
        for p in files:
            d = dest / p.relative_to(stage)
            d.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(p, d)
        secs = time.time() - t0
        log = dest / "capture-log.tsv"
        new = not log.exists()
        with log.open("a") as f:
            if new:
                f.write("time_utc\tlane\tticket\tseconds\tbytes\ttranscripts\ttask_outputs\tredactions\n")
            f.write("%s\t%s\t%s\t%.1f\t%d\t%d\t%d\t%d\n" % (
                datetime.now(timezone.utc).isoformat(timespec="seconds"), lane,
                re.sub(r"\s", " ", a.ticket), secs, nbytes, n_sessions, n_tasks, redacted))
        print("CAPTURED: lane %s, %d transcripts, %d task outputs, %.1f MB, %d redactions, %.0f s, to %s"
              % (lane, n_sessions, n_tasks, nbytes / 1e6, redacted, secs, dest))
        return 0
    finally:
        shutil.rmtree(work, ignore_errors=True)


sys.exit(main())
PY
