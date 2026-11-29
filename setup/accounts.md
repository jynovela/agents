# Set up accounts and keys

This guide is for the project owner. It needs no terminal. You click through
vendor websites, and an agent checks each step right after you finish it.

Each vendor section gives:

- the exact names to type,
- the choice on each screen, and why it is the safe default,
- where each value goes,
- a paste box to fill in, and
- the check the agent runs when you say "done".

The vendors are examples. Skip any section your project doesn't use, and
delete its lines from the tables at the top of `dev/check-env.sh`.

Screens change. A label marked "(check: screen label not verified)" could not
be confirmed against the vendor's current site. If a screen looks different,
pick the option closest to the one named here, and tell the agent what you
saw.

## Project names

Fill this in once. Every name below is built from it. Agents read it, so keep
it in this file.

| Name | Example | This project |
| ---- | ------- | ------------ |
| `<app>`: short name, lowercase, dashes only | `acme-web` | |
| `<owner>/<repo>`: the GitHub repository | `acme/acme-web` | |
| `<domain>`: the domain the app will use | `acme.com` | |
| `<mail-domain>`: the domain email is sent from | `mail.acme.com` | |
| `<region>`: where your users are | `US` or `EU` | |

## What only the owner does

Agents can't do these, because each needs your login. Do them in this order.

1. Create the GitHub repository and connect the Claude GitHub app.
2. Set up Bitwarden Secrets Manager: three projects, one machine account, one
   access token with a renewal reminder.
3. Set up the cloud agent environment: allowed hosts and the two `BWS_`
   variables.
4. Stripe sandbox: a restricted key and the publishable key.
5. Vercel: import the repository, then add Preview-only variables.
6. Hosted Supabase preview project, with its GitHub integration.
7. Sentry, PostHog, Resend (with DNS), and Cloudflare R2, if the project uses
   them.
8. Decide the production branch before you attach a custom domain (see
   Vercel, "Production branch").
9. Approve guarded changes. How you approve is being decided: see
   `.agents/setup/lint.md`, section on approving guarded changes.

## How each check works

After each vendor step, tell the agent, for example: "Stripe is done. Run the
Stripe check." The agent runs:

```sh
dev/pull-secrets.sh
dev/check-env.sh stripe
```

`dev/pull-secrets.sh` copies the dev secrets into `.env.local`, inside a
block marked `# >>> pull-secrets`. Local values you add outside the block
stay. It writes the file only when something changed, so it is safe to run
from a reset script while the dev server runs.
`dev/check-env.sh` then calls the vendor once and prints one line:

| Line | Meaning | What to do |
| ---- | ------- | ---------- |
| `OK` | The key works. | Go to the next step. |
| `MISSING NAME` | No secret with that name. | Check the secret's name in Bitwarden, letter by letter. |
| `REJECTED` | The vendor refused the key. | Copy the key again, or make a new one. |
| `UNREACHABLE` | The cloud environment blocks the host. | Add the host it names to the allowed hosts. |
| `FAIL` | Something else. The line says what. | Send the line to the agent. |

Both scripts print names, never values. The agent never opens `.env.local`.

To set the scripts up, the agent copies them once from `.agents/setup/`:

```sh
mkdir -p dev
cp .agents/setup/check-env.sh .agents/setup/pull-secrets.sh dev/
chmod +x dev/check-env.sh dev/pull-secrets.sh
grep -qx '.env.local' .gitignore || echo '.env.local' >> .gitignore
```

Then it edits the TAILOR tables at the top of `dev/check-env.sh` to list only
this project's vendors and variable names.

## Where values go

Only two values go in the cloud environment. Everything else lives in
Bitwarden Secrets Manager.

| Value | Where it goes | Who reads it |
| ----- | ------------- | ------------ |
| `BWS_ACCESS_TOKEN`, `BWS_ORGANIZATION_ID` | Cloud environment variables | The agent's scripts |
| Keys agents use in development | Bitwarden project `<app>-dev` | Agents, through `dev/pull-secrets.sh` |
| Keys for preview deployments | Bitwarden project `<app>-preview`, then Vercel Preview | You. Vercel reads its own copy |
| Passwords and recovery codes | Bitwarden project `<app>-backups` | You only |

Never paste a real key into a chat, a ticket, a file in the repository, or
this guide. Paste boxes below show placeholders only.

## 1. GitHub repository and the Claude GitHub app

Names to use: repository `<repo>` under `<owner>`.

1. Open github.com/new.
2. **Owner**: `<owner>`. **Repository name**: `<repo>`.
3. Choose **Private**. Why: agent logs and tickets end up in it.
4. Turn on **Add README**. Why: this creates the `main` branch, so the
   install doesn't stop on an empty repository. (check: screen label not
   verified)
5. Select **Create repository**.
6. Install the Claude GitHub app for this repository only: open
   github.com/apps/claude, select **Configure** or **Install**, choose
   **Only select repositories**, and pick `<repo>`. Why: the app then can't
   touch your other repositories. (check: screen label not verified)

Where values go: nothing to save. There is no key in this step.

Check: tell the agent "GitHub is done." It runs `git ls-remote origin` in a
cloud session and expects a line ending in `refs/heads/main`.

## 2. Bitwarden Secrets Manager

Names to use:

| Thing | Name |
| ----- | ---- |
| Projects | `<app>-dev`, `<app>-preview`, `<app>-backups` |
| Machine account | `<app>-agents` |
| Access token | `<app>-cloud-env` |

Why three projects: agents can read `<app>-dev` and nothing else. If an agent
leaks a key, it is a development key. Preview keys and recovery codes stay
out of its reach.

1. Sign in at vault.bitwarden.com (US) or vault.bitwarden.eu (EU). Use the
   region from the names table, and keep it: the two regions don't share
   data.
2. Open the product switcher and choose **Secrets Manager**. If your
   organization doesn't have it, turn it on in the organization's billing or
   plans page. A free plan exists. (check: screen label not verified)
3. Select **New**, then **Project**. Name it `<app>-dev`. Save. Do the same
   for `<app>-preview` and `<app>-backups`.
4. Select **New**, then **Machine account**. In **Machine account name**,
   type `<app>-agents`. Select **Save**.
5. Open `<app>-agents`, then the **Projects** tab. Add `<app>-dev` and choose
   **Can read**. Select **Add**. Don't add the other two projects. Why: read
   only, so an agent can't change or delete a secret.
6. Open the **Access tokens** tab. Select **Create access token**. Name it
   `<app>-cloud-env`. For the expiry, choose 90 days. (check: screen label not
   verified) Why: a leaked token stops working on its own.
7. Copy the token now. It is shown only once. Put it straight into the cloud
   environment (step 3 of this guide) as `BWS_ACCESS_TOKEN`.
8. Put a reminder in your calendar 7 days before the token expires. To
   renew: create a new token on the same tab, replace `BWS_ACCESS_TOKEN` in
   the cloud environment, then delete the old token.
9. Find the organization ID. It is the long ID in the browser address while
   you are in Secrets Manager, after `/sm/`. (check: screen label not
   verified) It isn't a secret.

How to add a secret, for every vendor below: select **New**, then
**Secret**. **Name** is the exact variable name, such as `STRIPE_SECRET_KEY`:
capital letters, digits, and underscores only. **Value** is the key.
**Project** is the one the vendor section names. Save.

Paste box, for the cloud environment (step 3):

```text
BWS_ACCESS_TOKEN=<paste the access token here>
BWS_ORGANIZATION_ID=<paste the organization ID here>
```

Check: the agent runs `dev/check-env.sh bitwarden`. Expect
`OK bitwarden (N secrets readable)`. "0 secrets" means step 5 was missed, or
`<app>-dev` has no secrets yet: add one test secret named `CHECK_SECRETS`.

## 3. Cloud agent environment

This is the Claude Code cloud environment that agent sessions run in.

1. Open claude.ai/code. Under the message box, select the environment
   selector (the first control in the row).
2. Select **New environment**. To change an existing one, hover over its row
   and select the settings icon.
3. **Name**: `<app>`.
4. **Network access**: choose **Custom**. Why: the default list blocks every
   vendor API.
5. Turn on **Also include default list of common package managers**. Why:
   installs from npm, PyPI, GitHub, and Docker Hub keep working.
6. In **Allowed domains**, paste the hosts of the vendors you use, one per
   line. A leading `*.` matches every subdomain:

   | Vendor | Hosts |
   | ------ | ----- |
   | Bitwarden (US) | `api.bitwarden.com`, `identity.bitwarden.com` |
   | Bitwarden (EU) | `api.bitwarden.eu`, `identity.bitwarden.eu` |
   | Stripe | `api.stripe.com` |
   | Supabase | `api.supabase.com`, `*.supabase.co` |
   | Vercel | `api.vercel.com` |
   | Sentry | `sentry.io`, `*.sentry.io` |
   | PostHog | `us.i.posthog.com`, `us-assets.i.posthog.com` (EU: `eu.i.posthog.com`, `eu-assets.i.posthog.com`) |
   | Resend | `api.resend.com` |
   | Cloudflare R2 | `*.r2.cloudflarestorage.com` |
   | Playwright browsers | `cdn.playwright.dev`, `playwright.download.prss.microsoft.com` (check: hosts not verified) |

   Type each host carefully. One wrong letter, such as `pi.bitwarden.com`,
   blocks the vendor, and the check reports it as `UNREACHABLE`.
7. **Environment variables**: paste the two `BWS_` lines from step 2. Add
   nothing else secret. Why: anyone who can use this environment can read
   these variables. Keep the environment personal, and never share it.
8. Two settings that aren't secret, only if the agent asks for them:
   - `SUPABASE_INTERNAL_IMAGE_REGISTRY=docker.io`, when local Supabase can't
     download its images.
   - `CHROMIUM_PATH=<path the agent gives you>`, when Playwright can't
     download its browser. The agent finds a browser already on the machine
     and points the Playwright config at it.
9. **Setup script**: leave it to the agent. It adds the line that installs
   the `bws` command, the Secrets Manager CLI, from its GitHub releases page.
10. Select **Add environment** or **Save changes**.

Don't use **Network secrets** for the Bitwarden token. Network secrets hide a
key inside requests, but `bws` must hold the token itself to unlock the
secrets.

Paste box:

```text
BWS_ACCESS_TOKEN=<paste the access token here>
BWS_ORGANIZATION_ID=<paste the organization ID here>
```

Check: start a new session in this environment and tell the agent "Run the
environment check." It runs `dev/check-env.sh bitwarden`, then
`dev/pull-secrets.sh`. Expect `OK`, then a list of names.

## 4. Stripe sandbox

Names to use: key `<app>-agents-dev`.

Use a sandbox only. Agents never get a live key.

1. Sign in at dashboard.stripe.com. Switch to a sandbox, or create one named
   `<app>-dev`. (check: screen label not verified)
2. Open **Developers**, then **API keys**.
3. Copy the **Publishable key**. It starts with `pk_test_`. It isn't secret,
   because browsers see it.
4. Select **Create restricted key**. If asked how you'll use it, choose
   building your own integration. (check: screen label not verified)
5. **Key name**: `<app>-agents-dev`.
6. Choose the preset **Full access, except sensitive operations**. (check:
   screen label not verified) Why: agents can build checkout, but can't move
   money out or read full card details. If there is no preset, set **Write**
   for Checkout Sessions, Customers, Prices, Products, and Payment Intents,
   and **None** for the rest.
7. Select **Create key**, and finish the verification.
8. Copy the key. It starts with `rk_test_`. You can't see it again.
9. In **Add a note**, type `Bitwarden <app>-dev`. Select **Done**.

Where values go: both in Bitwarden project `<app>-dev`.

```text
STRIPE_SECRET_KEY=<paste rk_test_ key here>
NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY=<paste pk_test_ key here>
```

For preview deployments, make a second restricted key named
`<app>-preview` the same way, and save both values in `<app>-preview`.

Check: the agent runs `dev/check-env.sh stripe`. Expect `OK stripe`.

## 5. Vercel

Names to use: project `<app>`.

1. Open vercel.com/new. Under **Import Git Repository**, connect GitHub. When
   GitHub asks, choose **Only select repositories** and pick `<repo>`.
2. Select **Import** next to `<repo>`.
3. **Project Name**: `<app>`. **Framework Preset**: keep what Vercel
   detected. **Root Directory**: `./`.
4. Leave **Environment Variables** empty on this screen. Why: variables added
   here apply to every environment, production included. You add them as
   Preview-only in step 8. (check: screen label not verified)
5. Select **Deploy**. The first build may fail for lack of variables. That's
   fine.
6. Add no integrations from the Vercel Marketplace. Why: an integration can
   add its own variables to production. Add no domain yet (see the next
   section).
7. Open **Settings**, then **Build and Deployment**. Set **Node.js Version**
   to the major version CI uses (the `node-version` in
   `.github/workflows/ci.yml`). Save.
8. Open **Settings**, then **Environment Variables**. For each name in the
   `VERCEL_VARS` table of `dev/check-env.sh`: type the name, paste the value
   from Bitwarden `<app>-preview`, tick **Preview** only, untick
   **Production** and **Development**, and save.

### Production branch: decide before a custom domain

Vercel deploys the production branch, `main` by default, to production.
Agents may commit to `main`. Together, that means an agent's commit reaches
production, which breaks "agents never push to production". Pick one before
you attach a custom domain:

- **A separate production branch.** In **Settings**, then **Environments**,
  then **Production**, set the branch to `production`. (check: screen label
  not verified) Agents work on `main`, which gets preview builds. You release
  by merging `main` into `production`.
- **Owner-merged releases.** Keep `main` as the production branch, protect it
  in GitHub so only you can merge, and have agents work on other branches.

Until you decide, add no custom domain, and keep production variables empty.
See `.agents/setup/build.md`, section 3.

Check: the names and targets of Preview variables.

- By eye: open **Settings**, then **Environment Variables**, and compare each
  row with the `VERCEL_VARS` table. Each must show Preview only.
- By the agent: a Vercel token can deploy to production, so agents don't
  keep one. To let the agent check once, create a token in **Account
  Settings**, then **Tokens**, named `<app>-check`, scoped to your team, with
  the shortest expiry (1 day). Give it to the agent for this one session as
  `VERCEL_TOKEN`, with `VERCEL_PROJECT_ID` from **Settings**, then
  **General**. The agent runs `dev/check-env.sh vercel` and expects
  `OK vercel (Preview variable names and targets match the list)`. Delete the
  token afterwards. (check: screen label not verified)

## 6. Supabase preview project

Names to use: project `<app>-preview`. Agents use a local Supabase in Docker
for development. Its URL and keys aren't secret: the agent writes them from
`supabase status` into `.env.development`, and adds that file to `ENV_FILES`
in `dev/check-env.sh`. This hosted project only serves preview deployments,
with fake data.

1. Sign in at supabase.com/dashboard. Select **New project**.
2. **Name**: `<app>-preview`. **Region**: closest to `<region>`. Select
   **Generate a password**, and save it in Bitwarden `<app>-backups` as
   `SUPABASE_PREVIEW_DB_PASSWORD`. Plan: Free.
3. Open **Project Settings**, then **API Keys**. Copy the project URL and the
   anon or publishable key. (check: screen label not verified) Don't copy the
   service role or secret key unless the app's server needs it.
4. Open **Project Settings**, then **Integrations**. Under **GitHub
   Integration**, select **Authorize GitHub**, then choose `<repo>`.
5. **Working directory**: the folder that holds the `supabase` folder. For a
   repository with `supabase/` at the top, type `.`. Why: Supabase looks for
   migrations in `<working directory>/supabase`.
6. **Deploy to production**: on. Why: this project then runs the
   migrations on `main`, so previews match the code. It holds only fake data.
7. **Automatic branching**: off. Why: it may need a paid plan, and one
   preview database is enough to start.
8. Select **Enable integration**.

Where values go: Bitwarden `<app>-preview`, then Vercel Preview (step 8 of
Vercel).

```text
NEXT_PUBLIC_SUPABASE_URL=<paste the project URL here>
NEXT_PUBLIC_SUPABASE_ANON_KEY=<paste the anon or publishable key here>
```

Check: the Vercel check above, then open the newest preview deployment. For
local Supabase, the agent runs `dev/check-env.sh supabase` after
`supabase start`.

## 7. Sentry

Names to use: project `<app>`, token `<app>-dev`.

1. Sign in at sentry.io. Create a project: pick the app's platform, name it
   `<app>`, and keep the default alert setting.
2. Copy the DSN from **Project Settings**, then **Client Keys (DSN)**. (check:
   screen label not verified) It isn't secret, because browsers see it.
3. Find the organization slug: the first part of your Sentry address, as in
   `<slug>.sentry.io`. It isn't secret.
4. Open **Settings**, then **Auth Tokens**, and create an organization token
   named `<app>-dev`. (check: screen label not verified) Copy it now.

Where values go: Bitwarden `<app>-dev`.

```text
NEXT_PUBLIC_SENTRY_DSN=<paste the DSN here>
SENTRY_ORG=<type the organization slug here>
SENTRY_AUTH_TOKEN=<paste the token here>
```

Check: the agent runs `dev/check-env.sh sentry`. Expect `OK sentry`.

## 8. PostHog

Names to use: project `<app> dev`. Why a separate project: test clicks never
mix with real users' data.

1. Sign in at us.posthog.com or eu.posthog.com, matching `<region>`.
2. Create a project named `<app> dev`.
3. Open **Project settings**. Copy the **Project API key**, which starts with
   `phc_`, and note the host. (check: screen label not verified) Neither is
   secret, because browsers see them.

Where values go: Bitwarden `<app>-dev`.

```text
NEXT_PUBLIC_POSTHOG_KEY=<paste phc_ key here>
NEXT_PUBLIC_POSTHOG_HOST=https://us.i.posthog.com
```

Check: the agent runs `dev/check-env.sh posthog`. It can only check that the
host answers, since the key is public.

## 9. Resend

Names to use: domain `<mail-domain>`, key `<app>-dev`.

1. Sign in at resend.com. Open **Domains**, then **Add Domain**.
2. Type `<mail-domain>`, such as `mail.<domain>`. Why a subdomain: a mistake
   in test email can't hurt the main domain's reputation. Pick the region
   nearest `<region>`.
3. Resend shows DNS records (MX and TXT). Add each one at the company that
   runs your domain's DNS, exactly as shown. This part can take a few hours.
4. Back in Resend, select **Verify DNS Records**. Wait for **Verified**.
   (check: screen label not verified)
5. Open **API Keys**, then **Create API Key**. **Name**: `<app>-dev`.
   **Permission**: **Sending access**. **Domain**: `<mail-domain>`. Why: the
   key can send email from this domain and do nothing else.
6. Copy the key. It starts with `re_`.

Where values go: Bitwarden `<app>-dev`. A second key named `<app>-preview`
goes in `<app>-preview` and Vercel Preview.

```text
RESEND_API_KEY=<paste re_ key here>
```

Check: the agent runs `dev/check-env.sh resend`. Expect `OK resend`. A
sending-only key counts as OK.

## 10. Cloudflare R2

Names to use: bucket `<app>-dev`, token `<app>-dev-agents`.

1. Sign in at dash.cloudflare.com. Open **R2 Object Storage**, then **Create
   bucket**. Name it `<app>-dev`. Keep the automatic location.
2. Copy the **Account ID** from the R2 overview page. It isn't secret.
3. Next to **API Tokens**, select **Manage**. Select **Create Account API
   token**.
4. Name it `<app>-dev-agents`. **Permissions**: **Object Read & Write**.
   Limit it to the bucket `<app>-dev`. Why: the token can't touch other
   buckets or change settings.
5. Select **Create Account API token**. Copy the **Access Key ID** and the
   **Secret Access Key**. The secret is shown only once.

Where values go: Bitwarden `<app>-dev`.

```text
R2_ACCOUNT_ID=<paste the account ID here>
R2_ACCESS_KEY_ID=<paste the access key ID here>
R2_SECRET_ACCESS_KEY=<paste the secret access key here>
R2_BUCKET=<app>-dev
```

Check: the agent runs `dev/check-env.sh r2`. Expect `OK r2`.

## When everything is done

Tell the agent: "Run the full environment check." It runs
`dev/pull-secrets.sh` and then `dev/check-env.sh` with no vendor name, and
sends you the result. Every line should say `SET`, `OK`, or `SKIP`, and the
last line `check-env: PASS`.
