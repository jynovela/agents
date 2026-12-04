#!/usr/bin/env bash
# Checks the agents installed in this project. Run it from anywhere:
#   .agents/shared/doctor.sh            list what is installed and what each one still needs
#   .agents/shared/doctor.sh --strict   also exit 1 when any agent is not ready
#   .agents/shared/doctor.sh --fresh    also run the AGENTS.md commands in a
#                                       fresh clone of HEAD, as CI does
#
# FAIL means the install itself is broken: run install.sh again.
# NOT READY means an agent needs a line in AGENTS.md or a tool on this
# machine before it can do its job. The other agents still work.
#
# It reads AGENTS.md and each .agents/skills/<name>/agent.yaml. It changes nothing.

set -uo pipefail

strict=0
fresh=0
for arg in "$@"; do
  case "$arg" in
    --strict) strict=1 ;;
    --fresh) fresh=1 ;;
  esac
done

# <!-- TAILOR: the AGENTS.md lines --fresh runs, in order, separated by "|".
# The first one installs what the others need, as CI does. -->
FRESH_LABELS='Install dependencies|Lint code|Lint docs|Lint agent files|Lint API spec|Build|Unit tests'

root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"

# Project settings. A value set in .agents/local/doctor.sh replaces the one
# in this script. install.sh never changes that file.
if [ -f .agents/local/doctor.sh ]; then . .agents/local/doctor.sh; fi

fail=0
not_ready=0
say_fail() { echo "FAIL: $*"; fail=1; }

field() {
  sed -n "s/^$2: *//p" "$1" | sed 's/^"\(.*\)"$/\1/' | head -n 1
}

# Prints the value AGENTS.md gives a label, like "Lint docs". A label matches
# a line that starts with it, with or without "- " in front, up to the colon.
# Text in brackets before the colon is allowed.
value_of() {
  grep -E "^(- )?$1( \([^)]*\))?:" AGENTS.md | head -n 1 | sed 's/^[^:]*: *//'
}

if [ ! -f AGENTS.md ]; then
  say_fail "AGENTS.md is missing from $root."
else
  grep -q '^## Shared guardrails' AGENTS.md || say_fail "AGENTS.md has no \"Shared guardrails\" section. Every agent reads it."
fi
[ -f .agents/shared/lib.sh ] || say_fail ".agents/shared/lib.sh is missing."
command -v git >/dev/null 2>&1 || say_fail "git is not installed. Every check script uses it."

# A fresh clone has git hooks off, so the guardrails in them don't run.
if [ -x .agents/shared/hooks-check.sh ]; then
  hooks="$(.agents/shared/hooks-check.sh 2>&1)" || { echo "$hooks" | grep '^FAIL'; fail=1; }
fi
if [ -d .claude ] && ! grep -qs 'session-start\.sh' .claude/settings.json; then
  echo "WARN: .claude/settings.json has no SessionStart hook for .agents/shared/session-start.sh, so Claude Code sessions start with git hooks off. See \"Session start\" in .agents/setup/lint.md."
fi

if [ -f .agents/VERSION ]; then
  echo "Agents library: $(sed -n 's/^Agents library commit: //p' .agents/VERSION | cut -c1-12) ($(sed -n 's/^Commit date: //p' .agents/VERSION)). Compare it with the agents repo's main to see how far behind it is."
else
  echo "WARN: .agents/VERSION is missing, so nobody can tell which agents library commit this project runs. Run install.sh again."
fi

for settings in .agents/local/*.sh; do
  [ -f "$settings" ] || continue
  if bash -n "$settings" 2>/dev/null; then
    echo "Project settings: $settings"
  else
    say_fail "$settings has a syntax error, so the scripts that read it will stop."
  fi
done

found=0
for manifest in .agents/skills/*/agent.yaml; do
  [ -f "$manifest" ] || continue
  found=1
  dir="$(dirname "$manifest")"
  name="$(basename "$dir")"
  kind="$(field "$manifest" kind)"
  title="$(field "$manifest" title)"
  problems=""

  [ -f "$dir/SKILL.md" ] || say_fail "$name: $dir/SKILL.md is missing."
  for script in "$dir/check.sh" "$dir"/tools/*.sh; do
    [ -f "$script" ] || continue
    [ -x "$script" ] || say_fail "$name: $script can't be run (chmod +x)."
    bash -n "$script" 2>/dev/null || say_fail "$name: $script has a syntax error."
  done
  if [ "$kind" = "agent" ]; then
    [ -f ".claude/agents/$name.md" ] || say_fail "$name: .claude/agents/$name.md is missing, so Claude Code can't start it."
  else
    [ -f ".claude/skills/$name/SKILL.md" ] || say_fail "$name: the link .claude/skills/$name is missing or broken, so Claude Code can't find it."
  fi
  if [ -f AGENTS.md ] && ! grep -qF "\`.agents/skills/$name/SKILL.md\`" AGENTS.md; then
    say_fail "$name: AGENTS.md doesn't list it. Run install.sh again."
  fi

  old_ifs="$IFS"
  IFS=','
  for label in $(field "$manifest" needs_commands); do
    label="$(echo "$label" | sed 's/^ *//; s/ *$//')"
    [ -n "$label" ] || continue
    value=""
    [ -f AGENTS.md ] && value="$(value_of "$label")"
    case "$value" in
      ""|None|None.) problems="$problems
  - AGENTS.md: set \"$label\"" ;;
    esac
  done
  for tool in $(field "$manifest" needs_tools); do
    tool="$(echo "$tool" | sed 's/^ *//; s/ *$//')"
    [ -n "$tool" ] || continue
    command -v "$tool" >/dev/null 2>&1 || problems="$problems
  - install $tool on this machine"
  done
  IFS="$old_ifs"

  if [ -z "$problems" ]; then
    echo "READY: $title"
  else
    not_ready=1
    echo "NOT READY: $title$problems"
    guide="$(field "$manifest" setup)"
    [ -n "$guide" ] && echo "  See $guide."
  fi
done

[ "$found" -eq 1 ] || say_fail "Nothing is installed in .agents/skills/. Run install.sh."

# A command that works only in a warm checkout (with built or generated
# files, or installed packages, left over) fails in CI on the first push.
# Run each command in a fresh clone of the last commit to catch that.
if [ "$fresh" -eq 1 ] && [ -f AGENTS.md ]; then
  echo "== Fresh clone of HEAD"
  clone="$(mktemp -d)/fresh"
  if git clone -q "$root" "$clone" 2>/dev/null; then
    while IFS= read -r label; do
      [ -n "$label" ] || continue
      command="$(value_of "$label" | sed 's/^`\(.*\)`$/\1/')"
      case "$command" in ""|None|None.) continue ;; esac
      if (cd "$clone" && bash -c "$command") > "$clone.out" 2>&1 < /dev/null; then
        echo "Fresh clone: $label works."
      else
        say_fail "\"$label\" fails in a fresh clone of HEAD, so CI will fail too. It may need a generated file or a package that only this checkout has. Command: $command. Last lines:"
        tail -n 5 "$clone.out" | sed 's/^/  /'
      fi
    done <<EOF_LABELS
$(echo "$FRESH_LABELS" | tr '|' '\n')
EOF_LABELS
  else
    say_fail "couldn't clone $root into a temporary folder."
  fi
  rm -rf "$(dirname "$clone")"
fi

# The optional retro capture (.agents/setup/retro.md): when it's turned on,
# check now what it needs, not at the first DONE.
retro_cmd="$( (RETRO_CAPTURE_CMD=""; [ -f .agents/local/ticket.sh ] && . .agents/local/ticket.sh >/dev/null 2>&1; printf '%s' "$RETRO_CAPTURE_CMD") )"
if [ -n "$retro_cmd" ]; then
  echo "== Retro capture"
  case "$retro_cmd" in
    .agents/shared/retro-capture.sh*)
      if retro_out="$(bash -c "$retro_cmd --check" 2>&1 < /dev/null)"; then
        echo "$retro_out" | grep '^CAPTURE READY'
      else
        say_fail "RETRO_CAPTURE_CMD is set, but the capture can't run: $(echo "$retro_out" | sed -n 's/^CAPTURE FAILED: //p' | head -n 1). See .agents/setup/retro.md."
      fi ;;
    *) echo "WARN: RETRO_CAPTURE_CMD runs a command other than .agents/shared/retro-capture.sh, so doctor can't check it: $retro_cmd" ;;
  esac
fi

# The optional tracker sync (.agents/setup/tracker.md): when it's turned on,
# check the settings, the land script and the API key now, not at the first land.
tracker_on="$( (TRACKER=""; [ -f .agents/local/tracker.sh ] && . .agents/local/tracker.sh >/dev/null 2>&1; printf '%s' "$TRACKER") )"
if [ -n "$tracker_on" ] && [ -x .agents/flow/tracker.sh ]; then
  echo "== Tracker sync"
  if [ -z "${LINEAR_API_KEY:-}" ]; then
    land_script="$( (TRACKER_LAND_SCRIPT=""; . .agents/local/tracker.sh >/dev/null 2>&1; printf '%s' "$TRACKER_LAND_SCRIPT") )"
    if [ -n "$land_script" ] && ! grep -qsF '.agents/flow/tracker.sh landed' "$land_script"; then
      say_fail "$land_script doesn't call .agents/flow/tracker.sh landed, so landing won't close tickets. See .agents/setup/tracker.md."
    fi
    echo "WARN: TRACKER is on, but LINEAR_API_KEY isn't set here, so doctor can't check the API. The machine that lands, and the nightly reconcile, need it."
  elif tracker_out="$(.agents/flow/tracker.sh check 2>&1 < /dev/null)"; then
    echo "$tracker_out" | grep '^TRACKER READY'
  else
    echo "$tracker_out" | grep '^TRACKER FAILED' | sed 's/^TRACKER FAILED: /FAIL: tracker: /'
    fail=1
  fi
fi

if [ "$fail" -ne 0 ]; then
  echo "RESULT: FAIL"
  exit 1
fi
if [ "$not_ready" -ne 0 ]; then
  echo "RESULT: OK, but some agents are not ready. Fix the lines above, then run this again."
  [ "$strict" -eq 1 ] && exit 1
  exit 0
fi
echo "RESULT: OK"
