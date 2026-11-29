#!/usr/bin/env bash
# Catches the shortcuts agents take to make lint pass, which a linter can't see:
#   1. a new suppression comment (noqa, type: ignore, gitleaks:allow, ...)
#   2. a change to a lint, spec lint, or secret scanner config file, the API
#      approvals file, or the git hooks
#   3. a new leftover file such as app_old.py, auth_v2.py, or notes.bak
#   4. "--no-verify" added to a script or doc
# Steps 1 and 4 skip the setup guides in .agents/setup/, files step 2 guards,
# and a Markdown line that only names the comment or flag in a code span, like
# a rule against it.
#
# Usage: .agents/shared/lint-guard.sh [base]
#   No argument: checks uncommitted and staged changes against HEAD. Agents
#   run it this way, and so does the pre-commit hook.
#   base: checks everything on this branch since it left base (for example
#   main), committed or not. Use it in CI or before a review.
#
# Exit code 0 means no shortcut found. Any failure prints FAIL and exits 1.
# Only a person may approve a suppression or a config change. A file whose
# current content an approval file in .agents/approvals/ names passes, with an
# APPROVED line. See "Approving guarded changes" in .agents/setup/lint.md.

set -uo pipefail
. "$(dirname "$0")/lib.sh"

# <!-- TAILOR: comments that switch a check off, as an extended regex. -->
SUPPRESS='(#[[:space:]]*noqa|#[[:space:]]*type:[[:space:]]*ignore|#[[:space:]]*nosec|#[[:space:]]*pragma:[[:space:]]*no[[:space:]]*cover|pylint:[[:space:]]*disable|#[[:space:]]*fmt:[[:space:]]*(off|skip)|#[[:space:]]*ruff:[[:space:]]*noqa|eslint-disable|@ts-ignore|@ts-expect-error|@ts-nocheck|biome-ignore|//[[:space:]]*nolint|rubocop:disable|@SuppressWarnings|markdownlint-disable|gitleaks:allow|<!--[[:space:]]*vale[[:space:]]+off)'

# <!-- TAILOR: lint config files and hooks agents must not change. -->
CONFIG='(^|/)(ruff\.toml|\.ruff\.toml|\.flake8|\.pylintrc|pylintrc|mypy\.ini|\.eslintrc(\..*)?|eslint\.config\.[a-z]+|\.prettierrc(\..*)?|biome\.jsonc?|\.markdownlint[^/]*|\.vale\.ini|\.editorconfig|\.pre-commit-config\.yaml|\.golangci\.ya?ml|\.rubocop\.yml|\.gitleaks\.toml|\.gitleaksignore|\.spectral\.ya?ml)$|^\.api/approved\.md$|^\.githooks/|^\.agents/shared/|^\.agents/local/|^\.agents/flow/|^\.agents/skills/[^/]+/check\.sh$|^\.github/workflows/'

# Project settings. A value set in .agents/local/lint-guard.sh replaces the one
# in this script. install.sh never changes that file.
if [ -f .agents/local/lint-guard.sh ]; then . .agents/local/lint-guard.sh; fi

# Files that hold lint settings among other things. Only changed lines that
# look like lint settings count.
MIXED='(^|/)(pyproject\.toml|setup\.cfg|tox\.ini|package\.json|tsconfig[^/]*\.json)$'
MIXED_LINES='ruff|flake8|pylint|mypy|eslint|prettier|lint|noqa|strict|ignore|select|exclude|per-file'

# Names agents leave behind while debugging.
RESIDUE='(_(old|new|v[0-9]+|backup|bak|copy|fixed|final|temp|tmp|wip|orig|working|simple|enhanced)\.[A-Za-z0-9]+$|\.(bak|orig|tmp|swp)$|[ _-]copy( [0-9]+)?\.[A-Za-z0-9]+$)'

base="${1:-}"
if [ -n "$base" ]; then
  if ! git rev-parse --verify -q "$base" >/dev/null; then
    echo "FAIL: base \"$base\" is not a branch or commit here."
    exit 1
  fi
  from="$(git merge-base "$base" HEAD)"
elif git rev-parse --verify -q HEAD >/dev/null; then
  from="HEAD"
else
  # No commits yet: compare with the empty tree, so every file counts as added.
  from="$(git hash-object -t tree /dev/null)"
fi

# Changed files: tracked changes since $from, plus untracked files.
guard_changed() {
  { git diff --name-only "$from"; git ls-files --others --exclude-standard; } | sort -u
}

# Added files only: new since $from, plus untracked files.
guard_added() {
  { git diff --name-only --diff-filter=A "$from"; git ls-files --others --exclude-standard; } | sort -u
}

# Added lines of one file as "<line number in the file>:<text>".
guard_added_lines() {
  if git ls-files --error-unmatch "$1" >/dev/null 2>&1 && git cat-file -e "$from:$1" 2>/dev/null; then
    git diff -U0 "$from" -- "$1" | awk '
      /^@@/ { split($3, a, ","); n = substr(a[1], 2) + 0; next }
      /^\+\+\+/ { next }
      /^\+/ { print n ":" substr($0, 2); n++ }'
  else
    grep -n '' "$1" || true
  fi
}

# Changed lines (added or removed) of one file, without their line numbers.
guard_changed_lines() {
  git diff -U0 "$from" -- "$1" | grep -E '^[+-][^+-]' || true
}

# True, with an APPROVED line, when a person approved the current content of
# file $1. Prints the line once per file.
approved_seen=" "
approved() {
  local a
  a="$(approval_for "$1")"
  [ -n "$a" ] || return 1
  case "$approved_seen" in *" $1 "*) ;; *) echo "APPROVED: $1, in $a"; approved_seen="$approved_seen$1 " ;; esac
  return 0
}

# Files steps 1 and 4 leave alone: the setup guides, which name the flags
# and comments they warn about, and the files in CONFIG, which the config
# step already fails unless a person approved them.
library_doc() {
  case "$1" in .agents/setup/*) return 0 ;; esac
  echo "$1" | grep -Eq "$CONFIG"
}

# True when a Markdown line only names the thing: every match is a code span
# that holds nothing else, like `--no-verify` or `# noqa` in a rule that
# forbids it. A command such as `git commit --no-verify` still counts.
# $1 = file, $2 = the line, $3 = the pattern (extended regex)
mention_only() {
  local rest span
  case "$1" in *.md) ;; *) return 1 ;; esac
  rest="$2"
  while IFS= read -r span; do
    [ -n "$span" ] || continue
    if printf '%s' "${span:1:${#span}-2}" | grep -Eiqx -- "$3"; then
      rest="${rest//"$span"/}"
    fi
  done <<< "$(printf '%s\n' "$2" | grep -o '`[^`]*`' || true)"
  ! printf '%s\n' "$rest" | grep -Eiq -- "$3"
}

changed="$(guard_changed)"
echo "== Changed files (since ${base:-HEAD})"
if [ -z "$changed" ]; then
  echo "No changes."
else
  echo "$changed"
fi

echo "== Suppression comments in added lines"
hits=0
for f in $changed; do
  [ -f "$f" ] || continue
  case "$f" in .agents/shared/lint-guard.sh) continue ;; esac
  library_doc "$f" && continue
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if echo "${line#*:}" | grep -Eiq "$SUPPRESS"; then
      mention_only "$f" "${line#*:}" "$SUPPRESS" && continue
      approved "$f" && continue
      say_fail "$f:${line%%:*} adds a suppression comment. Fix the code instead, or ask a human to approve it."
      hits=$((hits + 1))
    fi
  done <<< "$(guard_added_lines "$f")"
done
[ "$hits" -eq 0 ] && echo "None added."

echo "== Lint config and hook files"
hits=0
for f in $changed; do
  if echo "$f" | grep -Eq "$CONFIG"; then
    approved "$f" && continue
    say_fail "$f changed. Only a human changes lint config, API approvals, hooks, or checks."
    hits=$((hits + 1))
  elif echo "$f" | grep -Eq "$MIXED"; then
    if guard_changed_lines "$f" | grep -Eiq "$MIXED_LINES"; then
      approved "$f" && continue
      say_fail "$f has changed lines that look like lint settings. Only a human changes them."
      hits=$((hits + 1))
    fi
  fi
done
[ "$hits" -eq 0 ] && echo "None changed."

echo "== Leftover files"
hits=0
for f in $(guard_added); do
  if basename "$f" | grep -Eiq "$RESIDUE"; then
    say_fail "$f looks like a leftover copy. Delete it, or rename it to say what it holds."
    hits=$((hits + 1))
  fi
done
[ "$hits" -eq 0 ] && echo "None added."

echo "== Skipped hooks"
hits=0
for f in $changed; do
  [ -f "$f" ] || continue
  case "$f" in .agents/shared/lint-guard.sh) continue ;; esac
  library_doc "$f" && continue
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if echo "${line#*:}" | grep -q -- '--no-verify'; then
      mention_only "$f" "${line#*:}" '--no-verify' && continue
      approved "$f" && continue
      say_fail "$f:${line%%:*} adds --no-verify. Don't skip hooks."
      hits=$((hits + 1))
    fi
  done <<< "$(guard_added_lines "$f")"
done
[ "$hits" -eq 0 ] && echo "None added."

finish lint-guard
