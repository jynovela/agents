#!/usr/bin/env bash
# Lints the files that instruct agents: every AGENTS.md, CLAUDE.md, role files,
# agent and skill folders, and Claude Code wrappers. Agents treat these files as true, so a dead file
# reference or a leftover TODO turns into wrong behavior.
#
# Usage: .agents/shared/context-lint.sh
#
# Exit code 0 means all checks passed. Any failure prints FAIL and exits 1.

set -uo pipefail
. "$(dirname "$0")/lib.sh"

# <!-- TAILOR: line limits. Long files get skimmed, and small models drop rules. -->
MAX_AGENTS=250
MAX_ROLE=400

# <!-- TAILOR: folders whose file references must exist. A reference is a path
# in backticks, like `.agents/skills/docs-agent/SKILL.md`. Paths elsewhere are often
# examples, so they aren't checked. A bare folder like `docs/` isn't checked
# either. Add your source folders, like src/. -->
REF_DIRS='^(\.agents|\.claude|docs|setup)/'

# Project settings. A value set in .agents/local/context-lint.sh replaces the one
# in this script. install.sh never changes that file.
if [ -f .agents/local/context-lint.sh ]; then . .agents/local/context-lint.sh; fi

# Tracked files and new ones git doesn't track yet, so a fresh install is checked too.
files="$( { git ls-files --cached --others --exclude-standard 'AGENTS.md' '*/AGENTS.md' 'CLAUDE.md' '*/CLAUDE.md' \
            '.claude/agents/*.md' '.agents/skills/*/SKILL.md' \
            'agents/*/SKILL.md' 'agents/*/claude.md' 'skills/*/SKILL.md'; } | sort -u )"

echo "== Files checked"
if [ -z "$files" ]; then
  say_fail "no AGENTS.md, role, or wrapper files found. Run this from the repo root."
  finish context-lint
fi
echo "$files"

echo "== Length"
hits=0
for f in $files; do
  n="$(wc -l < "$f" | tr -d ' ')"
  case "$f" in
    AGENTS.md|*/AGENTS.md) max="$MAX_AGENTS" ;;
    *) max="$MAX_ROLE" ;;
  esac
  if [ "$n" -gt "$max" ]; then
    say_fail "$f has $n lines, over the limit of $max. Move detail to a role file or docs/."
    hits=$((hits + 1))
  fi
done
[ "$hits" -eq 0 ] && echo "All within limits."

echo "== File references"
hits=0
for f in $files; do
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    num="${line%%:*}"
    for ref in $(echo "${line#*:}" | grep -oE '`[^` ]+`' | tr -d '`'); do
      grep -Eq "$REF_DIRS" <<< "$ref" || continue
      case "$ref" in *'<'*|*'*'*|*'$'*|*'{'*|*/) continue ;; esac
      if [ ! -e "$ref" ]; then
        say_fail "$f:$num refers to $ref, which doesn't exist."
        hits=$((hits + 1))
      fi
    done
  done <<< "$(grep -nE '`[^` ]+`' "$f" || true)"
done
[ "$hits" -eq 0 ] && echo "All references exist."

echo "== Leftover markers"
hits=0
for f in $files; do
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    say_fail "$f:${line%%:*} has a leftover marker: finish or delete it."
    hits=$((hits + 1))
  done <<< "$(grep -nwE 'TODO|FIXME|TBD|XXX' "$f" || true)"
done
[ "$hits" -eq 0 ] && echo "None found."

echo "== Frontmatter"
hits=0
for f in $files; do
  case "$f" in .claude/agents/*|.agents/skills/*|agents/*|skills/*) ;; *) continue ;; esac
  head -1 "$f" | grep -qx -- '---' || { say_fail "$f has no frontmatter."; hits=$((hits + 1)); continue; }
  for key in name description; do
    if ! grep -Eq "^$(rx_escape "$key"): ." <<< "$(sed -n '2,/^---$/p' "$f")"; then
      say_fail "$f frontmatter has no \"$key:\"."
      hits=$((hits + 1))
    fi
  done
done
[ "$hits" -eq 0 ] && echo "All role and wrapper files have name and description."

finish context-lint
