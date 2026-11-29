#!/usr/bin/env bash
# Writes the secrets manager's variables into .env.local. Prints variable
# NAMES only, never a value. Agents may run it; they never open or print what
# it writes.
#
# It owns one marked block in the file and replaces it in place. Every other
# line stays, so local values (database keys, ports) can live in the same
# file. A line outside the block that sets a name the secrets manager also
# has is dropped, so each name is set once. The file is written only when its
# content changes: a dev server that watches .env.local reloads on every write,
# and the reset script may run this before each test.
# Copy it to dev/pull-secrets.sh and fill in the TAILOR lines.
# See .agents/setup/accounts.md.
#
# Usage:
#   dev/pull-secrets.sh
#
# Needs BWS_ACCESS_TOKEN in the environment (the cloud environment's
# variables) and the Bitwarden Secrets Manager CLI, bws, on the PATH.
# Exit code 0 means the file holds at least one variable from the manager.
set -uo pipefail
cd "$(dirname "$0")/.."

# <!-- TAILOR: the file to write. It must be in .gitignore. -->
OUT="${OUT:-.env.local}"

# <!-- TAILOR: the dev project's ID in Secrets Manager. It isn't a secret.
# Leave it empty to read every project the machine account can read, which is
# only dev if you followed accounts.md. -->
BWS_PROJECT_ID="${BWS_PROJECT_ID:-}"

# The CLI to run. Tests point this at a fake one.
BWS_BIN="${BWS_BIN:-bws}"

fail() { echo "pull-secrets: FAIL: $*" >&2; exit 1; }

[ -n "${BWS_ACCESS_TOKEN:-}" ] \
  || fail "BWS_ACCESS_TOKEN is not set. Add it to the cloud environment's variables (accounts.md, Cloud agent environment)."
command -v "$BWS_BIN" > /dev/null 2>&1 \
  || fail "bws is not installed. Install the Bitwarden Secrets Manager CLI (accounts.md, Bitwarden Secrets Manager)."

umask 077
tmp="$OUT.tmp.$$"
err="$OUT.err.$$"
trap 'rm -f "$tmp" "$tmp.vars" "$tmp.new" "$err"' EXIT
BEGIN_MARK="# >>> pull-secrets: written by dev/pull-secrets.sh, edits here are replaced"
END_MARK="# <<< pull-secrets"

args=(secret list)
[ -n "$BWS_PROJECT_ID" ] && args+=("$BWS_PROJECT_ID")
args+=(--output env)
[ -n "${BWS_SERVER_URL:-}" ] && args+=(--server-url "$BWS_SERVER_URL")

# The CLI's output and errors go to files only, so no value reaches the screen.
"$BWS_BIN" "${args[@]}" > "$tmp" 2> "$err"
rc=$?
[ "$rc" -eq 0 ] \
  || fail "bws exited with $rc. Run dev/check-env.sh bitwarden to see whether the token or the host is the problem."

grep -E '^[A-Za-z_][A-Za-z0-9_]*=' "$tmp" > "$tmp.vars"
count="$(wc -l < "$tmp.vars" | tr -d ' ')"
[ "$count" -gt 0 ] \
  || fail "the secrets manager returned 0 secrets. Give the machine account \"Can read\" on the dev project, and add secrets to that project."

skipped="$(grep -c '^#' "$tmp" || true)"

# The new file: the old one with the block replaced where it was (or added
# at the end), and outside lines that set a managed name left out.
names="$(cut -d= -f1 "$tmp.vars" | tr '\n' ' ')"
old="$OUT"
[ -f "$old" ] || old=/dev/null
awk -v begin="$BEGIN_MARK" -v end="$END_MARK" -v names=" $names" -v vars="$tmp.vars" '
  function block(  l) {
    print begin
    while ((getline l < vars) > 0) print l
    close(vars)
    print end
    done = 1
  }
  $0 == begin { inside = 1; if (!done) block(); next }
  $0 == end { inside = 0; next }
  inside { next }
  /^(export[ \t]+)?[A-Za-z_][A-Za-z0-9_]*=/ {
    n = $0; sub(/^export[ \t]+/, "", n); sub(/=.*/, "", n)
    if (index(names, " " n " ")) next
  }
  { print }
  END { if (!done) block() }
' "$old" > "$tmp.new"

if [ -f "$OUT" ] && cmp -s "$tmp.new" "$OUT"; then
  echo "pull-secrets: $OUT already has these $count variables; left it as it was:"
else
  chmod 600 "$tmp.new"
  mv "$tmp.new" "$OUT"
  echo "pull-secrets: wrote $count variables to $OUT:"
fi
cut -d= -f1 "$tmp.vars" | sed 's/^/  /'
[ "${skipped:-0}" -gt 0 ] \
  && echo "pull-secrets: left out $skipped secrets whose names aren't valid variable names. Rename them in Secrets Manager."
if git rev-parse --git-dir > /dev/null 2>&1 && ! git check-ignore -q "$OUT"; then
  echo "pull-secrets: WARNING: $OUT is not in .gitignore. Add it before the next commit."
fi
exit 0
