#!/usr/bin/env bash
# Proves doctor.sh --fresh catches a command that works only in a warm
# checkout: one that needs a generated file, or a package, that a fresh
# clone (like CI) doesn't have.
# Usage: tests/fresh.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
G() { git -c user.name=t -c user.email=t@example.invalid "$@"; }

p="$tmp/project"
mkdir -p "$p"
G -C "$p" init -q -b main
"$root/install.sh" "$p" docs-agent >/dev/null 2>&1 || say_fail "install.sh failed"

# The unit tests read a generated file and an installed package. Neither is
# committed.
printf 'gen/\nnode_modules/\n' > "$p/.gitignore"
cat > "$p/check.sh" <<'SH'
#!/bin/sh
[ -f gen/types.txt ] || { echo "error: cannot find gen/types.txt"; exit 1; }
[ -f node_modules/marker ] || { echo "error: cannot find node_modules/marker"; exit 1; }
echo "tests passed"
SH
printf '#!/bin/sh\nmkdir -p gen && echo types > gen/types.txt\n' > "$p/gen.sh"
mkdir -p "$p/gen" "$p/node_modules"
echo types > "$p/gen/types.txt"
touch "$p/node_modules/marker"

set_line() {
  sed "s|^- $1:.*|- $1: $2|" "$p/AGENTS.md" > "$p/AGENTS.md.new" && mv "$p/AGENTS.md.new" "$p/AGENTS.md"
}
set_line "Unit tests" '`sh check.sh`'
set_line "Lint docs" 'None'
G -C "$p" add -A
G -C "$p" commit -q -m setup --no-verify

# The warm checkout passes, so the plain doctor sees nothing wrong.
(cd "$p" && sh check.sh >/dev/null) || say_fail "the fixture's tests should pass in the warm checkout"

# 1. A fresh clone has neither the generated file nor the package.
out="$(cd "$p" && .agents/shared/doctor.sh --fresh 2>&1)"
if [ $? -eq 0 ] || ! echo "$out" | grep -q 'FAIL: "Unit tests" fails in a fresh clone'; then
  say_fail "doctor.sh --fresh should fail on a command that needs files only the warm checkout has. It printed:"
  echo "$out" | sed 's/^/    /'
fi
echo "ok: --fresh fails on a warm-only command"

# 2. The command generates its file, and "Install dependencies" installs the
#    package: now it works in a fresh clone too.
set_line "Unit tests" '`sh gen.sh \&\& sh check.sh`'
set_line "Install dependencies" '`mkdir -p node_modules \&\& touch node_modules/marker`'
G -C "$p" commit -q -am "generate first" --no-verify
out="$(cd "$p" && .agents/shared/doctor.sh --fresh 2>&1)"
if ! echo "$out" | grep -q 'Fresh clone: Unit tests works'; then
  say_fail "doctor.sh --fresh should pass once the command generates its file and dependencies install first. It printed:"
  echo "$out" | sed 's/^/    /'
fi
echo "ok: --fresh passes when the command prepares the clone"

# 3. Without --fresh, nothing is run.
out="$(cd "$p" && .agents/shared/doctor.sh 2>&1)"
echo "$out" | grep -q 'Fresh clone' && say_fail "doctor.sh without --fresh ran the commands"
echo "ok: plain doctor.sh runs no commands"

# 4. INSTALL.md rehearses one ticket before it reports, and ships the ticket.
grep -q '^10\. \*\*Smoke ticket\.\*\*' "$root/INSTALL.md" || say_fail "INSTALL.md has no \"Smoke ticket\" step before the report"
grep -q 'doctor.sh --fresh' "$root/INSTALL.md" || say_fail "INSTALL.md never runs doctor.sh --fresh"
grep -q '^- C1:' "$root/setup/smoke-ticket.md" 2>/dev/null || say_fail "setup/smoke-ticket.md is missing or has no criteria"
# The overnight build hit three things the first smoke ticket didn't cover:
# a path with [id] in it, a page test after a reset on a reloading server,
# and a second ticket's red tests next to the first one's.
grep -qF '[id]' "$root/setup/smoke-ticket.md" || say_fail "the smoke ticket has no route under an [id] folder"
grep -qi 'reset command, then opens' "$root/setup/smoke-ticket.md" || say_fail "the smoke ticket has no page test after a reset"
grep -q '^## SMOKE-2' "$root/setup/smoke-ticket.md" || say_fail "the smoke ticket has no SMOKE-2"
grep -q 'SMOKE-2' "$root/INSTALL.md" || say_fail "INSTALL.md doesn't run SMOKE-2"
echo "ok: INSTALL.md has the smoke ticket"

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
echo "RESULT: PASS"
