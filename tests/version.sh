#!/usr/bin/env bash
# Checks that install.sh records which library commit it installed, in
# .agents/VERSION, that doctor.sh shows it, and that install.sh warns when
# the agents clone is behind its origin/main. An update prints what to adopt
# from setup/adopt.md since the commit installed before.
# Usage: tests/version.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }

# A clone of this repo, one commit behind its origin/main.
lib="$tmp/agents"
git clone -q "$root" "$lib" 2>/dev/null || cp -R "$root" "$lib"
git -C "$lib" checkout -q --detach HEAD
git -C "$lib" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m "newer upstream commit"
git -C "$lib" update-ref refs/remotes/origin/main HEAD
git -C "$lib" checkout -q --detach HEAD~1
want="$(git -C "$lib" rev-parse HEAD)"

project="$tmp/project"
mkdir -p "$project"
git -C "$project" init -q -b main
out="$("$lib/install.sh" "$project" docs-agent 2>&1)"

if grep -qx "Agents library commit: $want" "$project/.agents/VERSION" 2>/dev/null; then
  ok "install.sh records the library commit in .agents/VERSION"
else
  say_fail "install.sh should write \"Agents library commit: $want\" to .agents/VERSION"
fi
if echo "$out" | grep -qF "this agents clone is 1 commits behind origin/main"; then
  ok "install.sh warns that the clone is behind origin/main"
else
  say_fail "install.sh should warn that the clone is 1 commit behind origin/main. Its output:"
  echo "$out" | tail -8 | sed 's/^/  /'
fi
if echo "$out" | grep -qF "Agents library: ${want:0:12}"; then
  ok "doctor.sh shows the library commit"
else
  say_fail "doctor.sh should print \"Agents library: ${want:0:12}\""
fi

# Up to date: no warning.
git -C "$lib" checkout -q --detach origin/main
out="$("$lib/install.sh" "$project" docs-agent 2>&1)"
if echo "$out" | grep -q 'behind origin/main'; then
  say_fail "install.sh warned although the clone is up to date"
else
  ok "no warning when the clone is up to date"
fi

# An update lists what to adopt since the commit installed before, and says
# it needs an approval file.
newest="$(sed -n 's/^## \([0-9-]\{10\}\)$/\1/p' "$root/setup/adopt.md" | head -n 1)"
first_item="$(awk '/^## [0-9]/{n++} n==1 && /^- \*\*/{print; exit}' "$root/setup/adopt.md" | cut -c1-30)"
sed -i.bak 's/^Commit date: .*/Commit date: 2000-01-01/' "$project/.agents/VERSION" && rm -f "$project/.agents/VERSION.bak"
out="$("$lib/install.sh" "$project" docs-agent 2>&1)"
if echo "$out" | grep -qF "New since your last install" && echo "$out" | grep -qF -- "$first_item"; then
  ok "an update from an old commit prints the adopt list"
else
  say_fail "an update from 2000-01-01 should print \"New since your last install\" and \"$first_item\""
fi
echo "$out" | grep -qF 'commit it with an approval file' || say_fail "an update should say it needs an approval file"
sed -i.bak "s/^Commit date: .*/Commit date: 2999-01-01/" "$project/.agents/VERSION" && rm -f "$project/.agents/VERSION.bak"
out="$("$lib/install.sh" "$project" docs-agent 2>&1)"
echo "$out" | grep -qF "New since your last install" && say_fail "an update newer than every adopt entry still printed the list"
[ -n "$newest" ] && ok "no adopt list when nothing is newer than $newest"

# INSTALL's update steps name the approval file, the hook, and the list.
sec="$(sed -n '/^## Updating the agents/,/^## /p' "$root/INSTALL.md")"
for want in 'approval file' 'SessionStart' 'adopt.md' 'KEEP_TAILORED=0'; do
  echo "$sec" | grep -qF -- "$want" || say_fail "INSTALL.md \"Updating the agents\" doesn't mention $want"
done

echo
if [ "$fail" -eq 0 ]; then
  echo "version: all passed"
else
  echo "version: FAILED"
  exit 1
fi
