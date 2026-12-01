#!/usr/bin/env bash
# Run at the start of every session, in every clone: a fresh clone (a cloud
# session, a CI runner, a new worktree) starts with git hooks off and may
# have no gitleaks. This turns the hooks on, installs a pinned gitleaks when
# it's missing, and then checks both.
#
# Usage, from anywhere in the project: .agents/shared/session-start.sh
# Claude Code runs it by itself through the SessionStart hook in
# .claude/settings.json. Hermes and people run it by hand.
#
# Exit code 0 means hooks are on and gitleaks is installed. Otherwise it
# prints FAIL and exits 1.
# Set GITLEAKS_INSTALL=0 to skip the install step.
# It changes only this clone's git config and the gitleaks install folder.

set -uo pipefail

GITLEAKS_VERSION="8.30.1"

root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "FAIL: this folder is not a git repository."; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"
cd "$root"

# A session start in the event log (.runs/events.jsonl), so a retro can tell
# a restarted session from idle time. Written only once a ticket has run here.
if [ -f "$here/events.sh" ]; then . "$here/events.sh"; event session_start; fi

if [ -f .githooks/pre-commit ]; then
  git config core.hooksPath .githooks
  echo "Turned on git hooks: core.hooksPath is .githooks."
fi

# Prints the sha256 of the release file for this machine, or nothing.
gitleaks_sum() {
  case "$1" in
    linux_x64) echo 551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb ;;
    linux_arm64) echo e4a487ee7ccd7d3a7f7ec08657610aa3606637dab924210b3aee62570fb4b080 ;;
    darwin_x64) echo dfe101a4db2255fc85120ac7f3d25e4342c3c20cf749f2c20a18081af1952709 ;;
    darwin_arm64) echo b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5 ;;
  esac
}

install_gitleaks() {
  local os arch platform sum file dir tmp got
  case "$(uname -s)" in Linux) os=linux ;; Darwin) os=darwin ;; *) os="" ;; esac
  case "$(uname -m)" in x86_64|amd64) arch=x64 ;; arm64|aarch64) arch=arm64 ;; *) arch="" ;; esac
  platform="${os}_${arch}"
  sum="$(gitleaks_sum "$platform")"
  if [ -z "$sum" ]; then
    echo "Can't install gitleaks on this machine ($(uname -s) $(uname -m)). Install it by hand: see .agents/setup/security.md"
    return 1
  fi
  if [ -w /usr/local/bin ]; then dir=/usr/local/bin; else dir="$HOME/.local/bin"; fi
  mkdir -p "$dir"
  file="gitleaks_${GITLEAKS_VERSION}_${platform}.tar.gz"
  tmp="$(mktemp -d)"
  if ! curl -sSfL -o "$tmp/$file" "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/$file"; then
    echo "Couldn't download gitleaks. If the network blocks github.com, allow it, or install gitleaks by hand."
    rm -rf "$tmp"
    return 1
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    got="$(sha256sum "$tmp/$file" | cut -d' ' -f1)"
  else
    got="$(shasum -a 256 "$tmp/$file" | cut -d' ' -f1)"
  fi
  if [ "$got" != "$sum" ]; then
    echo "The gitleaks download doesn't match its checksum, so it was not installed."
    rm -rf "$tmp"
    return 1
  fi
  tar -xzf "$tmp/$file" -C "$tmp" gitleaks && mv "$tmp/gitleaks" "$dir/gitleaks" && chmod +x "$dir/gitleaks"
  rm -rf "$tmp"
  echo "Installed gitleaks $GITLEAKS_VERSION in $dir."
  case ":$PATH:" in
    *":$dir:"*) ;;
    *)
      export PATH="$dir:$PATH"
      # Claude Code keeps lines written here for the rest of the session.
      if [ -n "${CLAUDE_ENV_FILE:-}" ]; then
        echo "export PATH=\"$dir:\$PATH\"" >> "$CLAUDE_ENV_FILE"
      else
        echo "Add $dir to your PATH so git hooks find gitleaks."
      fi ;;
  esac
}

if ! command -v gitleaks >/dev/null 2>&1; then
  if [ "${GITLEAKS_INSTALL:-1}" = "0" ]; then
    echo "gitleaks is missing, and GITLEAKS_INSTALL=0 skips the install."
  else
    install_gitleaks
  fi
fi

"$here/hooks-check.sh" || exit 1
command -v gitleaks >/dev/null 2>&1 || { echo "FAIL: gitleaks is not installed. The secret scan needs it."; exit 1; }
echo "Session ready."
