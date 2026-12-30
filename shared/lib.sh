#!/usr/bin/env bash
# Shared helpers for the check scripts. Source it; don't run it.
#   . "$(dirname "$0")/../../shared/lib.sh"   (from an agent folder)
#
# Every check reads uncommitted changes against HEAD. Secret values are never
# printed: only file names.

fail=0

# The event log (shared/events.sh). An agent's check script writes
# check_run_start now and check_run_end when it exits, with who called it
# (AGENTS_CALLER, which ticket.sh sets; "agent" otherwise), its mode (full or
# static), and its result. A start with no end means the run was cut off.
# Check scripts must not set their own EXIT trap.
_lib_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -f "$_lib_here/events.sh" ]; then
  . "$_lib_here/events.sh"
else
  event() { return 0; }
fi
case "$0" in
  */check.sh)
    _check_agent="$(basename "$(cd "$(dirname "$0")" && pwd)")"
    _check_mode=full
    case " $* " in *" --static "*) _check_mode=static ;; esac
    _check_t0="$(date +%s)"
    event check_run_start agent="$_check_agent" caller="${AGENTS_CALLER:-agent}" mode="$_check_mode"
    _check_end() {
      local code=$? verdict=error
      case "$code" in 0) verdict=passed ;; 1) verdict=failed ;; esac
      event check_run_end agent="$_check_agent" caller="${AGENTS_CALLER:-agent}" mode="$_check_mode" \
        exit="$code" seconds="$(( $(date +%s) - _check_t0 ))" verdict="$verdict"
    }
    trap _check_end EXIT ;;
esac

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
# key prefix. Names made of short words joined by _, - or / don't count (up to
# 12 letters and digits each, or 20 when all lowercase letters),
# including paths that start or end with a slash, like /api/v1/operator/imports,
# nor do Django migration names made of a number and lowercase words.
secret_like() {
  grep -Eq -- '(-----BEGIN [A-Z ]*PRIVATE KEY|AKIA[0-9A-Z]{16}|gh[pousr]_[A-Za-z0-9]{30,}|sk-[A-Za-z0-9]{20,}|xox[abpr]-)' <<< "$1" \
    || [ -n "$(grep -Eo '[A-Za-z0-9_+/=-]{24,}' <<< "$1" | grep -v '^-*$' \
         | grep -Ev '^/?(([A-Za-z0-9]{1,12}|[a-z]{1,20})[_/-])+([A-Za-z0-9]{1,12}|[a-z]{1,20})/?$' \
         | grep -Ev '^[0-9]{4}(_[a-z]+)+$' | grep -E '[0-9]')" ]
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

# Stored test results. A check that runs the suites saves the result lines
# under the tree hash of the code they ran on, so a later check that needs the
# result for the same code (the Implementer check's run on HEAD) reads it
# instead of running every test again. The store is in the git folder, so it
# never shows up as a change. See "Stored results" in .agents/flow/pipeline.md.

# The tree hash of what "git add -A" would commit now: the tree HEAD gets
# when ticket.sh commits this change. The report file is never part of it.
worktree_tree() {
  local idx
  idx="$(mktemp)"
  cp "$(git rev-parse --git-path index)" "$idx" 2>/dev/null || rm -f "$idx"
  # Add all, then put the report back to HEAD's. Naming it in "git add", even
  # to exclude it, makes git exit 1 when it's ignored, as ticket.sh sets it.
  if GIT_INDEX_FILE="$idx" git add -A >/dev/null 2>&1 &&
    GIT_INDEX_FILE="$idx" git reset -q -- agent-report.md >/dev/null 2>&1; then
    GIT_INDEX_FILE="$idx" git write-tree 2>/dev/null
  fi
  rm -f "$idx"
}

# A hash of the settings that decide which tests run and how their output
# is read: ACCEPT_CMD, UNIT_CMD, RAN_PATTERN, FAIL_PATTERN, UNIT_FAIL_PATTERN,
# in that order. A result is reused only when the same settings made it.
results_selection() {
  printf '%s\n' "$@" | git hash-object --stdin
}

results_dir() { git rev-parse --git-path agents-results; }

# Saves result lines ($3: ACCEPT_RESULT, UNIT_SUMMARY, UNIT_FAIL, RUN_DONE)
# for tree $1 and settings hash $2. $4 names the check that ran them.
results_save() {
  local d
  [ -n "$1" ] && [ -n "$2" ] || return 0
  echo "$3" | tail -1 | grep -q '^RUN_DONE$' || return 0
  d="$(results_dir)"
  mkdir -p "$d" || return 0
  find "$d" -name '*.txt' -mtime +14 -exec rm -f {} + 2>/dev/null
  {
    echo "SAVED_BY $4 $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
    echo "$3" | grep -E '^(ACCEPT_RESULT|UNIT_SUMMARY|UNIT_FAIL|RUN_DONE)'
  } > "$d/$1-$2.txt"
}

# Prints the saved result lines for tree $1 and settings hash $2, or nothing.
results_load() {
  local f
  f="$(results_dir)/$1-$2.txt"
  [ -f "$f" ] && tail -1 "$f" | grep -q '^RUN_DONE$' && cat "$f"
}

# The lines of a result that two runs must agree on, sorted.
results_core() { echo "$1" | grep -E '^(ACCEPT_RESULT|UNIT_FAIL) ' | sort; }
