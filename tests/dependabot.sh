#!/usr/bin/env bash
# Checks that install.sh writes .github/dependabot.yml with an entry for each
# ecosystem the project uses, adds new ones to a file it wrote, never changes
# a file the project wrote itself, and writes an auto-merge workflow that
# leaves major updates for a person.
# Usage: tests/dependabot.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }

new_project() {
  mkdir -p "$1"
  git -C "$1" init -q -b main
}

# Ecosystems listed in a dependabot.yml, sorted, on one line.
listed() {
  sed -n 's/^ *- package-ecosystem: *"\([^"]*\)".*/\1/p' "$1" | sort | tr '\n' ' '
}

# 1. A new project with npm and pip files gets npm, pip, and github-actions.
p="$tmp/new"
new_project "$p"
echo '{"name": "x"}' > "$p/package.json"
echo 'httpx==0.27.2' > "$p/requirements.txt"
"$root/install.sh" "$p" docs-agent >/dev/null 2>&1
f="$p/.github/dependabot.yml"
if [ "$(listed "$f" 2>/dev/null)" = "github-actions npm pip " ]; then
  ok "install.sh writes dependabot.yml for npm, pip, and github-actions"
else
  say_fail "dependabot.yml should list github-actions npm pip, lists: $(listed "$f" 2>/dev/null)"
fi
grep -q 'interval: "weekly"' "$f" 2>/dev/null ||
  say_fail "dependabot.yml version updates should be weekly"
grep -q 'major-updates:' "$f" 2>/dev/null ||
  say_fail "dependabot.yml should put major updates in their own group"
! grep -q 'applies-to: security-updates' "$f" 2>/dev/null ||
  say_fail "dependabot.yml should leave security updates one per fix"
m="$p/.github/workflows/dependabot-automerge.yml"
if grep -q 'gh pr merge .*--match-head-commit' "$m" 2>/dev/null && grep -q '\*major-updates\*)' "$m"; then
  ok "install.sh writes the auto-merge workflow, which skips major updates"
else
  say_fail "install.sh should write $m, merging with --match-head-commit and skipping major-updates"
fi
if command -v python3 >/dev/null && python3 -c 'import yaml' 2>/dev/null; then
  python3 -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); assert d["version"] == 2 and len(d["updates"]) == 3' "$f" ||
    say_fail "dependabot.yml isn't valid YAML with 3 updates"
  python3 -c 'import sys, yaml; yaml.safe_load(open(sys.argv[1]))' "$m" ||
    say_fail "the auto-merge workflow isn't valid YAML"
fi

# 2. A package file added later: an update adds its entry and keeps the
#    lines already there, including a person's edit.
sed -i.bak 's/open-pull-requests-limit: 5/open-pull-requests-limit: 0/' "$f" && rm -f "$f.bak"
before="$(cat "$f")"
echo 'module x' > "$p/go.mod"
"$root/install.sh" "$p" docs-agent >/dev/null 2>&1
if [ "$(listed "$f")" = "github-actions gomod npm pip " ] && [ "$(head -c ${#before} "$f")" = "$before" ]; then
  ok "an update adds gomod and keeps every line already there"
else
  say_fail "an update should add gomod after the lines already there. Lists: $(listed "$f")"
fi
after="$(cat "$f")"
"$root/install.sh" "$p" docs-agent >/dev/null 2>&1
[ "$after" = "$(cat "$f")" ] && ok "installing again changes nothing" ||
  say_fail "installing again changed dependabot.yml"

# 3. A dependabot.yml the project wrote itself is never changed.
p="$tmp/own"
new_project "$p"
echo '{"name": "x"}' > "$p/package.json"
mkdir -p "$p/.github"
printf 'version: 2\nupdates:\n  - package-ecosystem: "github-actions"\n    directory: "/"\n    schedule:\n      interval: "weekly"\n' > "$p/.github/dependabot.yml"
mkdir -p "$p/.github/workflows"
echo 'name: own-automerge' > "$p/.github/workflows/dependabot-automerge.yml"
own="$(cat "$p/.github/dependabot.yml" "$p/.github/workflows/dependabot-automerge.yml")"
out="$("$root/install.sh" "$p" docs-agent 2>&1)"
if [ "$own" = "$(cat "$p/.github/dependabot.yml" "$p/.github/workflows/dependabot-automerge.yml")" ]; then
  ok "a dependabot.yml and auto-merge workflow the project wrote are not changed"
else
  say_fail "install.sh changed a dependabot.yml or auto-merge workflow the project wrote"
fi
if echo "$out" | grep -q 'ADD BY HAND: .github/dependabot.yml has no entry for npm'; then
  ok "it prints an ADD BY HAND block for the missing npm entry"
else
  say_fail "install.sh should print ADD BY HAND for npm. Its output:"
  echo "$out" | grep -i dependabot | sed 's/^/  /'
fi

# 4. The person is told how to turn on alerts and security updates.
grep -qF 'settings/security_analysis' "$root/setup/security.md" ||
  say_fail "setup/security.md should link the settings page that turns on security updates"
grep -qF '"Settings the person turns on"' "$root/INSTALL.md" ||
  say_fail "INSTALL.md's report should send the person to the Dependabot settings"

exit "$fail"
