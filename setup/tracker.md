# Close tickets when they land (optional)

When a ticket lands on `main`, its Linear issue should be Done. Left to a
person or an agent to remember, it drifts: one project had 37 landed tickets
still open before anyone noticed. This guide makes landing close the issue,
in code, and adds a nightly check that lists any drift. It's off by default,
and a project that doesn't use Linear never sees it.

## How it works

`.agents/flow/tracker.sh` talks to the Linear API directly.

- `tracker.sh landed` closes the tickets of one land commit. Your land
  script runs it right after it pushes `main`.
- `tracker.sh reconcile` reads every land and revert on `origin/main` and
  lists each ticket whose issue disagrees. `reconcile --fix` moves them.
  Run it from a nightly job.

A **land** is a commit on `main`'s first-parent line whose subject starts
with "Merge " (setting `TRACKER_LAND`), like `Merge DRI-12: reset my
password` or `Merge ticket/dri-12`. Every ticket id in that subject counts,
so `Merge DRI-64 and DRI-65: …` closes both. Commits inside a ticket
branch, like `Merge remote-tracking branch 'origin/main' into ticket/dri-65`,
aren't on that line, so they never count.

A **revert** is a land wrapped in `Revert "…"`, as `git revert` writes it.
The last land or revert of a ticket on `main` wins, so a ticket reverted and
then landed again counts as landed.

### What it changes

| Ticket on `main` | Issue in Linear | `landed` | `reconcile` | `reconcile --fix` |
| ---------------- | --------------- | -------- | ----------- | ----------------- |
| Landed | Open (any state but Done, Canceled, Duplicate) | Moves it to Done | `DRIFT` | Moves it to Done |
| Landed | Done, Canceled or Duplicate | `ALREADY CLOSED`, no change | Nothing | Nothing |
| Reverted | Done | Nothing (the land step never sees a revert) | `DRIFT` | Moves it back to Todo |
| Reverted | Open, Canceled or Duplicate | Nothing | Nothing | Nothing |

Running any command twice changes nothing the second time.

### Why reverts are reopened by reconcile, not the land step

Git has no hook that runs when someone pushes a revert, and a revert doesn't
go through your land script. So the land step can't see one. The reconcile
reads the reverts from `main`'s history instead. With `--fix` in the nightly
job, a reverted ticket is back in Todo by the next morning. To reopen it at
once, run `.agents/flow/tracker.sh reconcile --fix` after pushing the revert.

### Why the API, not Linear's magic words

Linear can close an issue when a commit with "Fixes DRI-12" reaches the
default branch. That needs Linear's GitHub integration, the "Link commits to
issues with magic words" setting, and a webhook on each repository. The
library can't install or check any of that, Linear's docs don't say what a
revert does, and the reconcile needs the API anyway. The API call is one
code path, it's tested offline (`tests/tracker.sh`), and it fails loudly.

## Turn it on

1. Make a Linear personal API key: Linear, Settings, Security & access,
   Personal API keys. Give it access to the team your tickets live in.
2. On the machine that lands tickets, put it in the environment as
   `LINEAR_API_KEY`, the way you keep other keys (see
   `.agents/setup/accounts.md`). Never commit it or write it into a file in
   the project.
3. Create `.agents/local/tracker.sh`:

   ```bash
   TRACKER=linear
   TRACKER_IDS='DRI-[0-9]+'
   TRACKER_LAND_SCRIPT='dev/land.sh'
   ```

   `TRACKER_IDS` is your team's key. If your Linear states aren't named
   `Done` and `Todo`, set `TRACKER_DONE_STATE` and `TRACKER_REOPEN_STATE`.
   If you squash-merge, so land commits don't start with "Merge ", set
   `TRACKER_LAND=''`. The defaults and their comments are at the top of
   `.agents/flow/tracker.sh`. `install.sh` never changes this file.
4. Call it from your land script, right after the push to `main` succeeds.
   For a script that prints `LANDED` like `dev/land.sh`:

   ```bash
   if git push -q origin main; then
     echo "LANDED: $branch on main at $(git rev-parse --short HEAD)"
     .agents/flow/tracker.sh landed HEAD ||
       echo "TRACKER: the issue wasn't closed. The nightly reconcile lists it; or run .agents/flow/tracker.sh reconcile --fix"
     exit 0
   fi
   ```

   The land has already happened, so a tracker failure must not turn it
   into a failed land. With the setting off, the call prints
   `TRACKER OFF` and does nothing, so the line can stay.
5. Run `.agents/shared/doctor.sh`. It prints `TRACKER READY`, or says what's
   wrong: a missing key, a state your team doesn't have, or a land script
   that doesn't call `tracker.sh landed`.
6. Commit `.agents/local/tracker.sh` and the land script. Both are guarded,
   so commit them with an approval file (see "Approving guarded changes" in
   `.agents/setup/lint.md`).

## The nightly reconcile

Add `LINEAR_API_KEY` as a repository secret (GitHub, the repository,
Settings, Secrets and variables, Actions). Then add a job to your nightly
workflow:

```yaml
  tracker:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - name: Landed tickets are closed in Linear
        env:
          LINEAR_API_KEY: ${{ secrets.LINEAR_API_KEY }}
        run: .agents/flow/tracker.sh reconcile
```

`reconcile` exits 1 when it finds drift, so the job goes red and lists the
tickets. Use `reconcile --fix` instead to close and reopen them, and keep
the list in the job's log. Start with plain `reconcile`, read the first
list, then switch to `--fix` once you trust it.

The first run reads all of `main`'s history, so it lists old drift too. Try
`reconcile --fix --dry-run` first: it prints `WOULD CLOSE` and `WOULD
REOPEN` lines and changes nothing.

## Check one ticket

```sh
.agents/flow/tracker.sh history DRI-12
```

prints the issue's state changes: when, who, from and to. The change made
by `tracker.sh` shows the API key's owner as the person who made it.
