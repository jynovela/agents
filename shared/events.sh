#!/usr/bin/env bash
# The event log: one JSON line per pipeline event in .runs/events.jsonl, so
# a script (the retro's analysis, or a person with jq) can rebuild what
# happened to each ticket, in order and with times, without reading any
# agent's transcript. Source it; don't run it.
#
# ticket.sh writes start, next, ask, resume, check_start, check_end, commit,
# fail_try, return and done. Every check script that sources shared/lib.sh
# writes check_run_start and check_run_end. The SessionStart hook writes
# session_start. See "Event log" in .agents/flow/pipeline.md for the fields.
#
# It writes only when the project root has a .runs/ folder, which
# "ticket.sh start" makes and keeps out of git. AGENTS_EVENTS=0 turns it off.
# Writing an event never fails the caller.

# Prints $1 as the inside of a JSON string: one line, quotes and backslashes
# escaped, other control characters dropped.
event_json_str() {
  printf '%s' "$1" | tr '\n\r\t' '   ' | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\000-\037'
}

# event <type> [key=value ...]
# Appends one line to .runs/events.jsonl. Whole numbers are written as JSON
# numbers, everything else as strings. The ticket is EVENT_TICKET when set,
# otherwise the one in .runs/current.
event() {
  {
    local type="$1" top log line kv k v ticket=""
    [ "${AGENTS_EVENTS:-1}" = 0 ] && return 0
    top="$(git rev-parse --show-toplevel 2>/dev/null)" || return 0
    [ -d "$top/.runs" ] || return 0
    log="$top/.runs/events.jsonl"
    if [ -n "${EVENT_TICKET:-}" ]; then
      ticket="$EVENT_TICKET"
    elif [ -f "$top/.runs/current" ]; then
      ticket="$(head -n 1 "$top/.runs/current")"
    fi
    shift
    line="{\"v\":1,\"t\":\"$(date -u '+%Y-%m-%dT%H:%M:%SZ')\""
    line="$line,\"ticket\":\"$(event_json_str "$ticket")\",\"type\":\"$(event_json_str "$type")\""
    line="$line,\"checkout\":\"$(event_json_str "$(basename "$top")")\""
    line="$line,\"head\":\"$(git rev-parse --short HEAD 2>/dev/null)\",\"pid\":$$"
    for kv in "$@"; do
      k="${kv%%=*}"
      v="${kv#*=}"
      case "$k" in ""|*[!a-z_]*) continue ;; esac
      if [[ "$v" =~ ^-?(0|[1-9][0-9]{0,15})$ ]]; then
        line="$line,\"$k\":$v"
      else
        line="$line,\"$k\":\"$(event_json_str "$v")\""
      fi
    done
    echo "$line}" >> "$log"
  } 2>/dev/null
  return 0
}
