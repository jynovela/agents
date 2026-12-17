# Set up linting for agents

Put every rule a tool can check in the linter config and hooks. Keep it out of
`AGENTS.md`. A rule in a config runs every time. A rule in prose works only
when the model remembers it, and small models forget.

This setup gives every agent, including the one that writes your code, the
same feedback loop: it edits a file, the linter reports, and it fixes the
code. Code checks also block the shortcuts agents take to make lint pass.

| Piece | File to copy | What it does |
| ----- | ------------ | ------------ |
| Linter config | `.agents/setup/ruff.toml` | Rules that catch common agent mistakes |
| Lint guard | `.agents/shared/lint-guard.sh` | Fails on new suppression comments, lint config edits, leftover files like `app_old.py`, and `--no-verify` |
| Context lint | `.agents/shared/context-lint.sh` | Checks `AGENTS.md`, role files, and wrappers: length, file references that no longer exist, leftover TODOs, frontmatter |
| Pre-commit hook | `.agents/setup/githooks/pre-commit` | Runs the linter on staged files, then both checks |
| Claude Code hook | `.agents/setup/claude-lint-hook.sh` | Lints each file right after Claude edits it |

The examples use Ruff for Python. For another stack, see "Other stacks" at
the end.

## 1. Install the linter

On macOS:

```sh
brew install ruff
```

Elsewhere, `pipx install ruff` or `pip3 install --user ruff`. Homebrew's
Python refuses `pip3 install` ("externally-managed-environment"), so use
`brew` there. Check that it runs from the same shell your agent uses:

```sh
which ruff && ruff --version
```

If `ruff` isn't found after a `--user` install, `python3 -m ruff --version`
may work instead. Then use `python3 -m ruff` in place of `ruff` in the
commands below.

## 2. Add the config

Copy `.agents/setup/ruff.toml` to the project root and fill in its `TAILOR`
comments: the Python version, files that may print, and banned APIs.

Each rule group in it is there for a reason:

| Rules | Catches |
| ----- | ------- |
| `E722`, `BLE`, `S110`, `S112` | Swallowed errors: bare `except`, `except Exception`, `except: pass` |
| `ASYNC` | Blocking calls such as `time.sleep` or `open` inside `async` functions |
| `S` | Security issues: `eval`, `shell=True`, SQL built from strings, hardcoded passwords |
| `T20`, `ERA` | `print` left in from debugging, commented-out code |
| `TID251` | Calls to APIs you've banned, with a message that names the helper to use |
| `PGH004`, `RUF100` | A `# noqa` with no rule code, or one that suppresses nothing |

Run it once over the existing code:

```sh
ruff check --statistics .
```

If that prints hundreds of errors, don't ask an agent to fix them all in one
go. Fix what Ruff can fix by itself with `ruff check --fix .`, review the
diff, and commit it. For the rest, turn off the noisy rules in the config for
now and turn them back on one at a time.

## 3. Fill in the commands in AGENTS.md

Agents run these to check their work:

```markdown
- Lint code: `ruff check . && ruff format --check .`
- Fix lint: `ruff check --fix . && ruff format .`
- Lint guard: `.agents/shared/lint-guard.sh`
- Lint agent files: `.agents/shared/context-lint.sh`
```

The shared guardrails in `AGENTS.md` already tell every agent to fix lint
and never silence it.

## 4. Install the pre-commit hook

From the repo root:

```sh
mkdir -p .githooks
cp .agents/setup/githooks/pre-commit .githooks/
git config core.hooksPath .githooks
```

Set `LINT`, `FORMAT_CHECK`, and `PATTERN` at the top of the hook if you
don't use Ruff.

Git doesn't copy the `git config` line into a new clone. Every fresh clone,
such as a cloud session, a CI runner, or a new worktree, starts with hooks
off. See "Session start" below for how each clone turns them back on.

The guard blocks changes to `.githooks/`, `.agents/shared/`, and each
`check.sh`, so the hook would block its own first commit. Commit it with an
approval file, as "Approving guarded changes" below says. Nobody needs
`--no-verify`, and agents never use it.

## Approving guarded changes

Some files keep agents honest: git hooks, lint and secret-scan config, CI
workflows, and the check scripts under `.agents/`. The lint guard and the
build guard fail on any change to them, in the pre-commit hook and in CI.
Only a person approves such a change. An approval file records it, and
then both guards pass that change.

An approval file lives in `.agents/approvals/`, one per approved change:

```markdown
# Approval: generate route types before the type check

Approved by: <the person's name>, in <where they said yes>, <date and time>
Owner's words: "<their exact words, such as: yes, approve the typegen change>"

Files:
- .github/workflows/ci.yml 3b18e512dba79e4c8300dd08aeb37f8e728b8dad
- package.json 9f2c0a1e4b7d3c6f8a5e2d1b0c9f8e7d6a5b4c3d
```

Each file line holds the file's path and the git hash of the content the
person approved. A later edit changes the hash, so the guards fail again
until the person approves the new content.

Steps for the agent:

1. Make the change. Run `.agents/shared/lint-guard.sh` and
   `.agents/shared/build-guard.sh`, and keep the files they FAIL on.
2. Stop and ask the person. Name each file and say in one plain sentence
   what changes and why. Never ask about two unrelated changes at once.
3. Only after the person says yes in their own words, write the approval
   file. Name it `.agents/approvals/<YYYY-MM-DD>-<short-name>.md`. Quote
   their words exactly. Get the file lines with
   `.agents/shared/approve.sh <file> <file> ...`.
4. Commit the approval file in the same commit as the change. The hook
   passes, and prints an `APPROVED:` line for each file.

Never write an approval file without the person's yes in this conversation,
and never edit an old one. A guard passes only a file whose approval has
both the "Approved by:" and the "Owner's words:" lines.

This is an audit trail, not a lock. An agent that breaks this rule could
write an approval file itself. But every approval is a committed file that
names the person and quotes them, so a forged one is easy to find in
`git log -- .agents/approvals`. A real lock needs a separate GitHub
account for the agent and branch protection, which on a private repo needs
a paid GitHub plan. See "Upgrade: a real lock" below.

### Upgrade: a real lock

Why the audit trail can't be a lock: in Claude Code on the web, the agent
pushes with your own GitHub login. Anything you can do through GitHub, it
can do too. It can write an approval file, re-run CI, add a label, or edit
the CI workflow. GitHub also never lets you approve a pull request that
your own login opened.

The fix is to give the agent its own GitHub login, and let GitHub itself
ask you before a guarded file changes. Checked against GitHub's docs, Nov
2026:

| You need | Why |
| -------- | --- |
| GitHub Pro on your account, or a public repo | Branch protection and code owners on a private repo need a paid plan |
| A second GitHub account for the agent, such as `<you>-agent` | So GitHub can tell the agent's changes from your approval |
| That account as a collaborator with **Write** access, not Admin | Admins can skip branch protection |

Steps for the owner:

1. Create the agent's GitHub account, and invite it to the repo with
   **Write** access.
2. Connect claude.ai to the agent's GitHub account instead of yours
   (claude.ai/connect-github). Not verified: whether claude.ai can switch the
   connected account without signing out of GitHub first.
3. Add `.github/CODEOWNERS` with your login on each guarded path, for
   example:

   ```text
   /.github/        @<you>
   /.githooks/      @<you>
   /.agents/        @<you>
   ruff.toml        @<you>
   eslint.config.*  @<you>
   ```

4. In the repo's **Settings**, then **Branches**, protect `main`: require a
   pull request with 0 approvals, turn on **Require review from Code
   Owners**, and turn on **Do not allow bypassing the above settings**.
   Not verified: whether GitHub still asks for the code owner's review
   when required approvals is 0. If it doesn't, set it to 1, and the agent
   asks you to approve every pull request instead.

Then the agent opens a pull request for every change. When it touches no
guarded file, the agent merges it itself, with no review. When it touches a
guarded file, GitHub waits until you approve it, one tap in GitHub Mobile.
The approval files in this section stay useful as the reason for each
change.

## Session start

`.agents/shared/session-start.sh` turns the hooks on in the clone it runs
in, installs a pinned gitleaks when it's missing, and fails when either is
still missing. Run it at the start of every session:

- **Claude Code** runs it by itself. `install.sh` creates
  `.claude/settings.json` with this hook when the project has none. When
  the project already has one, add the `SessionStart` entry by hand:

  ```json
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
  ```

- **Hermes and people** run `.agents/shared/session-start.sh` once in each
  new clone.
- **Claude project threads** never run the hook. Cloud threads don't run
  any hook in the repository's `.claude/settings.json`, and don't apply its
  permission rules or `env`. See "What threads pick up from your
  repositories" in the
  [Claude projects docs](https://code.claude.com/docs/en/claude-projects).
  The `run-ticket` skill runs `session-start.sh` itself before it starts a
  ticket. In other work, run it once in each new checkout.

Three checks catch a clone with hooks off: `.agents/shared/doctor.sh` fails,
`.agents/flow/ticket.sh start` refuses to start a ticket, and
`.agents/shared/hooks-check.sh` prints what to fix.

## 5. Add the Claude Code hook

This hook runs after every file Claude edits. It formats the file, applies
safe fixes, and sends any remaining errors back to Claude, which fixes them
in the same turn. It doesn't remove unused imports, because Claude often
adds an import one edit before the code that uses it.

```sh
mkdir -p .claude/hooks
cp .agents/setup/claude-lint-hook.sh .claude/hooks/lint-file.sh
```

Then add this to `.claude/settings.json`:

```json
{
  "hooks": {
    "PostToolUse": [
      {
        "matcher": "Edit|MultiEdit|Write",
        "hooks": [
          { "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/lint-file.sh" }
        ]
      }
    ]
  }
}
```

This hook doesn't run in Claude project threads, which skip every hook in
`.claude/settings.json`. There, lint feedback comes from the same three
places as for Hermes (below).

## 6. Hermes

Hermes documents shell hooks in its profile config (`~/.hermes/config.yaml`),
so they apply to every project, not just one repo. Their exact format isn't
verified here, so this setup doesn't depend on them. Hermes gets lint feedback
from three places instead:

- The shared guardrail in `AGENTS.md`, which tells it to run "Lint code" and
  "Lint guard" before it finishes.
- The pre-commit hook, when it commits.
- The role check scripts you run after each agent run.

If you get a Hermes hook working, point it at `.agents/setup/claude-lint-hook.sh`.
Its input format may differ.

## 7. Run the same checks in CI

The hook only runs on machines where it's installed. CI runs the same checks
on every pull request. Use the one project workflow in `.agents/setup/ci.yml` (see
`.agents/setup/build.md`). It installs Ruff at a pinned version, runs "Lint code" and
`context-lint.sh`, and runs the lint guard. Pin the Ruff version so a new
release doesn't fail every open pull request.

The lint guard blocks in CI, like every other step. An approved change
passes it through its approval file, so CI stays green on approved changes
and fails on any other change to a guarded file, even one that skipped the
hook (a commit with `--no-verify`, or one made in GitHub's web editor).

## 8. Turn repeated mistakes into rules

When you see the same mistake twice in review, don't add a sentence to
`AGENTS.md`. Add a rule:

1. If Ruff has a rule for it, add the rule code to `select`.
2. If agents call an API instead of your helper, ban the API under
   `[lint.flake8-tidy-imports.banned-api]`, with a message that names the
   helper.
3. Otherwise, add a `grep` check to a script in `.agents/shared/`. Print
   `file:line` and what to do instead.

Test each new rule on the existing code before you commit it.

## Lint-Agent

With this setup, most lint errors get fixed while the code is written. The
Lint-Agent (`.agents/skills/lint-agent/SKILL.md`) handles what's left: errors
autofix can't fix, and old errors when you turn on a new rule. It fixes only
safe rules by hand and lists the rest for you to approve. Point it at a
folder to clean up old errors one folder at a time.

## Other stacks

This setup is tested only with Ruff. For other linters, the same ideas
apply. For example, for JavaScript or TypeScript with ESLint:

- `linterOptions: { noInlineConfig: true, reportUnusedDisableDirectives: "error" }`
  in `eslint.config.js` turns off `eslint-disable` comments entirely, so the
  linter itself blocks suppressions.
- `no-empty` catches empty `catch` blocks, `no-console` catches leftover
  logging, `no-restricted-imports` bans APIs, and
  `@typescript-eslint/no-explicit-any` catches `any`.
- Set `LINT='npx eslint'`, `FORMAT_CHECK='npx prettier --check'`, and
  `PATTERN='\.(js|jsx|ts|tsx)$'` in the pre-commit hook.
