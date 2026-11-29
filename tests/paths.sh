#!/usr/bin/env bash
# Checks that paths are matched literally, never as regular expressions.
# Next.js route folders such as src/app/api/v1/[...path]/ hold regex
# characters: used as a pattern, "[...path]" is a character class that never
# matches the path itself, and "." matches any character, so a report could
# list the wrong file and pass.
#
# 1. Runs the real Review-Agent and Security-Agent checks on a branch that adds
#    a risky line under [...path]/ and one in src/auth.ts. A report that lists
#    both must pass the risky-lines step; a report that lists src/authXts
#    instead of src/auth.ts must fail it.
# 2. Scans every check script for a grep or sed pattern that holds a
#    lowercase variable without rx_escape (shared/lib.sh) or grep -F.
#    Uppercase variables are settings that hold regexes on purpose.
#
# Usage: tests/paths.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }

# ---- 1. The checks on a path with regex characters --------------------------
repo="$tmp/repo"
mkdir -p "$repo" && cd "$repo" || exit 1
git init -q -b main
git config user.email t@example.com
git config user.name t
echo "# app" > README.md
git add . && git commit -qm base
git checkout -qb ticket
route='src/app/api/v1/[...path]/route.ts'
mkdir -p "$(dirname "$route")"
printf '%s\n' 'export async function GET(req: Request) {' \
  '  const token = req.headers.get("Authorization");' '}' > "$route"
printf '%s\n' 'export const header = "Authorization";' > src/auth.ts
git add . && git commit -qm "add the route"

# $1 = file, $2 = the line for the route, $3 = the line for src/auth.ts
write_report() {
  cat > "$1" <<EOF
Verdict: APPROVED

Criteria:
- None

Changes:
- None

Risky lines:
- $2
- $3

Findings:
- None

Security flags:
- None

Not checked:
- None

Verify:
- None
EOF
}

# Runs one check and prints only its risky-line failures.
risky_fails() {
  "$@" 2>&1 | grep -E '^FAIL: risky line' || true
}

for agent in review security; do
  case "$agent" in
    review) good_route="$route:2: serves C1"; good_auth="src/auth.ts:1: serves C1"; bad_auth="src/authXts:1: serves C1" ;;
    security) good_route="$route:2 safe: reads the header only"; good_auth="src/auth.ts:1 safe: a constant"; bad_auth="src/authXts:1 safe: a constant" ;;
  esac
  check="$root/agents/$agent-agent/check.sh"

  write_report "$tmp/good.md" "$good_route" "$good_auth"
  out="$(risky_fails env BASE=main "$check" "$tmp/good.md" main)"
  if [ -z "$out" ]; then
    ok "$agent: a report that lists the [...path] line passes the risky-lines step"
  else
    say_fail "$agent: a correct report fails the risky-lines step:"
    echo "$out" | sed 's/^/  /'
  fi

  write_report "$tmp/bad.md" "$good_route" "$bad_auth"
  out="$(risky_fails env BASE=main "$check" "$tmp/bad.md" main)"
  if echo "$out" | grep -qF 'risky line src/auth.ts:1'; then
    ok "$agent: a report that lists src/authXts for src/auth.ts fails"
  else
    say_fail "$agent: a report that lists the wrong file (src/authXts) passes the risky-lines step"
  fi
done

# ---- 2. No unescaped variable in a pattern ----------------------------------
cd "$root" || exit 1
# Variables that hold a regex on purpose: check_scope's argument and the
# implementer's handoff pattern.
REGEX_VARS='allowed|pattern'
hits=0
for f in agents/*/check.sh agents/*/tools/*.sh shared/*.sh flow/*.sh flow/*/*.sh; do
  [ -f "$f" ] || continue
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    n="${l%%:*}"
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      flags="$(echo "$p" | sed -E 's/^(grep|sed)(( -[A-Za-z]+)*).*/\2/')"
      case "$flags" in *F*) continue ;; esac
      body="${p#*\"}"
      # sed -n "${n}p" and "${a},${b}p" print lines by number; that isn't a pattern.
      echo "$p" | grep -Eq '^sed -n "\$\{[a-z_#:*%]+\}(,\$\{[0-9a-z_]+\})?p' && continue
      body="$(echo "$body" | sed -E "s/\\\$\\{?($REGEX_VARS)\\}?//g")"
      echo "$body" | grep -Eq '\$\{?[a-z_]' || continue
      say_fail "$f:$n puts a variable into a pattern without rx_escape or grep -F: $p"
      hits=$((hits + 1))
    done <<< "$(echo "${l#*:}" | grep -oE '(grep|sed)( -[A-Za-z]+)*( --)? "[^"]*' || true)"
  done <<< "$(grep -nE '(grep|sed)( -[A-Za-z]+)*( --)? "' "$f" || true)"
done
[ "$hits" -eq 0 ] && ok "every variable in a grep or sed pattern goes through rx_escape or grep -F"

echo
if [ "$fail" -eq 0 ]; then
  echo "paths: all passed"
else
  echo "paths: FAILED"
  exit 1
fi
