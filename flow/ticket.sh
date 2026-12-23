#!/usr/bin/env bash
# Runs one ticket through the agents in a fixed order. It never starts an
# agent itself. It tells the coordinator (you, Claude Code, or a Hermes
# orchestrator) which agent to run next, and after each agent it runs that
# agent's check, saves the report, commits the change, and decides what
# comes next.
#
# Usage, from the project root:
#   .agents/flow/ticket.sh start <ticket-id> [--api] [--base <branch>]
#       Start a ticket on a new branch ticket/<id>. --api adds the API design
#       step, for a ticket that adds or changes an endpoint, a CLI flag, or
#       an environment variable. Default base: main.
#   .agents/flow/ticket.sh done
#       The agent named by the last NEXT has finished and saved
#       agent-report.md.
#   .agents/flow/ticket.sh resume --decision "<the person's answer>"
#       After an ASK, once the person has answered. Records the answer in
#       .runs/<id>/decisions.md and the next commit, clears the ASK, and
#       prints NEXT for the step the ASK came from. It never skips a step or
#       marks a check passed.
#   .agents/flow/ticket.sh resume --standing <class> --decision "<what and why>"
#       The same, under a standing approval in
#       .agents/local/standing-approvals.md instead of a fresh answer. See
#       "Standing approvals" in .agents/flow/pipeline.md.
#   .agents/flow/ticket.sh next      Print the current NEXT again.
#   .agents/flow/ticket.sh status    Print where the ticket is.
#
# Every call ends with one of:
#   NEXT: <agent>     run this agent with the PROMPT printed under it, then call "done"
#   ASK: <reason>     stop and ask the person. Nothing else may run until
#                     "resume --decision" records their answer.
#   DONE: <summary>   the ticket is ready for the person to test
#
# State lives in .runs/<ticket-id>/ and is never committed. See
# .agents/flow/pipeline.md.

set -uo pipefail

MAX_TRIES=2      # times one agent may fail its own check in a row
MAX_RETURNS=2    # times the work may go back: to Implementer-Agent, or to Test-Agent for a test defect

root="$(git rev-parse --show-toplevel 2>/dev/null)" || { echo "ASK: this folder is not a git repository."; exit 2; }
cd "$root"
skills=".agents/skills"

# Push the ticket branch to origin after each committed step, so the work
# and its history survive the machine it runs on. CI runs only on pull
# requests and main, so a pushed ticket branch starts no CI run. 0 turns
# it off.
PUSH_BRANCH=1

# Regenerate the API spec right after Implementer-Agent, when AGENTS.md says
# "API spec is: generated from code by `<command>`". The script runs that
# command and commits what it changed as "<ticket>: regenerate API spec", so
# no agent has to remember it. 0 turns it off.
SPEC_REGEN=1

# TAILOR: the generated spec file. When merging the base branch conflicts in
# this file and nowhere else, the script takes the base's copy and runs the
# spec command again instead of stopping.
SPEC_FILE="openapi.yaml"

# Merge the base branch into the ticket branch before Test-Agent's Verify
# run, so Verify, Review and Security see the code as it will land. Fetches
# origin first when there is one, and fast-forwards the local base branch to
# origin's, so the checks' "changes since base" stay this ticket's own. A
# conflict stops the run and asks. 0 turns it off.
MERGE_BASE=1

# Renumber the ticket's own Django migrations after each merge of the base
# branch, when another ticket landed migrations with the same numbers in the
# same app (.agents/shared/migration-renumber.sh). The fix is committed as
# "<ticket>: renumber migrations after merging <base>". "auto" turns it on
# when manage.py is at the repo root; 1 always; 0 never.
MIGRATION_RENUMBER=auto

# Redo a merge of the base branch by itself when every conflict is a simple
# one: a Markdown file where both sides only added lines at the same spot
# (both are kept, the ticket's first), or the generated spec. Any other
# conflict undoes the merge and asks. 0 turns it off.
MERGE_SIMPLE=1

# TAILOR: the seed data files a "seed-add" standing approval may add rows to
# (extended regex).
SEED_FILES='(^|/)seed[^/]*\.sql$'

# The optional retro: a command run after every DONE and ASK, which copies
# the build records out of this checkout. Empty turns it off. See
# .agents/setup/retro.md, for example:
#   RETRO_CAPTURE_CMD='.agents/shared/retro-capture.sh --dest "$HOME/build-records"'
RETRO_CAPTURE_CMD=""

# Project settings. A value set in .agents/local/ticket.sh replaces the one
# in this script. install.sh never changes that file.
if [ -f .agents/local/ticket.sh ]; then . .agents/local/ticket.sh; fi

# The event log, .runs/events.jsonl: one JSON line per step, check, ASK,
# resume, return and DONE. See "Event log" in .agents/flow/pipeline.md.
if [ -f .agents/shared/events.sh ]; then . .agents/shared/events.sh; else event() { return 0; }; fi
# Check scripts log their runs too, and this tells them ticket.sh ran them.
export AGENTS_CALLER=ticket.sh

die() { event ask reason="$(printf '%s' "$*" | cut -c1-300)"; echo "ASK: $*"; exit 2; }

# --- state: one "key=value" per line in .runs/<id>/state ---------------------
id=""
state=""
get() { sed -n "s/^$1=//p" "$state" | head -n 1; }
put() {
  grep -v "^$1=" "$state" > "$state.new" || true
  echo "$1=$2" >> "$state.new"
  mv "$state.new" "$state"
}
load() {
  [ -f .runs/current ] || die "no ticket is running. Start one with: .agents/flow/ticket.sh start <ticket-id>"
  id="$(cat .runs/current)"
  state=".runs/$id/state"
  [ -f "$state" ] || die "the state file $state is missing. Start the ticket again."
}

title_of() {
  local t
  t="$(sed -n 's/^title: *//p' "$skills/$1/agent.yaml" 2>/dev/null | head -n 1)"
  echo "${t:-$1}"
}

command_set() {
  local v
  v="$(grep -E "^(- )?$1( \([^)]*\))?:" AGENTS.md 2>/dev/null | head -n 1 | sed 's/^[^:]*: *//')"
  case "$v" in ""|None|None.) return 1 ;; esac
  return 0
}

# --- what to tell each agent --------------------------------------------------
prompt_for() {
  local step="$1" base returns note=""
  base="$(get base)"
  returns="$(get returns)"
  case "$step" in
    api-agent:design)
      echo "Ticket $id. Design mode. Write the ticket's interface changes into the API spec, before any code exists. The base branch is $base." ;;
    api-agent:check)
      echo "Ticket $id. Check mode. Check this branch's interface changes against the API spec. The base branch is $base." ;;
    test-agent:write)
      if [ -n "$(get defect)" ]; then
        echo "Ticket $id. Write mode, fixing one test. Implementer-Agent reported the acceptance test for $(get defect) as a test defect. Read \"Test defects:\" in $(get defect_report). Fix only that test, as \"Procedure: fix one test\" in your SKILL.md says. Keep what the criterion means, and never weaken the test. The base branch is $base."
      else
        echo "Ticket $id. Write mode. Write the acceptance tests for the ticket's criteria. Each must fail, because the code doesn't exist yet. The base branch is $base."
      fi ;;
    implementer-agent)
      if [ "${returns:-0}" -gt 0 ] && [ -n "$(get test_fixed)" ]; then
        note=" This is return $returns: Test-Agent fixed the acceptance test for $(get test_fixed) that you reported as a test defect. Read $(get return_file), then make every acceptance test pass."
      elif [ "${returns:-0}" -gt 0 ]; then
        note=" This is return $returns: an earlier try was sent back. First read $(get return_file) and fix what it reports."
      fi
      echo "Ticket $id. Build the ticket: make its acceptance tests pass with the smallest code change. The base branch is $base.$note" ;;
    lint-agent)
      echo "Ticket $id. Fix lint on this branch's changed files against $base, without changing behavior." ;;
    test-agent:verify)
      echo "Ticket $id. Verify mode. Run the acceptance tests against the running app and report each criterion with evidence. The base branch is $base." ;;
    docs-agent)
      if [ -n "$(get docs_criteria)" ]; then
        note=" Implementer-Agent handed you criteria that only a docs change can meet: $(get docs_criteria). Read \"Docs criteria:\" in $(get docs_report) and make each of those docs changes too."
      fi
      echo "Ticket $id. Update the docs for this branch against $base.$note" ;;
    review-agent)
      if [ -n "$(get test_fixes)" ]; then
        note=" Test-Agent changed acceptance tests on this branch after Implementer-Agent reported test defects: $(get test_fixes | sed 's/;$//; s/;/; /g'). Check each one, as \"Test fixes\" in your SKILL.md says."
      fi
      echo "Ticket $id. Review this branch against the ticket. The base branch is $base.$note" ;;
    security-agent)
      echo "Ticket $id. Review this branch's change for security problems. The base branch is $base." ;;
    build-agent:deploy)
      echo "Ticket $id. Run every build step, and if all pass, deploy this branch to staging. Never deploy to production." ;;
  esac
}

# Set reprint=1 before a call that only shows the same NEXT, ASK or DONE
# again, so the event log doesn't count it twice.
reprint=""
print_next() {
  local queue step agent mode out
  out="agent-report.md"
  queue="$(get queue)"
  if [ -n "$(get ask)" ]; then
    [ -n "$reprint" ] || event ask reason="$(get ask | cut -c1-300)"
    echo "ASK: $(get ask)"
    echo "Reports and check output are in .runs/$id/."
    echo "When the person answers, run: .agents/flow/ticket.sh resume --decision \"<their answer, in their words>\""
    [ -n "$reprint" ] || retro_capture ask
    return
  fi
  if [ -z "$queue" ]; then
    [ -n "$reprint" ] || event done flags="$(get flags | tr ';' '\n' | grep -c . || true)"
    echo "DONE: ticket $id is on branch $(get branch), ready for the person to test."
    echo "Reports: .runs/$id/"
    if [ -n "$(get flags)" ]; then
      echo "For the person to read first:"
      get flags | tr ';' '\n' | sed '/^$/d; s/^/  - /'
    fi
    if [ "$PUSH_BRANCH" = 1 ] && git remote get-url origin >/dev/null 2>&1; then
      echo "The branch is pushed to origin, and nothing was merged. The person tests it, then merges and releases."
    else
      echo "Nothing was pushed or merged. The person tests it, then merges and releases."
    fi
    [ -n "$reprint" ] || retro_capture done
    return
  fi
  step="${queue%% *}"
  agent="${step%%:*}"
  mode=""
  case "$step" in *:*) mode="${step#*:}" ;; esac
  [ -n "$reprint" ] || event next agent="$agent" mode="$mode" try="$(( $(get tries) + 1 ))" step="$(( $(get count) + 1 ))"
  echo "NEXT: $agent"
  [ -n "$mode" ] && echo "MODE: $mode"
  decision="$(get decision)"
  # Agents whose check runs the test suites run only its static part; "done"
  # runs the full check once. See "Stored results" in pipeline.md.
  checkrun="run your check script before you finish."
  case "$agent" in
    test-agent|implementer-agent) checkrun="run your check script with --static before you finish. Don't run the full check: ticket.sh runs it, with the tests, once you call done." ;;
  esac
  echo "PROMPT: $(prompt_for "$step")${decision:+ The person answered the last stop: \"$decision\". Follow that answer.} Save your report to $out in the project root and $checkrun"
  if [ "$(get tries)" -gt 0 ]; then
    echo "RETRY: this agent's last try failed its check. Add this to the prompt: Your last try failed the check. Read $(get last_check), fix what it lists, and save $out again."
  fi
  echo "THEN: .agents/flow/ticket.sh done"
}

# Runs RETRO_CAPTURE_CMD, when set, with RETRO_TICKET and RETRO_EVENT (done
# or ask) in its environment. Its output goes to .runs/<id>/capture.txt. A
# failed capture prints one CAPTURE FAILED line and never changes the
# ticket's outcome.
retro_capture() {
  local t0 code
  [ -n "$RETRO_CAPTURE_CMD" ] || return 0
  t0="$(date +%s)"
  RETRO_TICKET="$id" RETRO_EVENT="$1" bash -c "$RETRO_CAPTURE_CMD" >> ".runs/$id/capture.txt" 2>&1 < /dev/null
  code=$?
  event capture on="$1" exit="$code" seconds="$(( $(date +%s) - t0 ))"
  if [ "$code" -eq 0 ]; then
    echo "Captured the build records. Output: .runs/$id/capture.txt"
  else
    echo "CAPTURE FAILED: exit $code; the ticket goes on. Output: .runs/$id/capture.txt"
  fi
  return 0
}

# Pushes the ticket branch, when there is an origin. A failed push never
# stops the ticket: the next committed step tries again.
push_branch() {
  local b
  [ "$PUSH_BRANCH" = 1 ] || return 0
  git remote get-url origin >/dev/null 2>&1 || return 0
  b="$(get branch)"
  if git push -q -u origin "$b" >> ".runs/$id/push.txt" 2>&1; then
    echo "Pushed $b to origin."
  else
    echo "PUSH FAILED: $b stays local for now; the next step tries again. Output: .runs/$id/push.txt"
  fi
}

# The command from "API spec is: generated from code by `<command>`" in
# AGENTS.md, or nothing.
spec_cmd() {
  grep -E '^(- )?API spec is:' AGENTS.md 2>/dev/null | head -n 1 |
    sed -nE 's/.*generated from code by `([^`]+)`.*/\1/p'
}

# Runs the spec command and commits what it changed. On failure it sets an
# ASK and returns 1, leaving the tree as it was before the command.
regen_spec() {
  local cmd log
  [ "$SPEC_REGEN" = 1 ] || return 0
  cmd="$(spec_cmd)"
  [ -n "$cmd" ] || return 0
  log=".runs/$id/spec-regen.txt"
  echo "== $(date -u '+%H:%M:%S') $cmd" >> "$log"
  if ! bash -c "$cmd" >> "$log" 2>&1 < /dev/null; then
    git checkout -q -- . 2>/dev/null
    put ask "the API spec command \`$cmd\` failed on ticket $id. Read $log."
    put script_step regen
    return 1
  fi
  if [ -z "$(git status --porcelain)" ]; then
    echo "The API spec already matches the code."
    return 0
  fi
  git add -A
  if git commit -q -m "$id: regenerate API spec" >> "$log" 2>&1; then
    event commit agent=spec-regen label=spec-regen commit="$(git rev-parse --short HEAD)"
    echo "Regenerated the API spec with $cmd and committed it."
    push_branch
  else
    git reset -q
    git checkout -q -- . 2>/dev/null
    put ask "the commit of the regenerated API spec was refused on ticket $id, most likely by the pre-commit hook. Read $log."
    put script_step regen
    return 1
  fi
}

# True when a conflicted Markdown file only has hunks where both sides added
# lines and neither changed or removed a base line. Then both can be kept.
add_only_md() {
  local f="$1" d rc
  case "$f" in *.md) ;; *) return 1 ;; esac
  d="$(mktemp -d)"
  git show ":2:$f" > "$d/ours" 2>/dev/null || { rm -rf "$d"; return 1; }
  git show ":3:$f" > "$d/theirs" 2>/dev/null || { rm -rf "$d"; return 1; }
  git show ":1:$f" > "$d/base" 2>/dev/null || : > "$d/base"
  git merge-file -p --diff3 "$d/ours" "$d/base" "$d/theirs" > "$d/diff3" 2>/dev/null
  # Fails on any line between a ||||||| and its ======= marker: a base line
  # one side changed.
  awk '/^\|\|\|\|\|\|\| /{inbase=1; next} /^=======$/{inbase=0; next} inbase{bad=1} END{exit bad}' "$d/diff3"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    git merge-file -p --union "$d/ours" "$d/base" "$d/theirs" > "$f" && git add -- "$f" || rc=1
  fi
  rm -rf "$d"
  return "$rc"
}

# After a merge of the base branch, renumbers the ticket's own Django
# migrations that clash with the base's and commits the change. Sets an ASK
# and returns 1 when it can't. Does nothing when there's no clash, so it is
# safe to run after every merge, and after a merge done by hand.
renumber_migrations() {
  local target="$1" log out
  case "$MIGRATION_RENUMBER" in
    1) ;;
    auto) [ -f manage.py ] || return 0 ;;
    *) return 0 ;;
  esac
  [ -x .agents/shared/migration-renumber.sh ] || return 0
  log=".runs/$id/migrations.txt"
  echo "== $(date -u '+%H:%M:%S') migration-renumber.sh $target" >> "$log"
  if ! out="$(.agents/shared/migration-renumber.sh "$target" 2>&1)"; then
    echo "$out" >> "$log"
    git reset -q --hard HEAD >> "$log" 2>&1
    put ask "after merging $target into $(get branch), the ticket's migrations clash with the base's and couldn't be renumbered by the script. Read $log."
    put script_step merge
    return 1
  fi
  [ -n "$out" ] && echo "$out" >> "$log"
  [ -n "$(git status --porcelain)" ] || return 0
  git add -A
  if git commit -q -m "$id: renumber migrations after merging $(get base)

$out" >> "$log" 2>&1; then
    event commit agent=migration-renumber label=migration-renumber commit="$(git rev-parse --short HEAD)"
    flag "Migrations renumbered after merging $target: see $log"
    echo "Renumbered this ticket's migrations after the ones $target added:"
    echo "$out" | sed 's/^/  /'
    push_branch
  else
    git reset -q --hard HEAD >> "$log" 2>&1
    put ask "the commit of the renumbered migrations was refused on ticket $id, most likely by the pre-commit hook. Read $log."
    put script_step merge
    return 1
  fi
}

# Merges the base branch into the ticket branch, then renumbers clashing
# migrations. On a conflict it redoes the merge by itself when every
# conflict is simple (MERGE_SIMPLE): the generated SPEC_FILE, regenerated
# from the merged code, or a Markdown file where both sides only added
# lines. Otherwise it aborts the merge, sets an ASK and returns 1.
merge_base() {
  local base target log conflicts cmd f hard="" simple="" spec=0
  [ "$MERGE_BASE" = 1 ] || return 0
  base="$(get base)"
  log=".runs/$id/merge.txt"
  target="$base"
  if git remote get-url origin >/dev/null 2>&1 &&
     git fetch -q origin "$base" >> "$log" 2>&1 &&
     git rev-parse --verify -q "refs/remotes/origin/$base" >/dev/null; then
    target="origin/$base"
    # Fast-forward only: a local base with commits origin lacks stays as is.
    if git merge-base --is-ancestor "$base" "origin/$base" 2>/dev/null; then
      git branch -f "$base" "origin/$base" >> "$log" 2>&1
    fi
  fi
  if git merge-base --is-ancestor "$target" HEAD; then
    renumber_migrations "$target"
    return
  fi
  if git merge -q --no-edit -m "$id: merge $base" "$target" >> "$log" 2>&1; then
    event merge base="$base" commit="$(git rev-parse --short HEAD)"
    echo "Merged $target into $(get branch)."
    push_branch
    renumber_migrations "$target"
    return
  fi
  conflicts="$(git diff --name-only --diff-filter=U)"
  cmd="$(spec_cmd)"
  if [ -n "$conflicts" ]; then
    while IFS= read -r f; do
      if [ "$f" = "$SPEC_FILE" ] && [ "$SPEC_REGEN" = 1 ] && [ -n "$cmd" ]; then
        spec=1
      elif [ "$MERGE_SIMPLE" = 1 ] && add_only_md "$f"; then
        simple="$simple $f"
      else
        hard="$hard $f"
      fi
    done <<< "$conflicts"
  fi
  if [ -n "$conflicts" ] && [ -z "$hard" ]; then
    if [ "$spec" = 1 ]; then
      git checkout -q --theirs -- "$SPEC_FILE"
      bash -c "$cmd" >> "$log" 2>&1 < /dev/null || hard=" $SPEC_FILE (the spec command failed)"
    fi
  fi
  if [ -n "$conflicts" ] && [ -z "$hard" ] && git add -A &&
     git commit -q --no-edit -m "$id: merge $base$( [ "$spec" = 1 ] && echo ", API spec regenerated")$( [ -n "$simple" ] && echo ", kept both sides' added lines in$simple")" >> "$log" 2>&1; then
    event merge base="$base" commit="$(git rev-parse --short HEAD)"
    if [ "$spec" = 1 ] && [ -z "$simple" ]; then
      echo "Merged $target into $(get branch). Only $SPEC_FILE conflicted, so it was regenerated from the merged code."
    elif [ "$spec" = 1 ]; then
      echo "Merged $target into $(get branch). $SPEC_FILE conflicted, so it was regenerated from the merged code."
    else
      echo "Merged $target into $(get branch)."
    fi
    if [ -n "$simple" ]; then
      echo "Both sides only added lines in$simple, so both were kept, this ticket's first."
      flag "Merge of $target kept both sides' added lines in$simple: check they read well together"
    fi
    push_branch
    renumber_migrations "$target"
    return
  fi
  git merge --abort >> "$log" 2>&1
  if [ -n "$conflicts" ]; then
    put ask "merging $target into $(get branch) conflicts in: $(echo "$conflicts" | tr '\n' ' ' | sed 's/ *$//'). The merge was undone. Read $log."
  else
    put ask "merging $target into $(get branch) failed. The merge was undone. Read $log."
  fi
  put script_step merge
  return 1
}

flag() {
  local old
  old="$(get flags)"
  put flags "$old$1;"
}

# Implementer-Agent's check caps its test runs by counting the logs in
# logs/implementer/. Move earlier logs (from another ticket, or from a try
# that was sent back) into this ticket's run folder, so the cap counts only
# the coming try and the old evidence is kept.
archive_implementer_logs() {
  local logs="logs/implementer" dest
  ls "$logs"/run-*.log >/dev/null 2>&1 || return 0
  dest=".runs/$id/implementer-logs-$(date +%Y%m%dT%H%M%S)"
  mkdir -p "$dest"
  mv "$logs"/run-*.log "$dest"/
}

# --- standing approvals ------------------------------------------------------
# Checks a "resume --standing <class>" against .agents/local/standing-approvals.md
# and does what the class allows. Refuses, and keeps the ASK, on anything else.
standing_refuse() {
  echo "resume --standing $standing refused: $*"
  reprint=1
  print_next
  exit 2
}
standing_resume() {
  local sa=".agents/local/standing-approvals.md" words changed other out appr added f
  [ -f "$sa" ] || standing_refuse "there is no $sa. Ask the person."
  sa_who="$(sed -n 's/^Approved by: *//p' "$sa" | head -n 1)"
  words="$(sed -n "s/^Owner's words: *//p" "$sa" | head -n 1)"
  sa_expires="$(sed -n 's/^Expires: *//p' "$sa" | head -n 1 | cut -c1-10)"
  [ -n "$sa_who" ] && [ -n "$words" ] || standing_refuse "$sa needs \"Approved by:\" and \"Owner's words:\" lines."
  case "$sa_expires" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;;
    *) standing_refuse "$sa needs an \"Expires: YYYY-MM-DD\" line." ;;
  esac
  if [ "$(date -u +%Y-%m-%d)" \> "$sa_expires" ]; then
    standing_refuse "the standing approvals expired on $sa_expires. Ask the person."
  fi
  grep -qxF -- "- $standing" "$sa" || standing_refuse "$sa doesn't list \"- $standing\". Ask the person."
  case "$standing" in
    check-fix)
      # The fix is committed here, on its own, with an approval file that
      # quotes the standing approval. The agent's own uncommitted work from
      # its failed try stays as it is.
      changed="$( { git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u |
        grep -E '^\.agents/skills/[^/]+/(check\.sh|tools/[^/]+)$' || true)"
      [ -n "$changed" ] || standing_refuse "there is no uncommitted change to .agents/skills/<agent>/check.sh or tools/ to record."
      out="$(.agents/shared/loosen-check.sh 2>&1)" ||
        standing_refuse "the change could loosen a check, so it needs the person: $(echo "$out" | grep '^FAIL' | sed 's/^FAIL: //' | tr '\n' ' ')"
      mkdir -p .agents/approvals
      appr=".agents/approvals/$(date -u +%Y%m%d-%H%M%S)-$id-check-fix.md"
      {
        echo "Approved by: $sa_who (standing approval check-fix, expires $sa_expires)"
        echo "Owner's words: $words"
        echo "Used for: ticket $id: $text"
        echo
        echo "$changed" | while IFS= read -r f; do .agents/shared/approve.sh "$f"; done
      } > "$appr"
      # Paths are one per line; check files have no spaces in their names.
      git add -- $changed "$appr"
      if ! git commit -q -m "$id: check fix under standing approval check-fix" \
           -m "Decision: standing approval check-fix ($sa_who, expires $sa_expires): $text" -- $changed "$appr" > /dev/null 2>&1; then
        git reset -q -- $changed "$appr"
        rm -f "$appr"
        standing_refuse "the commit was refused, most likely by the pre-commit hook."
      fi
      push_branch
      committed=1 ;;
    seed-add)
      # Only new rows: no line removed or changed, and no added line that
      # starts a statement other than INSERT. The rows are committed here, on
      # their own, so the step that asked for them can run again.
      changed="$( { git diff --name-only HEAD; git ls-files --others --exclude-standard; } | sort -u |
        grep -E -- "$SEED_FILES" || true)"
      [ -n "$changed" ] || standing_refuse "there is no uncommitted change to a seed file (SEED_FILES) to record."
      for f in $changed; do
        [ -e "$f" ] || standing_refuse "$f was deleted, so it needs the person."
        if git ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then
          [ "$(git diff --numstat HEAD -- "$f" | cut -f2)" = 0 ] ||
            standing_refuse "$f has removed or changed lines. seed-add only covers new rows, so it needs the person."
          added="$(git diff -U0 HEAD -- "$f" | grep '^+' | grep -v '^+++ ' | sed 's/^+//')"
        else
          added="$(cat -- "$f")"
        fi
        other="$(echo "$added" | grep -Ei '(^|;)[[:space:]]*(drop|delete|truncate|alter|update|create|grant|revoke|copy|do|call|set|begin|commit|rollback)([[:space:]]|;|$)' | head -n 1 || true)"
        [ -z "$other" ] ||
          standing_refuse "$f adds a statement that isn't a new row, so it needs the person: $(echo "$other" | cut -c1-80)"
      done
      # Paths are one per line; seed files have no spaces in their names.
      git add -- $changed
      if ! git commit -q -m "$id: seed rows under standing approval seed-add" \
           -m "Decision: standing approval seed-add ($sa_who, expires $sa_expires): $text" -- $changed > /dev/null 2>&1; then
        git reset -q -- $changed
        standing_refuse "the commit was refused, most likely by the pre-commit hook."
      fi
      push_branch
      committed=1 ;;
    rerun-after-fix)
      grep -qi 'cause:' <<< "$text" ||
        standing_refuse "name the cause: --decision \"cause: <what the check did differently, and the fix>\""
      ;;
    *) standing_refuse "unknown class \"$standing\". The classes are check-fix, seed-add and rerun-after-fix." ;;
  esac
}

# --- start ---------------------------------------------------------------------
cmd="${1:-}"
[ "$#" -gt 0 ] && shift

if [ "$cmd" = "start" ]; then
  id=""
  api=0
  base="main"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --api) api=1 ;;
      --base) shift; base="${1:-main}" ;;
      -*) die "unknown option $1" ;;
      *) id="$1" ;;
    esac
    shift
  done
  [ -n "$id" ] || die "give a ticket id: .agents/flow/ticket.sh start <ticket-id>"
  EVENT_TICKET="$id"
  case "$id" in *[!A-Za-z0-9._-]*) die "the ticket id may hold only letters, digits, dots, dashes, and underscores." ;; esac

  missing=""
  for a in test-agent implementer-agent docs-agent review-agent security-agent; do
    [ -f "$skills/$a/SKILL.md" ] || missing="$missing $a"
  done
  [ -z "$missing" ] || die "these agents are not installed:$missing. Run install.sh from the agents repo."
  if [ "$api" -eq 1 ] && [ ! -f "$skills/api-agent/SKILL.md" ]; then
    die "--api needs api-agent, which is not installed."
  fi
  git rev-parse --verify -q "$base" >/dev/null || die "the base branch $base doesn't exist."

  # Every commit goes through the project's hooks. A fresh clone has them
  # off, which would skip the secret scan and the guards without a word.
  [ -x .agents/shared/hooks-check.sh ] || die ".agents/shared/hooks-check.sh is missing. Run install.sh from the agents repo."
  hooks_out="$(.agents/shared/hooks-check.sh 2>&1)" || die "$(echo "$hooks_out" | grep '^FAIL' | sed 's/^FAIL: //' | tr '\n' ' ')"

  # Keep run files and reports out of git, without touching .gitignore.
  exclude="$(git rev-parse --git-path info/exclude)"
  mkdir -p "$(dirname "$exclude")"
  for line in ".runs/" "/agent-report.md"; do
    grep -qxF "$line" "$exclude" 2>/dev/null || echo "$line" >> "$exclude"
  done

  if [ -n "$(git status --porcelain)" ]; then
    die "there are uncommitted changes. Commit or remove them first, so each agent's change can be told apart."
  fi

  branch="ticket/$(echo "$id" | tr 'A-Z' 'a-z')"
  if git rev-parse --verify -q "$branch" >/dev/null; then
    die "the branch $branch already exists. To go on with it, run: .agents/flow/ticket.sh next. To start over, delete the branch and .runs/$id first."
  fi
  git checkout -q -b "$branch" "$base" || die "couldn't create the branch $branch from $base."

  mkdir -p ".runs/$id"
  echo "$id" > .runs/current
  state=".runs/$id/state"
  : > "$state"
  queue="test-agent:write implementer-agent docs-agent test-agent:verify review-agent security-agent"
  [ "$api" -eq 1 ] && queue="api-agent:design $queue"
  if [ -f "$skills/build-agent/SKILL.md" ] && command_set "Deploy"; then
    queue="$queue build-agent:deploy"
  fi
  put base "$base"
  put branch "$branch"
  put queue "$queue"
  put tries 0
  put returns 0
  put count 0
  put flags ""
  put ask ""
  archive_implementer_logs
  event start base="$base" branch="$branch" queue="$queue"
  echo "Started ticket $id on branch $branch."
  print_next
  exit 0
fi

load

case "$cmd" in
  next) reprint=1; print_next; exit 0 ;;
  status)
    echo "Ticket: $id"
    echo "Branch: $(get branch)"
    echo "Steps left: $(get queue)"
    echo "Returns to Implementer-Agent: $(get returns) of $MAX_RETURNS"
    ls ".runs/$id" | grep -v '^state$' | sed 's/^/  /'
    exit 0 ;;
  resume)
    text=""
    standing=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --decision) shift; text="${1:-}" ;;
        --standing) shift; standing="${1:-}" ;;
        *) echo "unknown option $1"; exit 2 ;;
      esac
      shift
    done
    # One line, so it fits the state file and the commit message.
    text="$(printf '%s' "$text" | tr '\n\r' '  ' | sed 's/^ *//; s/ *$//')"
    if [ -z "$(get ask)" ]; then
      echo "There is no ASK to resume on ticket $id."
      reprint=1
      print_next
      exit 1
    fi
    if [ -z "$text" ]; then
      echo "resume needs the person's answer, in their words: .agents/flow/ticket.sh resume --decision \"<their answer>\""
      reprint=1
      print_next
      exit 2
    fi
    committed=0
    if [ -n "$standing" ]; then
      standing_resume
      text="standing approval $standing ($sa_who, expires $sa_expires): $text"
    fi
    {
      echo "## $(date -u '+%Y-%m-%d %H:%M UTC')"
      echo "ASK: $(get ask)"
      echo "Decision: $text"
      echo
    } >> ".runs/$id/decisions.md"
    put decision "$text"
    [ "$committed" -eq 1 ] || echo "Decision: $text" >> ".runs/$id/decisions.pending"
    put ask ""
    put tries 0
    # Never the decision text: it can hold the person's own words.
    event resume standing="$standing"
    echo "Recorded the decision in .runs/$id/decisions.md."
    # A script step that set the ASK runs again before the next agent. A
    # merge the person finished by hand is found and skipped.
    script_step="$(get script_step)"
    put script_step ""
    case "$script_step" in
      regen) regen_spec ;;
      merge) merge_base ;;
    esac
    print_next
    exit 0 ;;
  done) ;;
  *) die "unknown command \"$cmd\". Use start, done, resume, next, or status." ;;
esac

# --- done: check, save, decide, commit ----------------------------------------
reprint=1
[ -z "$(get ask)" ] || { print_next; exit 0; }
queue="$(get queue)"
[ -n "$queue" ] || { print_next; exit 0; }
reprint=""
step="${queue%% *}"
rest=""
case "$queue" in *" "*) rest="${queue#* }" ;; esac
agent="${step%%:*}"
mode=""
case "$step" in *:*) mode="${step#*:}" ;; esac
base="$(get base)"
title="$(title_of "$agent")"

[ "$(git rev-parse --abbrev-ref HEAD)" = "$(get branch)" ] ||
  die "the current branch is not $(get branch). Check it out, then run: .agents/flow/ticket.sh done"

count=$(( $(get count) + 1 ))
put count "$count"
label="$(printf '%02d' "$count")-$agent${mode:+-$mode}"
check_out=".runs/$id/$label.check.txt"
saved=".runs/$id/$label.md"

fail_try() {
  local tries
  tries=$(( $(get tries) + 1 ))
  put tries "$tries"
  put last_check "$check_out"
  event fail_try agent="$agent" label="$label" tries="$tries" max="$MAX_TRIES"
  if [ "$tries" -ge "$MAX_TRIES" ]; then
    put ask "$title failed its check $tries times in a row on ticket $id. Read $check_out."
  fi
  print_next
  exit 0
}

out="agent-report.md"
if [ ! -f "$out" ]; then
  echo "FAIL: $title didn't save $out in the project root." > "$check_out"
  fail_try
fi
cp "$out" "$saved"

check_t0="$(date +%s)"
event check_start agent="$agent" label="$label"
case "$agent" in
  api-agent)         "$skills/$agent/check.sh" "$out" "$base" "$mode" > "$check_out" 2>&1 ;;
  test-agent)        BASE="$base" FIX_TESTS="$(get defect_tests)" "$skills/$agent/check.sh" "$out" > "$check_out" 2>&1 ;;
  review-agent)      BASE="$base" "$skills/$agent/check.sh" "$out" > "$check_out" 2>&1 ;;
  docs-agent|build-agent) "$skills/$agent/check.sh" "$out" > "$check_out" 2>&1 ;;
  *)                 "$skills/$agent/check.sh" "$out" "$base" > "$check_out" 2>&1 ;;
esac
check_exit=$?
event check_end agent="$agent" label="$label" exit="$check_exit" seconds="$(( $(date +%s) - check_t0 ))"
[ "$check_exit" -eq 0 ] || fail_try

# The check passed. Commit what the agent changed, through the project's hooks.
if [ -n "$(git status --porcelain)" ]; then
  git add -A
  # A person's answer to an ASK goes into the next commit's message.
  msg="$id: $title${mode:+ ($mode)}"
  pending=".runs/$id/decisions.pending"
  [ -s "$pending" ] && msg="$msg

$(cat "$pending")"
  if git commit -q -m "$msg" >> "$check_out" 2>&1; then
    rm -f "$pending"
    event commit agent="$agent" label="$label" commit="$(git rev-parse --short HEAD)"
    push_branch
  else
    git reset -q
    echo "FAIL: the commit was refused, most likely by the pre-commit hook. Its output is above." >> "$check_out"
    fail_try
  fi
fi
rm -f "$out"
put tries 0
put decision ""

# Read the outcome from the saved report.
send_back=""
defects=""
case "$step" in
  test-agent:write)
    # A fix of one test that Implementer-Agent reported as a test defect.
    fixed="$(get defect)"
    if [ -n "$fixed" ]; then
      if grep -Eq '^Test fix: .*\| *not changed' "$saved"; then
        put ask "Implementer-Agent reported a test defect for $fixed on ticket $id, but Test-Agent kept the test. A person decides. Read $(get defect_report) and $saved."
      else
        flag "Test-Agent changed the acceptance test for $fixed after Implementer-Agent reported a test defect: see $saved"
        put test_fixes "$(get test_fixes)$fixed (defect in $(get defect_report), fix in $saved);"
        put test_fixed "$fixed"
        put return_file "$saved"
      fi
      put defect ""
      put defect_tests ""
    fi ;;
  implementer-agent)
    stopped="$(sed -n 's/^Stopped: *//p' "$saved" | head -n 1)"
    case "$stopped" in ""|None|None.) ;; *) put ask "Implementer-Agent stopped on ticket $id: $stopped. Read $saved." ;; esac
    # "Test defects:" lines look like "- C5 | test: <name> | test expects: ...".
    defect_lines="$(sed -n '/^Test defects:/,/^$/p' "$saved" | grep -E '^- C[0-9]+ *\|' || true)"
    defects="$(echo "$defect_lines" | sed -nE 's/^- (C[0-9]+).*/\1/p' | tr '\n' ' ' | sed 's/ *$//')"
    # "Docs criteria:" lines look like "- C2 | test: <name> | docs change: `README.md: ...`".
    # Only a docs change can meet them, and Implementer-Agent may not edit
    # docs, so they wait for Docs-Agent. Test-Agent's Verify run checks them,
    # and a failure there sends the work back as usual.
    docs_crit="$(sed -n '/^Docs criteria:/,/^$/p' "$saved" | grep -E '^- C[0-9]+ *\|' \
      | sed -nE 's/^- (C[0-9]+).*/\1/p' | tr '\n' ' ' | sed 's/ *$//')"
    put docs_criteria "$docs_crit"
    put docs_report "$saved"
    # A failing test the report flags as a test defect goes to Test-Agent.
    # Any other failing test stops the run.
    unflagged="$(grep '| after: FAIL' "$saved" | while IFS= read -r l; do
      c="$(echo "$l" | sed -nE 's/^- (C[0-9]+):.*/\1/p')"
      case " $defects $docs_crit " in *" ${c:-?} "*) ;; *) echo "${c:-?}" ;; esac
    done)"
    if [ -n "$unflagged" ]; then
      put ask "Implementer-Agent couldn't make every acceptance test pass on ticket $id. Read \"Failing tests\" in $saved."
    fi
    # After the person answers, Implementer-Agent goes again.
    if [ -n "$(get ask)" ]; then
      defects=""
      rest="implementer-agent $rest"
    fi
    add=""
    if grep -q '^- Lint-Agent: needed' "$saved" && [ -f "$skills/lint-agent/SKILL.md" ]; then
      add="$add lint-agent"
    fi
    if grep -q '^- API-Agent: needed' "$saved" && [ -f "$skills/api-agent/SKILL.md" ] && command_set "API spec is"; then
      add="$add api-agent:check"
    fi
    rest="$(echo "$add $rest" | sed 's/^ *//')"
    if grep -q '^- ' <<< "$(sed -n '/^Needs approval:/,/^$/p' "$saved")" &&
       ! grep -qi '^- None' <<< "$(sed -n '/^Needs approval:/,/^$/p' "$saved")"; then
      flag "Implementer-Agent listed changes that need approval: see $saved"
    fi ;;
  test-agent:verify)
    if grep -q '| result: FAIL' "$saved"; then
      send_back="Test-Agent's Verify run found failing criteria"
    fi ;;
  review-agent)
    verdict="$(sed -n 's/^Verdict: *//p' "$saved" | head -n 1)"
    case "$verdict" in
      REJECTED*) send_back="Review-Agent rejected the change" ;;
      APPROVED_WITH_COMMENTS*) flag "Review-Agent approved with comments: see $saved" ;;
      APPROVED*) ;;
      *) put ask "Review-Agent's report has no verdict the pipeline knows (\"$verdict\"). Read $saved."
         rest="$step $rest" ;;
    esac ;;
  security-agent)
    result="$(sed -n 's/^Result: *//p' "$saved" | head -n 1)"
    case "$result" in
      BLOCK*) send_back="Security-Agent's result is BLOCK" ;;
      REVIEW*) flag "Security-Agent's result is REVIEW, so a person should read it: see $saved" ;;
      PASS*) ;;
      *) put ask "Security-Agent's report has no result the pipeline knows (\"$result\"). Read $saved."
         rest="$step $rest" ;;
    esac ;;
esac

# A test defect is a return too: Test-Agent fixes the one test, then the
# work goes on from Implementer-Agent. It counts against MAX_RETURNS.
if [ -n "$defects" ]; then
  send_back="Implementer-Agent reported a test defect for $defects"
fi

if [ -n "$send_back" ]; then
  returns=$(( $(get returns) + 1 ))
  put returns "$returns"
  event return agent="$agent" returns="$returns" to="$( [ -n "$defects" ] && echo test-agent || echo implementer-agent )" reason="$send_back"
  if [ "$returns" -gt "$MAX_RETURNS" ]; then
    # The return is queued but held: "resume" lets it go on once the person
    # says so.
    put ask "$send_back, and the work has already gone back $MAX_RETURNS times on ticket $id. Read $saved."
  fi
  rest="implementer-agent docs-agent test-agent:verify review-agent security-agent"
  if [ -n "$defects" ]; then
    rest="test-agent:write $rest"
    put defect "$defects"
    put defect_report "$saved"
    put defect_tests "$(echo "$defect_lines" | sed -nE 's/.*\| *test: *([^ |]+).*/\1/p' | tr '\n' ' ' | sed 's/ *$//')"
  else
    put return_file "$saved"
    put test_fixed ""
  fi
  archive_implementer_logs
  case " $(get queue) " in *" build-agent:deploy "*) rest="$rest build-agent:deploy" ;; esac
fi

put queue "$rest"

# Steps the script does itself, with no agent: regenerate the API spec after
# Implementer-Agent, and merge the base branch before Verify. Either can set
# an ASK; "resume" then runs that step again before the next agent.
if [ -z "$(get ask)" ] && [ "$step" = implementer-agent ]; then
  regen_spec
fi
if [ -z "$(get ask)" ] && [ "${rest%% *}" = test-agent:verify ]; then
  merge_base
fi
print_next
