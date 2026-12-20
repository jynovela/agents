#!/usr/bin/env bash
# Renumbers a ticket branch's own Django migrations when they clash with the
# base branch's, after the base was merged in.
#
# Usage: .agents/shared/migration-renumber.sh <base-ref>
#   Run it from the repo root, on the ticket branch, after merging <base-ref>
#   (such as origin/main) and committing the merge.
#
# Two tickets that run side by side each add the next migration in the same
# app, say core/0004_a.py and core/0004_b.py. Once one lands and the other
# merges it in, the app has two leaf migrations and won't start. Django's
# own answer, a merge migration, keeps both numbers forever. This script
# instead moves the ticket's own migrations after the base's:
#
#   - The ticket's own migrations are the NNNN_*.py files under a
#     migrations/ folder that <base-ref> doesn't have.
#   - In each app where those clash (a number the base already uses, a
#     number not after the base's last one, or more than one leaf), they are
#     renamed in order to the numbers after the base's last migration, so
#     0004_b.py becomes 0005_b.py. A file beside it with the same name and
#     another extension (0004_b.sql) moves with it.
#   - The first of them now depends on the base's leaf migration in that app.
#   - Every reference to an old name is rewritten: ("app", "old") in any
#     migration file, and the bare old name in the renamed file itself and in
#     the other files the ticket changed (a README line, for example).
#
# It only edits the working tree (git mv and file edits); the caller
# commits. It parses migration files with Python's ast and never imports
# Django or touches a database.
#
# Prints one line per renamed file. Exit codes:
#   0  nothing to do, or renumbered (see "git status")
#   1  a clash it can't fix safely; nothing was changed
#   2  usage error

set -uo pipefail

base="${1:-}"
[ -n "$base" ] || { echo "usage: $0 <base-ref>" >&2; exit 2; }
git rev-parse --verify -q "$base^{commit}" >/dev/null || { echo "migration-renumber: $base is not a commit." >&2; exit 2; }

py=""
for c in .venv/bin/python python3 python; do
  if command -v "$c" >/dev/null 2>&1 || [ -x "$c" ]; then py="$c"; break; fi
done
[ -n "$py" ] || { echo "migration-renumber: no python found, so nothing was checked."; exit 1; }

"$py" -I - "$base" <<'PY'
import ast
import os
import re
import subprocess
import sys

base = sys.argv[1]
NAME = re.compile(r"^(\d{4})(_.+)?\.py$")


def git(*args):
    return subprocess.run(["git", *args], capture_output=True, text=True, check=True).stdout


def deps_of(source):
    """The literal (app, name) pairs in a Migration class's dependencies."""
    try:
        tree = ast.parse(source)
    except SyntaxError:
        return None
    out = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Assign) and any(
            isinstance(t, ast.Name) and t.id == "dependencies" for t in node.targets
        ):
            if isinstance(node.value, (ast.List, ast.Tuple)):
                for el in node.value.elts:
                    if (
                        isinstance(el, ast.Tuple)
                        and len(el.elts) == 2
                        and all(isinstance(e, ast.Constant) and isinstance(e.value, str) for e in el.elts)
                    ):
                        out.append((el.elts[0].value, el.elts[1].value))
    return out


def leaves(app_label, sources):
    """Migration names in one app that no other migration in it depends on."""
    used = set()
    for src in sources.values():
        for a, n in deps_of(src) or []:
            if a == app_label:
                used.add(n)
    return sorted(set(sources) - used)


# Migration files: <dir>/migrations/NNNN_name.py
def is_migration(path):
    parts = path.split("/")
    return len(parts) >= 2 and parts[-2] == "migrations" and NAME.match(parts[-1]) is not None


added = [p for p in git("diff", "--name-only", "--diff-filter=A", base, "HEAD").splitlines() if is_migration(p)]
if not added:
    sys.exit(0)

changed = [p for p in git("diff", "--name-only", base, "HEAD").splitlines()]
base_files = set(git("ls-tree", "-r", "--name-only", base).splitlines())

by_dir = {}
for p in added:
    by_dir.setdefault(os.path.dirname(p), []).append(p)

renames = []  # (app_label, old_path, new_path, old_stem, new_stem)
dep_fixes = []  # (path, app_label, old_dep, new_dep)
problems = []

for mdir, own in sorted(by_dir.items()):
    app_label = os.path.basename(os.path.dirname(mdir))
    base_migs = sorted(p for p in base_files if os.path.dirname(p) == mdir and is_migration(p))
    if not base_migs:
        continue  # a new app: nothing to clash with
    base_src = {os.path.basename(p)[:-3]: git("show", f"{base}:{p}") for p in base_migs}
    base_leaf = leaves(app_label, base_src)
    if len(base_leaf) != 1:
        problems.append(f"{mdir}: the base branch {base} itself has {len(base_leaf)} leaf migrations ({', '.join(base_leaf)})")
        continue
    base_leaf = base_leaf[0]
    base_nums = {int(n[:4]) for n in base_src}
    top = max(base_nums)

    own = sorted(own, key=lambda p: (int(os.path.basename(p)[:4]), os.path.basename(p)))
    own_src = {}
    for p in own:
        with open(p, encoding="utf-8") as f:
            own_src[os.path.basename(p)[:-3]] = f.read()
    for stem, src in own_src.items():
        if deps_of(src) is None:
            problems.append(f"{mdir}/{stem}.py doesn't parse as Python")
    all_now = dict(base_src)
    all_now.update(own_src)
    own_nums = [int(s[:4]) for s in own_src]
    clash = (
        len(leaves(app_label, all_now)) != 1
        or any(n <= top for n in own_nums)
        or len(set(own_nums)) != len(own_nums)
    )
    if not clash:
        continue

    # The ticket's migrations whose same-app dependencies are all in the base
    # start its chain; each must have exactly one, which becomes the base leaf.
    for stem, src in own_src.items():
        same = [n for a, n in deps_of(src) or [] if a == app_label]
        if same and all(n in base_src for n in same):
            if len(same) != 1:
                problems.append(f"{mdir}/{stem}.py depends on {len(same)} of the base's migrations; a merge migration needs a person")
            elif same[0] != base_leaf:
                dep_fixes.append((f"{mdir}/{stem}.py", app_label, same[0], base_leaf))

    for i, p in enumerate(own):
        old = os.path.basename(p)[:-3]
        new = f"{top + 1 + i:04d}{old[4:]}"
        if new != old:
            renames.append((app_label, p, f"{mdir}/{new}.py", old, new))

if problems:
    print("Can't renumber migrations safely, so nothing was changed:")
    for p in problems:
        print(f"- {p}")
    sys.exit(1)
if not renames and not dep_fixes:
    sys.exit(0)

new_names = {(a, n) for a, _, _, _, n in renames}
taken = {(os.path.basename(os.path.dirname(os.path.dirname(p))), os.path.basename(p)[:-3]) for p in base_files if is_migration(p)}
for a, _, _, _, n in renames:
    if (a, n) in taken:
        print(f"Can't renumber migrations safely, so nothing was changed:\n- {a}: the new name {n} is taken")
        sys.exit(1)

stem_map = {(a, o): n for a, _, _, o, n in renames}
bare_map = {}
for a, _, _, o, n in renames:
    bare_map.setdefault(o, set()).add(n)
bare_map = {o: next(iter(ns)) for o, ns in bare_map.items() if len(ns) == 1}

# Rename the files and their same-stem companions (0004_x.sql).
moves = []
for a, old_path, new_path, old, new in renames:
    d = os.path.dirname(old_path)
    for f in sorted(os.listdir(d)):
        if f == old + ".py" or (f.startswith(old + ".") and not f.endswith(".pyc")):
            moves.append((f"{d}/{f}", f"{d}/{new}{f[len(old):]}"))
# Move through temporary names so 0004->0005 and 0005->0006 can't collide.
for i, (src, _) in enumerate(moves):
    subprocess.run(["git", "mv", src, f"{src}.renumber-{i}"], check=True)
for i, (src, dst) in enumerate(moves):
    subprocess.run(["git", "mv", f"{src}.renumber-{i}", dst], check=True)
    print(f"Renamed {src} -> {dst}")

path_map = {s: d for s, d in moves}
dep_fixes = [(path_map.get(p, p), a, o, n) for p, a, o, n in dep_fixes]
renamed_new = {d for _, d in moves}
changed_now = {path_map.get(p, p) for p in changed}

tuple_re = re.compile(r"""(\(\s*(['"])([\w.]+)\2\s*,\s*(['"]))([\w]+)(\4\s*\))""")


def fix_tuples(text, mapping):
    def sub(m):
        key = (m.group(3), m.group(5))
        if key in mapping:
            return m.group(1) + mapping[key] + m.group(6)
        return m.group(0)
    return tuple_re.sub(sub, text)


def fix_bare(text):
    if not bare_map:
        return text
    pat = re.compile(r"(?<![\w])(" + "|".join(re.escape(o) for o in sorted(bare_map, key=len, reverse=True)) + r")(?![\w])")
    return pat.sub(lambda m: bare_map[m.group(1)], text)


# Every migration file in the tree, and every text file the ticket changed.
all_migs = [p for p in git("ls-files").splitlines() if is_migration(p)]
all_migs = [path_map.get(p, p) for p in all_migs] + [d for d in renamed_new if d.endswith(".py")]
targets = set(all_migs) | changed_now
for path in sorted(targets):
    if not os.path.isfile(path):
        continue
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except (UnicodeDecodeError, OSError):
        continue
    new_text = text
    if is_migration(path):
        new_text = fix_tuples(new_text, stem_map)
        for p, a, o, n in dep_fixes:
            if p == path:
                new_text = fix_tuples(new_text, {(a, o): n})
    if path in renamed_new or path in changed_now:
        new_text = fix_bare(new_text)
    if new_text != text:
        with open(path, "w", encoding="utf-8") as f:
            f.write(new_text)
        if path not in renamed_new:
            print(f"Updated references in {path}")

for p, a, o, n in dep_fixes:
    print(f"{p} now depends on ({a}, {n}) instead of ({a}, {o})")

# Check the result: one leaf per app that was touched.
bad = []
for mdir in sorted({os.path.dirname(d) for _, d in moves} | {os.path.dirname(p) for p, *_ in dep_fixes}):
    app_label = os.path.basename(os.path.dirname(mdir))
    srcs = {}
    for f in os.listdir(mdir):
        if NAME.match(f):
            with open(f"{mdir}/{f}", encoding="utf-8") as fh:
                srcs[f[:-3]] = fh.read()
    lv = leaves(app_label, srcs)
    nums = [int(s[:4]) for s in srcs]
    if len(lv) != 1 or len(set(nums)) != len(nums):
        bad.append(f"{mdir}: {len(lv)} leaf migrations after renumbering ({', '.join(lv)})")
if bad:
    print("The renumbered migrations still clash:")
    for b in bad:
        print(f"- {b}")
    sys.exit(1)
PY
