#!/usr/bin/env bash
# Copies agents and skills from this repo into a project.
#
# Usage: ./install.sh <project-dir> <name> [<name>...]
#        ./install.sh <project-dir> all
#   project-dir: the root of the project to install into. It must exist.
#   name:        a folder under agents/ or skills/, like docs-agent or user-flows.
#
# It writes, inside the project:
#   .agents/skills/<name>/      SKILL.md, agent.yaml, check.sh, and tools/ and ref/ when there are any
#   .agents/shared/             lib.sh, doctor.sh, and the checks every agent shares
#   .agents/setup/              the setup guides and the files they tell you to copy
#   .agents/flow/               ticket.sh, which runs one ticket through the agents in order,
#                               wave-check.sh, which lists open questions before tickets start together,
#                               and tracker.sh, which closes Linear tickets when they land
#   .claude/skills/run-ticket   a link to the skill that lets Claude Code drive ticket.sh
#   .claude/agents/<name>.md    the Claude Code wrapper, for an agent
#   .claude/skills/<name>       a link to .agents/skills/<name>, for a skill
#   AGENTS.md                   created from this repo's AGENTS.md when the project has
#                               none. In an existing one, only the part between the
#                               agents:start and agents:end comments is rewritten: the
#                               tables of what is installed.
#   CLAUDE.md, .markdownlint-cli2.yaml   created only when the project has none
#   .claude/settings.json       created only when the project has none, with a
#                               SessionStart hook that runs .agents/shared/session-start.sh
#   .github/dependabot.yml and .github/workflows/dependabot-automerge.yml
#                               written by .agents/setup/dependabot.sh: created when
#                               the project has none, never overwritten
# Running it again replaces the files under .agents/ and .claude/ with this
# repo's version. It never commits. When it finishes it runs
# .agents/shared/doctor.sh, which lists what each agent still needs.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

list_names() {
  local d
  for d in "$here"/agents/*/ "$here"/skills/*/; do
    [ -f "$d/SKILL.md" ] && basename "$d"
  done
}

if [ "$#" -lt 2 ]; then
  echo "Usage: ./install.sh <project-dir> <name> [<name>...]   or   ./install.sh <project-dir> all" >&2
  echo "Names you can install:" >&2
  list_names | sed 's/^/  /' >&2
  exit 2
fi

target="$1"
shift

if [ ! -d "$target" ]; then
  echo "Project folder $target doesn't exist." >&2
  exit 2
fi
target="$(cd "$target" && pwd)"
if [ "$target" = "$here" ]; then
  echo "Can't install into the agents repo itself. Give the folder of the project that will use the agents." >&2
  exit 2
fi

if [ "$1" = "all" ]; then
  set -- $(list_names)
fi

# Prints the source folder of one name, or nothing when there is none.
source_of() {
  if [ -f "$here/agents/$1/SKILL.md" ]; then
    echo "$here/agents/$1"
  elif [ -f "$here/skills/$1/SKILL.md" ]; then
    echo "$here/skills/$1"
  fi
}

for name in "$@"; do
  if [ -z "$(source_of "$name")" ]; then
    echo "Nothing named \"$name\" in $here/agents or $here/skills. Nothing was installed." >&2
    exit 2
  fi
done

# An update when agents were installed here before.
update=0
[ -d "$target/.agents/skills" ] && update=1
# The date of the library commit installed before, for the adopt list.
prev_date="$(sed -n 's/^Commit date: \([0-9-]\{10\}\)$/\1/p' "$target/.agents/VERSION" 2>/dev/null | head -n 1 || true)"

# A block of commands the project changed under a TAILOR comment in an
# installed SKILL.md is carried into the new SKILL.md. When the new version no
# longer has that comment, nothing is installed, so no change is lost
# silently. KEEP_TAILORED=0 replaces every block with the library's.
kept_dir="$(mktemp -d)"
trap 'rm -rf "$kept_dir"' EXIT
if [ "$update" -eq 1 ] && [ "${KEEP_TAILORED:-1}" != 0 ]; then
  base_commit="$(sed -n 's/^Agents library commit: \([0-9a-f]\{40\}\).*/\1/p' "$target/.agents/VERSION" 2>/dev/null | head -n 1 || true)"
  lost=0
  for name in "$@"; do
    old="$target/.agents/skills/$name/SKILL.md"
    [ -f "$old" ] || continue
    src="$(source_of "$name")"
    : > "$kept_dir/$name.base"
    if [ -n "$base_commit" ]; then
      git -C "$here" show "$base_commit:${src#"$here"/}/SKILL.md" > "$kept_dir/$name.base" 2>/dev/null || : > "$kept_dir/$name.base"
    fi
    if awk -f "$here/setup/keep-tailored.awk" "$old" "$kept_dir/$name.base" "$src/SKILL.md" \
         > "$kept_dir/$name.md" 2> "$kept_dir/$name.log"; then
      sed "s/^KEPT: /Kept your block in .agents\/skills\/$name\/SKILL.md: /" "$kept_dir/$name.log"
    else
      lost=1
      echo "STOP: .agents/skills/$name/SKILL.md has a block you changed under a TAILOR comment that the new version no longer has:" >&2
      sed -n 's/^LOST: /  /p' "$kept_dir/$name.log" >&2
    fi
  done
  if [ "$lost" -eq 1 ]; then
    echo "Nothing was installed. Copy those blocks somewhere safe, then run again with KEEP_TAILORED=0 and put your commands into the new version by hand." >&2
    exit 1
  fi
fi

# .agents/local/ holds the project's own settings. It is created once and
# never changed here, so an update keeps them.
mkdir -p "$target/.agents/local"
mkdir -p "$target/.agents/skills" "$target/.claude/agents" "$target/.claude/skills"
rm -rf "$target/.agents/shared"
mkdir -p "$target/.agents/shared"
cp "$here"/shared/*.sh "$target/.agents/shared/"
chmod +x "$target"/.agents/shared/*.sh

rm -rf "$target/.agents/setup"
cp -R "$here/setup" "$target/.agents/setup"
rm -rf "$target/.agents/flow" "$target/.claude/skills/run-ticket"
cp -R "$here/flow" "$target/.agents/flow"
chmod +x "$target/.agents/flow/ticket.sh" "$target/.agents/flow/tracker.sh" "$target/.agents/flow/wave-check.sh"
ln -s "../../.agents/flow/run-ticket" "$target/.claude/skills/run-ticket"

for name in "$@"; do
  src="$(source_of "$name")"
  dest="$target/.agents/skills/$name"
  rm -rf "$dest"
  mkdir -p "$dest"
  if [ -s "$kept_dir/$name.md" ]; then
    cp "$kept_dir/$name.md" "$dest/SKILL.md"
  else
    cp "$src/SKILL.md" "$dest/SKILL.md"
  fi
  cp "$src/agent.yaml" "$dest/agent.yaml"
  if [ -f "$src/check.sh" ]; then
    cp "$src/check.sh" "$dest/check.sh"
    chmod +x "$dest/check.sh"
  fi
  if [ -d "$src/tools" ]; then
    cp -R "$src/tools" "$dest/tools"
  fi
  if [ -d "$src/ref" ]; then
    cp -R "$src/ref" "$dest/ref"
  fi
  if [ -f "$src/claude.md" ]; then
    rm -f "$target/.claude/agents/$name.md"
    cp "$src/claude.md" "$target/.claude/agents/$name.md"
  else
    rm -rf "$target/.claude/skills/$name"
    ln -s "../../.agents/skills/$name" "$target/.claude/skills/$name"
  fi
  echo "Installed $name into $dest"
done

# One field of an installed manifest, without the quotes around it.
field() {
  sed -n "s/^$2: *//p" "$1" | sed 's/^"\(.*\)"$/\1/' | head -n 1
}

# The table rows for every installed manifest of one kind (agent or skill).
rows() {
  local f name
  for f in "$target"/.agents/skills/*/agent.yaml; do
    [ -f "$f" ] || continue
    [ "$(field "$f" kind)" = "$1" ] || continue
    name="$(basename "$(dirname "$f")")"
    echo "| $(field "$f" title) | \`.agents/skills/$name/SKILL.md\` | $(field "$f" purpose) |"
  done
}

# The part of AGENTS.md this script owns: the tables of what is installed.
block() {
  local agent_rows skill_rows
  agent_rows="$(rows agent)"
  skill_rows="$(rows skill)"
  echo "<!-- agents:start -->"
  echo "<!-- install.sh writes everything from here to agents:end. Don't edit it by hand. -->"
  if [ -n "$agent_rows" ]; then
    echo
    echo "## Agent roles"
    echo
    echo "When asked to act as one of these agents, read its role file first and follow it."
    echo
    echo "| Agent | Role file | Purpose |"
    echo "| ----- | --------- | ------- |"
    echo "$agent_rows"
  fi
  if [ -n "$skill_rows" ]; then
    echo
    echo "## Skills"
    echo
    echo "Skills are procedures any agent, or you, can run. When asked to use one,"
    echo "read its file first and follow it."
    echo
    echo "| Skill | File | Purpose |"
    echo "| ----- | ---- | ------- |"
    echo "$skill_rows"
  fi
  echo
  echo "<!-- agents:end -->"
}

agents_md="$target/AGENTS.md"
if [ ! -f "$agents_md" ]; then
  sed '/^<!-- agents:start -->$/,$d' "$here/AGENTS.md" > "$agents_md"
  block >> "$agents_md"
  echo "Created AGENTS.md. Fill in every TAILOR comment in it."
elif grep -q '^<!-- agents:start -->$' "$agents_md" && grep -q '^<!-- agents:end -->$' "$agents_md"; then
  {
    sed '/^<!-- agents:start -->$/,$d' "$agents_md"
    block
    sed '1,/^<!-- agents:end -->$/d' "$agents_md"
  } > "$agents_md.new"
  mv "$agents_md.new" "$agents_md"
  echo "Updated the agent tables in AGENTS.md."
else
  [ -z "$(tail -n 1 "$agents_md")" ] || echo >> "$agents_md"
  block >> "$agents_md"
  echo "Added the agent tables to the end of AGENTS.md."
fi

if [ ! -f "$target/CLAUDE.md" ]; then
  cp "$here/CLAUDE.md" "$target/CLAUDE.md"
  echo "Created CLAUDE.md."
fi
if [ ! -f "$target/.markdownlint-cli2.yaml" ]; then
  cp "$here/.markdownlint-cli2.yaml" "$target/.markdownlint-cli2.yaml"
  echo "Created .markdownlint-cli2.yaml."
fi

# Fresh clones start with git hooks off. This hook turns them on in every
# Claude Code session. An existing settings file is never rewritten here.
if [ ! -f "$target/.claude/settings.json" ]; then
  cat > "$target/.claude/settings.json" <<'JSON'
{
  "hooks": {
    "SessionStart": [
      {
        "hooks": [
          { "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/.agents/shared/session-start.sh" }
        ]
      }
    ]
  }
}
JSON
  echo "Created .claude/settings.json with a SessionStart hook."
elif ! grep -q 'session-start\.sh' "$target/.claude/settings.json"; then
  echo "ADD BY HAND: .claude/settings.json has no SessionStart hook. Add the one in \"Session start\" in .agents/setup/lint.md."
fi

# Dependabot: weekly grouped updates for each package ecosystem the project
# uses, and a workflow that merges them when ci passes, except major updates.
# Existing files are never overwritten. Alerts and security updates are
# repository settings the person turns on: see "Dependabot" in
# .agents/setup/security.md.
"$target/.agents/setup/dependabot.sh" "$target"

# Record which library commit this is, so a project can tell how old its
# copy is, and warn when this clone is behind its origin/main.
lib_commit="unknown"
lib_date=""
if git -C "$here" rev-parse --verify -q HEAD >/dev/null 2>&1; then
  lib_commit="$(git -C "$here" rev-parse HEAD)"
  lib_date="$(git -C "$here" log -1 --format=%cs HEAD)"
  [ -z "$(git -C "$here" status --porcelain -- agents skills shared setup flow install.sh 2>/dev/null)" ] ||
    lib_commit="$lib_commit plus uncommitted changes"
fi
{
  echo "Agents library commit: $lib_commit"
  echo "Commit date: ${lib_date:-unknown}"
  echo "Installed: $(date -u '+%Y-%m-%d %H:%M UTC')"
} > "$target/.agents/VERSION"
echo
echo "Agents library: ${lib_commit%% *} (${lib_date:-unknown}), recorded in .agents/VERSION."
behind="$(git -C "$here" rev-list --count HEAD..origin/main 2>/dev/null || true)"
if [ -n "$behind" ] && [ "$behind" -gt 0 ]; then
  echo "WARNING: this agents clone is $behind commits behind origin/main, as of its last fetch. Run \"git pull\" in $here, then install again."
fi

if [ "$update" -eq 1 ]; then
  echo
  echo "This was an update. Settings in .agents/local/ were kept."
  echo "Blocks you changed under a TAILOR comment in a SKILL.md were kept (listed above)."
  echo "Any other text you changed inside .agents/skills/ or .claude/agents/ was replaced."
  echo "Run \"git diff .agents .claude\" to see it."
  echo "An update changes guarded files, so commit it with an approval file: see \"Updating the agents\" in INSTALL.md."
  # The adopt list: sections dated on or after the commit installed before,
  # or all of them when that isn't known.
  adopt="$(awk -v since="${prev_date:-0000-00-00}" '
    /^## [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/ { show = ($2 >= since) }
    /^## / && !/^## [0-9]/ { show = 0 }
    show' "$here/setup/adopt.md")"
  if [ -n "$adopt" ]; then
    echo
    echo "New since your last install, to copy into your own files (.agents/setup/adopt.md):"
    echo "$adopt"
  fi
fi

echo
"$target/.agents/shared/doctor.sh" || true
