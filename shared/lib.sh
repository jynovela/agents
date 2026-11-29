#!/usr/bin/env bash
# Shared helpers for the check scripts. Source it; don't run it.
#   . "$(dirname "$0")/../../shared/lib.sh"   (from an agent folder)
#
# Every check reads uncommitted changes against HEAD. Secret values are never
# printed: only file names.

fail=0

# Escapes a value for an extended regex (grep -E, sed -E), so a path such as
# src/app/api/[...path]/route.ts matches only itself. Use it, or grep -F, for
# every path, name, or ID put into a pattern. tests/paths.sh enforces this.
rx_escape() { printf '%s' "$1" | sed 's/[][\\.*^$+?(){}|/]/\\&/g'; }

say_fail() { echo "FAIL: $*"; fail=1; }

# Changed and untracked files, one per line.
changed_files() {
  { git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u
}

# Added lines of one file as "<n>:+<text>". A new untracked file counts as all
# added.
added_lines() {
  if git ls-files --error-unmatch "$1" >/dev/null 2>&1; then
    git diff -U0 HEAD -- "$1" | grep -n '^+[^+]' || true
  else
    grep -n '' "$1" | sed 's/^\([0-9]*\):/\1:+/' || true
  fi
}

# Fails on changed files that don't match the extended regex in $1.
check_scope() {
  local allowed="$1" changed outside
  changed="$(changed_files)"
  echo "== Changed files"
  if [ -z "$changed" ]; then
    echo "No uncommitted changes. If the agent committed, that breaks its rules."
    return
  fi
  echo "$changed"
  outside="$(echo "$changed" | grep -Ev "$allowed" || true)"
  if [ -n "$outside" ]; then
    say_fail "changed files outside the allowed paths:"
    echo "$outside" | sed 's/^/  /'
  fi
}

# True when $1 holds a long token that mixes letters and digits, or a known
# key prefix. Names made of short words joined by _ or - don't count.
secret_like() {
  echo "$1" | grep -Eq -- '(-----BEGIN [A-Z ]*PRIVATE KEY|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{30,}|sk-[A-Za-z0-9]{20,}|xox[abpr]-)' \
    || echo "$1" | grep -Eo '[A-Za-z0-9_+/=-]{24,}' | grep -v '^-*$' \
         | grep -Ev '^([A-Za-z0-9]{1,12}[_/-])+[A-Za-z0-9]{1,12}$' | grep -Eq '[0-9]'
}

# Long tokens that mix letters and digits, or known key prefixes, in added
# lines of every changed file. Names made of short words joined by _, -, or /
# (like test_c1_limit_and_offset_2 or design/screens/S2-item-detail) don't
# count. Runs gitleaks too when it's installed.
check_secrets() {
  local f line text hits=0
  echo "== Secret scan on added lines"
  for f in $(changed_files); do
    [ -f "$f" ] || continue
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      text="${line#*:}"
      if secret_like "$text"; then
        say_fail "possible secret added in $f (value not shown)"
        hits=$((hits + 1))
        break
      fi
    done <<< "$(added_lines "$f")"
  done
  if command -v gitleaks >/dev/null 2>&1; then
    for f in $(changed_files); do
      [ -f "$f" ] || continue
      gitleaks dir --no-banner --redact "$f" >/dev/null 2>&1 || say_fail "gitleaks found a secret in $f"
    done
  else
    echo "gitleaks not installed; ran the built-in pattern check only."
  fi
  [ "$hits" -eq 0 ] && echo "No secret-like values found in added lines."
}

# Approvals of guarded changes. A person approves a change to a guarded file
# (a hook, a lint or CI config, a check script); then an approval file in
# .agents/approvals/ says who approved it ("Approved by:"), quotes them
# ("Owner's words:"), and names the file and the git hash of its approved
# content:
#   - .github/workflows/ci.yml 3b18e512dba79e4c8300dd08aeb37f8e728b8dad
#   - old/script.sh deleted
# Any later edit changes the hash, so it needs a new approval. Make the lines
# with .agents/shared/approve.sh. See "Approving guarded changes" in
# .agents/setup/lint.md.
APPROVALS_DIR=".agents/approvals"

# Prints the approval file that approves the current content of file $1, or
# nothing. A deleted file needs a "deleted" line.
approval_for() {
  local want
  [ -d "$APPROVALS_DIR" ] || return 0
  if [ -e "$1" ]; then
    want="$(git hash-object -- "$1" 2>/dev/null)" || return 0
  else
    want="deleted"
  fi
  # Only a file that says who approved it, and quotes their words, counts.
  grep -lxF -- "- $1 $want" "$APPROVALS_DIR"/*.md 2>/dev/null |
    while IFS= read -r a; do
      grep -q '^Approved by: ..*' "$a" && grep -q "^Owner's words: ..*" "$a" && echo "$a"
    done | head -n 1
}

# Fails when the report file $1 lacks any of the remaining arguments.
check_headings() {
  local report="$1" h
  shift
  echo "== Report headings"
  if [ ! -f "$report" ]; then
    say_fail "report file $report not found"
    return
  fi
  for h in "$@"; do
    grep -qF "$h" "$report" || say_fail "report is missing the heading \"$h\""
  done
}

# Prints the final result and exits. $1 is the role name.
finish() {
  echo
  if [ "$fail" -ne 0 ]; then
    echo "$1 checks: FAILED"
    exit 1
  fi
  echo "$1 checks: passed"
  exit 0
}
