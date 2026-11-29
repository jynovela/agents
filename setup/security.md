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

`install.sh` writes `.github/dependabot.yml` with
`.agents/setup/dependabot.sh`. It finds each package ecosystem in the project
root (npm, bun, pip, uv, Go, Cargo, Bundler, Composer, Maven, Gradle,
Docker) and always adds `github-actions`. It never overwrites a file the
project already had: it prints an `ADD BY HAND` block for each missing
ecosystem instead. Run it again after the project gets its first package
file, or install again: it adds the new ecosystem to a file it wrote.

What the file asks for:

- **Security updates** open as soon as an advisory has a fix, whatever the
  schedule, one pull request per ecosystem.
- **Version updates** stay quiet, so they don't fill the ticket pipeline
  with merges and conflicts: once a month, at most 2 open per ecosystem,
  minor and patch updates in one pull request, and a version only after it
  has been out for 7 days. Major updates come one at a time.
- **Lint tools** (eslint, prettier, ruff, and similar) come in their own
  pull request. A lint tool change is a guarded change, so the lint guard
  fails on it in CI until the person approves it (see "Approving guarded
  changes" in `.agents/setup/lint.md`). Updates to `github-actions` touch
  `.github/workflows/`, which is guarded too. The other pull requests pass
  the guards.

To turn version updates off and keep security updates, set
`open-pull-requests-limit: 0` in an entry.

The file alone does nothing until the repository has Dependabot alerts and
security updates turned on. Those are repository settings. Agents never
change them: the person does, once per repository, in the project folder:

```sh
gh api -X PUT "repos/{owner}/{repo}/vulnerability-alerts"
gh api -X PUT "repos/{owner}/{repo}/automated-security-fixes"
```

`gh` fills in `{owner}` and `{repo}` from the folder's GitHub remote. Without
`gh`, open `https://github.com/<owner>/<repo>/settings/security_analysis`
and turn on **Dependabot alerts** and **Dependabot security updates**.

Dependabot pull requests can't read the repository's Actions secrets. If a
CI step needs one, it fails on those pull requests: add the secret under
**Settings**, then **Secrets and variables**, then **Dependabot** too.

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
