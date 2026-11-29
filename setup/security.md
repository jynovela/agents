# Set up secret scanning for agents

Agents read and write code fast, and they copy what they see. A key in a test,
a log, or a config file ends up in a commit unless code stops it. A rule in
`AGENTS.md` isn't enough: small models forget it, and in testing one leaked a
token into the docs. This setup scans for secrets at every commit and in CI,
with the same scanner and the same config.

| Piece | File to copy | What it does |
| ----- | ------------ | ------------ |
| Scanner config | `.agents/setup/gitleaks.toml` | gitleaks' built-in rules, plus your own token formats and fixture paths |
| Secret scan | `.agents/shared/secret-scan.sh` | Runs gitleaks and prints `file:line rule` for each finding, never the value |
| Pre-commit hook | `.agents/setup/githooks/pre-commit` | Scans staged files before each commit, then lints them |
| Lint guard | `.agents/shared/lint-guard.sh` | Fails when an agent adds a `gitleaks:allow` comment or edits the scanner config |

The scanner is [gitleaks](https://github.com/gitleaks/gitleaks). It runs
offline, needs no account, and ships as one binary. Tested with v8.30.

## 1. Install gitleaks

```sh
brew install gitleaks
```

On Linux, download a release binary from the gitleaks releases page, or run
`go install github.com/zricethezav/gitleaks/v8@v8.30.1`. Check that it runs
from the same shell your agent uses:

```sh
gitleaks version
```

Without gitleaks, `secret-scan.sh` fails and the pre-commit hook blocks every
commit. That's on purpose: a scan that silently skips looks the same as a
clean one.

## 2. Add the config

Copy `.agents/setup/gitleaks.toml` to the project root as `.gitleaks.toml` and fill
in its `TAILOR` comments:

- Add a rule for each token format your company issues, so the scanner knows
  them.
- List folders that hold fake values on purpose, such as test fixtures. Keep
  the list short: every path there is a place a real secret can hide.

Then scan the whole history once:

```sh
gitleaks git --redact --no-banner -v .
```

`--redact` hides the values in the output. For each finding, treat the secret
as leaked (see "When the scanner finds a secret") or, if it's a fake value,
move it under a fixture path.

## 3. Fill in the command in AGENTS.md

```markdown
- Scan secrets: `.agents/shared/secret-scan.sh`
```

The shared guardrails tell every agent to run it before finishing, and to
stop and report any finding by file and line. With no argument it scans
uncommitted changes, including new files. With a base branch, such as
`.agents/shared/secret-scan.sh main`, it also scans every commit on the
branch, so a secret that was added and then deleted still shows up.

## 4. Install the pre-commit hook

If you followed `.agents/setup/lint.md`, the hook is already installed: copy the new
`.agents/setup/githooks/pre-commit` over `.githooks/pre-commit`. Otherwise:

```sh
mkdir -p .githooks
cp .agents/setup/githooks/pre-commit .githooks/
git config core.hooksPath .githooks
```

The hook also runs the linter. If you don't lint yet, set `PATTERN` to a
pattern that matches no files.

## 5. Run the same scan in CI

The hook only runs where it's installed, and anyone can skip it. CI scans
every pull request. For GitHub Actions:

```yaml
name: secrets
on: pull_request
jobs:
  secrets:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
        with:
          fetch-depth: 0
      - name: Install gitleaks
        run: |
          curl -sSfL -o gitleaks.tar.gz https://github.com/gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_linux_x64.tar.gz
          tar -xzf gitleaks.tar.gz gitleaks
          sudo mv gitleaks /usr/local/bin/
      - run: .agents/shared/secret-scan.sh origin/${{ github.base_ref }}
```

Pin the gitleaks version, so a new release with new rules doesn't fail every
open pull request. Unlike the lint guard, this step blocks: there's no such
thing as an approved leak.

## Optional: audit dependencies

Agents add packages freely, and a misspelled name can install malware. A
dependency audit checks each package against known vulnerabilities. For
Python, `pip install pip-audit`, then set this in `AGENTS.md`:

```markdown
- Audit dependencies: `pip-audit -r requirements.txt`
```

For several languages at once, [osv-scanner](https://github.com/google/osv-scanner)
(`brew install osv-scanner`, then `osv-scanner scan source -r .`) does the
same. Both need network access to look up advisories. The Security-Agent runs
this command when it's set, and checks new package names by eye when it
isn't.

## Dependabot

`install.sh` runs `.agents/setup/dependabot.sh`, which writes two files.
Neither is ever overwritten.

- `.github/dependabot.yml`: one entry for each package ecosystem in the
  project root (npm, bun, pip, uv, Go, Cargo, Bundler, Composer, Maven,
  Gradle, Docker), plus `github-actions`. When the project already had this
  file, the script changes nothing and prints an `ADD BY HAND` block for
  each missing ecosystem. When the project gets its first package file after
  the install, install again: the script adds the new ecosystem to a file it
  wrote, and leaves the lines already there alone.
- `.github/workflows/dependabot-automerge.yml`: squash-merges a Dependabot
  pull request once the `ci` workflow passes on it, and deletes its branch.

What happens each week, Monday at 06:00:

| Pull request | When | Merged by |
| ------------ | ---- | --------- |
| Minor and patch updates, one per ecosystem | weekly | the workflow, when ci passes |
| Security fix, one per fix | as soon as an advisory has a fix | the workflow, when ci passes |
| Major updates, one per ecosystem | weekly | a person, after review |
| Lint tools (eslint, prettier, ruff, and similar) | weekly | a person, after approval |
| GitHub Actions | weekly | a person, after approval |

Why:

- **Grouped and weekly**: one batch a week, so fewer CI runs, merges to
  `main`, and deploys, and fewer conflicts with ticket branches.
- **Major updates in their own group**: one breaking major doesn't hold back
  the safe updates. They aren't merged automatically. A major version can
  break things the tests don't cover, and `main` may deploy to production.
- **Lint tools and GitHub Actions**: a lint tool change and a change under
  `.github/workflows/` are guarded, so the lint guard fails ci on them. They
  stay open until the person approves them (see "Approving guarded changes"
  in `.agents/setup/lint.md`).
- **A 7-day cooldown**: a version merges without a person, so it must have
  been out for a week first. A hijacked release is usually pulled within
  days. The cooldown doesn't delay security updates.
- **A workflow, not GitHub's auto-merge setting**: that setting needs branch
  protection that requires the ci check, which blocks agents pushing to
  `main`. The workflow needs no branch protection. It merges only pull
  requests by Dependabot, and `--match-head-commit` merges only the commit
  ci tested.

Tailor:

- `timezone` in `.github/dependabot.yml`: the team's, such as
  `America/Chicago`.
- `workflows: [ci]` in the auto-merge workflow must match the `name:` of the
  project's CI workflow, which must run on `pull_request`. The script prints
  a `TAILOR` line when `.github/workflows/ci.yml` has another name.
- To review every update by hand, delete the auto-merge workflow.

Known limits:

- CI is the only check before a minor or patch update reaches `main`.
- A merge by the workflow starts no ci run on `main`: GitHub doesn't start
  workflows from its own token. The pull request's own run is the check.
- The workflow runs only from the default branch.
- Dependabot pull requests can't read the repository's Actions secrets. If
  a ci step needs one, add it under **Settings**, then **Secrets and
  variables**, then **Dependabot** too.

### Settings the person turns on

Agents never change repository settings. Version updates need no setting:
they start once `dependabot.yml` is on the default branch. For alerts and
security fixes, the person opens
`https://github.com/<owner>/<repo>/settings/security_analysis` (**Settings**,
then **Advanced Security**, called **Code security and analysis** on older
pages) and sets:

1. **Dependabot alerts**: Enable.
2. **Dependabot security updates**: Enable.
3. **Dependabot malware alerts**, if listed: Enable.
4. **Grouped security updates**, if listed: leave off, so a fix that breaks
   ci doesn't hold back the others.
5. **Automatic dependency submission**, if listed: leave off, unless the
   project builds with Maven or Gradle.

## When the scanner finds a secret

1. **Rotate it first.** Revoke the key where it was issued and make a new
   one. Once a secret is in a commit, assume it's leaked, even on a private
   branch.
2. Move the new value to an environment variable or your secret manager, and
   read it from there in code.
3. Deleting the line doesn't remove it from history. Rewriting history is a
   person's job, and only worth it after rotating.

Agents never do any of this. They report the file and line and stop. They
never copy, move, or print the value, even to "fix" it.

If it's a false positive, a person decides how to allow it: a fixture path in
`.gitleaks.toml`, or a `# gitleaks:allow` comment on the line. The lint
guard blocks both for agents, so commit it with an approval file (see
"Approving guarded changes" in `.agents/setup/lint.md`).

## What this doesn't catch

gitleaks matches known token formats and long random-looking strings. It
misses short passwords, secrets split across lines, and secrets built at run
time. It also can't tell whether a key is live. The Security-Agent
(`.agents/skills/security-agent/SKILL.md`) reviews what it misses on each branch.
