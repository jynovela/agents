#!/usr/bin/env bash
# Runs a command while holding a lock, so commands that share one service,
# like a test database, run one at a time across worktrees.
#
# Usage: .agents/shared/serial.sh <lockdir> -- <command> [args...]
#   lockdir: an absolute path that every worktree uses, such as
#   /tmp/myapp-db.lock. The lock is that folder: mkdir makes it or fails.
#
# Set SERIAL_CMD to '.agents/shared/serial.sh /tmp/<name>.lock --' in
# .agents/local/implementer-agent.sh and .agents/local/test-agent.sh.
#
# The lock is released when the command exits, even if the command started
# a server in the background. It is a folder, not an open file, so nothing
# the command starts can keep it. (A plain `flock` lock is an open file: a
# dev server the command starts inherits it and holds it until it stops.)
# A lock left by a process that no longer runs is removed. A command that
# runs inside a held lock, like a reset inside the tests, doesn't wait for
# it again.
#
# SERIAL_WAIT: seconds to wait for the lock before giving up (default 1800).
# Exit code: the command's, or 75 when the lock never came free.
# Written for bash 3.2 (macOS) as well as newer bash. Needs no flock.

set -u

lock="${1:-}"
if [ -z "$lock" ] || [ "${2:-}" != "--" ] || [ $# -lt 3 ]; then
  echo "Usage: .agents/shared/serial.sh <lockdir> -- <command> [args...]" >&2
  exit 2
fi
shift 2

# Already inside this lock: run the command as it is.
case ":${SERIAL_LOCKS_HELD:-}:" in
  *":$lock:"*) exec "$@" ;;
esac

wait_max="${SERIAL_WAIT:-1800}"
start="$(date +%s)"
said=0
empty=0
while ! mkdir "$lock" 2>/dev/null; do
  holder="$(cat "$lock/pid" 2>/dev/null || true)"
  if [ -n "$holder" ]; then
    empty=0
    if ! kill -0 "$holder" 2>/dev/null; then
      # The holder is gone. Rename the folder first, so only one waiter
      # removes it, then retry at once.
      if mv "$lock" "$lock.stale.$$" 2>/dev/null; then
        rm -rf "$lock.stale.$$"
        echo "serial.sh: removed a stale lock $lock from process $holder" >&2
      fi
      continue
    fi
  else
    # A folder with no pid file: its holder is between mkdir and writing
    # the pid, or died there. Treat it as stale after about 10 seconds.
    empty=$((empty + 1))
    if [ "$empty" -gt 50 ] && mv "$lock" "$lock.stale.$$" 2>/dev/null; then
      rm -rf "$lock.stale.$$"
      empty=0
      continue
    fi
  fi
  if [ "$said" -eq 0 ]; then
    echo "serial.sh: waiting for $lock (held by process ${holder:-unknown})" >&2
    said=1
  fi
  if [ $(( $(date +%s) - start )) -ge "$wait_max" ]; then
    echo "serial.sh: gave up after ${wait_max}s waiting for $lock" >&2
    exit 75
  fi
  sleep 0.2
done

echo "$$" > "$lock/pid"
release() { rm -rf "$lock"; }
trap release EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

SERIAL_LOCKS_HELD="${SERIAL_LOCKS_HELD:+$SERIAL_LOCKS_HELD:}$lock"
export SERIAL_LOCKS_HELD
"$@"
