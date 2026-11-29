#!/usr/bin/env bash
# Proves setup/check-env.sh and setup/pull-secrets.sh catch a bad setup and
# never print a secret. Runs them against a fake HTTP server on localhost and
# a fake bws CLI. Needs bash, curl, and python3. No internet.
# Usage: tests/env-probe.sh
# It works in a temporary folder and changes nothing in this repo.

set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
server_pid=""
cleanup() {
  [ -n "$server_pid" ] && kill "$server_pid" 2> /dev/null
  rm -rf "$tmp"
}
trap cleanup EXIT

fail=0
say_fail() { echo "FAIL: $*"; fail=1; }
ok() { echo "ok: $*"; }

# Fake values. None of them may ever appear in any output.
BW_SECRET='bwFakeClientSecret7Q2'
BW_KEY='bwFakeEncKey9Z1'
STRIPE_GOOD='fakeStripeGood4K8'
STRIPE_PUB='fakeStripePub5M2'
SUPA_KEY='fakeSupabaseAnon6P3'
SENTRY_TOKEN='fakeSentry8R4'
SENTRY_DSN='https://fakeDsnPub3T7@o1.ingest.example.invalid/2'
POSTHOG_KEY='fakePosthog2W5'
RESEND_GOOD='fakeResendGood1X6'
R2_ID='fakeR2KeyId4Y9'
R2_SECRET='fakeR2Secret0V3'
VERCEL_GOOD='fakeVercelToken3N8'
ACCESS='fakeBwAccess5L1'
VAULT_VALUE='fakeVaultValue2H7'
ALL_FAKES="$BW_SECRET $BW_KEY $STRIPE_GOOD $STRIPE_PUB $SUPA_KEY $SENTRY_TOKEN fakeDsnPub3T7 $POSTHOG_KEY $RESEND_GOOD $R2_ID $R2_SECRET $VERCEL_GOOD $ACCESS $VAULT_VALUE fakeBadKey9 fakeEncrypted"

# --- Fake server -----------------------------------------------------------
cat > "$tmp/server.py" << 'PY'
import json, sys, urllib.parse
from http.server import BaseHTTPRequestHandler, HTTPServer

F = dict(a.split("=", 1) for a in sys.argv[2:])

def secret(i):
    return {"id": "s%d" % i, "organizationId": "org-good", "key": "2.fakeEncrypted|" + F["VAULT"],
            "projects": [{"id": "p1", "name": "dev"}], "read": True, "write": False}

def env(key, target):
    return {"key": key, "target": target, "type": "encrypted", "value": "fakeEncrypted" + F["VAULT"],
            "contentHint": {"type": "x", "key": "NOT_A_VARIABLE"}, "id": "e-" + key}

class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def bearer(self):
        return self.headers.get("Authorization", "").replace("Bearer ", "", 1)

    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0"))
        form = urllib.parse.parse_qs(self.rfile.read(n).decode())
        if self.path == "/bw-identity/connect/token":
            if form.get("client_secret") == [F["BW_SECRET"]] and form.get("scope") == ["api.secrets"]:
                return self.send(200, {"access_token": F["ACCESS"], "expires_in": 3600, "token_type": "Bearer"})
            return self.send(400, {"error": "invalid_client"})
        self.send(404, {})

    def do_GET(self):
        p = urllib.parse.urlparse(self.path)
        parts = p.path.strip("/").split("/")
        if p.path.startswith("/bw-api/organizations/"):
            if self.bearer() != F["ACCESS"]:
                return self.send(401, {})
            if parts[2] == "org-empty":
                return self.send(200, {"secrets": [], "projects": []})
            return self.send(200, {"secrets": [secret(1), secret(2)], "projects": [{"id": "p1", "name": "dev"}]})
        if p.path == "/stripe/v1/customers":
            return self.send(200 if self.bearer() == F["STRIPE"] else 401, {"object": "list", "data": []})
        if p.path == "/supabase/auth/v1/settings":
            return self.send(200 if self.headers.get("apikey") == F["SUPA"] else 401, {})
        if p.path.startswith("/sentry/api/0/organizations/fake-org/"):
            return self.send(200 if self.bearer() == F["SENTRY"] else 401, [])
        if p.path.startswith("/posthog"):
            return self.send(200, {})
        if p.path == "/resend/domains":
            if self.bearer() == F["RESEND"]:
                return self.send(401, {"name": "restricted_api_key", "message": "This API key is restricted to only send emails"})
            return self.send(401, {"name": "validation_error", "message": "API key is invalid"})
        if p.path == "/r2/fake-bucket":
            auth = self.headers.get("Authorization", "")
            ok = auth.startswith("AWS4-HMAC-SHA256 Credential=" + F["R2_ID"] + "/")
            return self.send(200 if ok else 403, {})
        if p.path.startswith("/vercel/v10/projects/"):
            if self.bearer() != F["VERCEL"]:
                return self.send(403, {"error": {"code": "forbidden"}})
            envs = [env("NEXT_PUBLIC_SUPABASE_URL", ["preview"]), env("NEXT_PUBLIC_SUPABASE_ANON_KEY", ["preview"]),
                    env("STRIPE_SECRET_KEY", ["preview"]), env("NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY", "preview")]
            if parts[3] != "prj_missing":
                envs.append(env("RESEND_API_KEY", ["preview"]))
            if parts[3] == "prj_wrong":
                envs[2] = env("STRIPE_SECRET_KEY", ["preview", "production"])
            return self.send(200, {"envs": envs})
        self.send(404, {})

s = HTTPServer(("127.0.0.1", 0), H)
open(sys.argv[1], "w").write(str(s.server_address[1]))
s.serve_forever()
PY

python3 "$tmp/server.py" "$tmp/port" BW_SECRET="$BW_SECRET" ACCESS="$ACCESS" VAULT="$VAULT_VALUE" \
  STRIPE="$STRIPE_GOOD" SUPA="$SUPA_KEY" SENTRY="$SENTRY_TOKEN" RESEND="$RESEND_GOOD" R2_ID="$R2_ID" \
  VERCEL="$VERCEL_GOOD" &
server_pid=$!
for _ in $(seq 1 50); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || { echo "FAIL: the fake server didn't start."; exit 1; }
port="$(cat "$tmp/port")"
base="http://127.0.0.1:$port"
# A port with nothing listening, for the unreachable case.
dead="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"

# --- A project with the templates copied in, as accounts.md says ------------
project="$tmp/project"
mkdir -p "$project/dev"
cp "$root/setup/check-env.sh" "$root/setup/pull-secrets.sh" "$project/dev/"
git -C "$project" init -q
echo ".env.local" > "$project/.gitignore"

write_env_file() {
  cat > "$project/.env.local" << EOF
STRIPE_SECRET_KEY=$STRIPE_GOOD
NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY="$STRIPE_PUB"
NEXT_PUBLIC_SUPABASE_URL=$base/supabase
NEXT_PUBLIC_SUPABASE_ANON_KEY='$SUPA_KEY'
NEXT_PUBLIC_SENTRY_DSN=$SENTRY_DSN
SENTRY_AUTH_TOKEN=$SENTRY_TOKEN
SENTRY_ORG=fake-org
NEXT_PUBLIC_POSTHOG_KEY=$POSTHOG_KEY
NEXT_PUBLIC_POSTHOG_HOST=$base/posthog
RESEND_API_KEY=$RESEND_GOOD
R2_ACCOUNT_ID=fake-account
R2_ACCESS_KEY_ID=$R2_ID
R2_SECRET_ACCESS_KEY=$R2_SECRET
R2_BUCKET=fake-bucket
EOF
}

outputs="$tmp/all-output"
: > "$outputs"

# run_check <name> [VAR=value ...] -- [vendor ...] ; sets $out and $rc
run_check() {
  local name="$1"; shift
  local envs=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ "${1:-}" = "--" ] && shift
  out="$(cd "$project" && env BWS_ACCESS_TOKEN="0.fake-id.$BW_SECRET:$BW_KEY" BWS_ORGANIZATION_ID=org-good \
          BWS_IDENTITY_URL="$base/bw-identity" BWS_API_URL="$base/bw-api" \
          STRIPE_API_BASE="$base/stripe" SENTRY_API_BASE="$base/sentry" RESEND_API_BASE="$base/resend" \
          VERCEL_API_BASE="$base/vercel" R2_ENDPOINT="$base/r2" \
          VERCEL_TOKEN="$VERCEL_GOOD" VERCEL_PROJECT_ID=prj_good \
          "${envs[@]+"${envs[@]}"}" dev/check-env.sh "$@" 2>&1)"
  rc=$?
  { echo "### run: $name"; echo "$out"; } >> "$outputs"
}

show() { echo "$out" | sed 's/^/  | /'; }

# 1. A good setup passes.
write_env_file
run_check good --
if [ "$rc" -eq 0 ] && echo "$out" | grep -q '^check-env: PASS$' \
   && [ "$(echo "$out" | grep -c '^OK ')" -eq 8 ]; then
  ok "a good setup passes, with all 8 probes OK"
else
  say_fail "a good setup should pass with 8 probes OK (exit $rc):"; show
fi
echo "$out" | grep -q '^SET  *STRIPE_SECRET_KEY$' \
  && ok "variables that are set are listed by name" \
  || say_fail "check-env should list STRIPE_SECRET_KEY as SET."

# 2. A rejected key fails.
run_check rejected STRIPE_SECRET_KEY=fakeBadKey9 -- stripe
if [ "$rc" -ne 0 ] && echo "$out" | grep -q '^REJECTED  *stripe:'; then
  ok "a rejected Stripe key fails"
else
  say_fail "a rejected Stripe key should fail with REJECTED (exit $rc):"; show
fi
run_check rejected-resend RESEND_API_KEY=fakeBadKey9 -- resend
if [ "$rc" -ne 0 ] && echo "$out" | grep -q '^REJECTED  *resend:'; then
  ok "a rejected Resend key fails, while a sending-only key passed in case 1"
else
  say_fail "an invalid Resend key should fail with REJECTED (exit $rc):"; show
fi
run_check rejected-bw BWS_ACCESS_TOKEN="0.fake-id.fakeBadKey9:$BW_KEY" -- bitwarden
if [ "$rc" -ne 0 ] && echo "$out" | grep -q '^REJECTED  *bitwarden:'; then
  ok "a rejected secrets-manager token fails"
else
  say_fail "a rejected Bitwarden token should fail with REJECTED (exit $rc):"; show
fi

# 3. A missing variable fails.
grep -v '^RESEND_API_KEY=' "$project/.env.local" > "$tmp/env" && mv "$tmp/env" "$project/.env.local"
run_check missing --
if [ "$rc" -ne 0 ] && echo "$out" | grep -q '^MISSING  *RESEND_API_KEY (resend)$'; then
  ok "a missing variable fails"
else
  say_fail "a missing RESEND_API_KEY should fail with MISSING (exit $rc):"; show
fi
write_env_file

# 4. Zero secrets fails.
run_check zero BWS_ORGANIZATION_ID=org-empty -- bitwarden
if [ "$rc" -ne 0 ] && echo "$out" | grep -q 'sees 0 secrets'; then
  ok "a secrets manager that returns 0 secrets fails"
else
  say_fail "0 secrets should fail (exit $rc):"; show
fi

# 5. Vercel Preview variables must match the list.
run_check vercel-missing VERCEL_PROJECT_ID=prj_missing -- vercel
if [ "$rc" -ne 0 ] && echo "$out" | grep -q '^MISSING  *vercel: RESEND_API_KEY'; then
  ok "a variable missing from Vercel Preview fails"
else
  say_fail "RESEND_API_KEY missing from Vercel should fail (exit $rc):"; show
fi
run_check vercel-wrong VERCEL_PROJECT_ID=prj_wrong -- vercel
if [ "$rc" -ne 0 ] && echo "$out" | grep -q 'STRIPE_SECRET_KEY is set for preview,production, wanted preview'; then
  ok "a Vercel variable with the wrong targets fails"
else
  say_fail "STRIPE_SECRET_KEY on production too should fail (exit $rc):"; show
fi
echo "$out" | grep -q 'NOT_A_VARIABLE' \
  && say_fail "a nested \"key\" field was read as a Vercel variable name." \
  || ok "only top-level Vercel variable names are read"

# 6. A blocked host is reported as unreachable.
run_check unreachable STRIPE_API_BASE="http://127.0.0.1:$dead" -- stripe
if [ "$rc" -ne 0 ] && echo "$out" | grep -q '^UNREACHABLE stripe: no answer from 127.0.0.1'; then
  ok "an unreachable host fails and names the host"
else
  say_fail "an unreachable Stripe host should fail with UNREACHABLE (exit $rc):"; show
fi

# --- pull-secrets ----------------------------------------------------------
mkdir -p "$tmp/bin"
cat > "$tmp/bin/bws" << EOF
#!/usr/bin/env bash
case "\${FAKE_BWS:-good}" in
  good)
    echo "STRIPE_SECRET_KEY=\"$VAULT_VALUE\""
    echo "RESEND_API_KEY=\"$VAULT_VALUE-2\""
    echo "# 1-BAD-NAME=\"$VAULT_VALUE-3\"" ;;
  zero) : ;;
  fail) echo "error: token $VAULT_VALUE rejected" >&2; exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/bws"

run_pull() {
  local name="$1"; shift
  [ "${KEEP_ENV:-}" = 1 ] || rm -f "$project/.env.local"
  out="$(cd "$project" && env BWS_ACCESS_TOKEN="0.fake-id.$BW_SECRET:$BW_KEY" BWS_BIN="$tmp/bin/bws" "$@" dev/pull-secrets.sh 2>&1)"
  rc=$?
  { echo "### run: $name"; echo "$out"; } >> "$outputs"
}

run_pull pull-good
mode="$(ls -l "$project/.env.local" 2> /dev/null | cut -c1-10)"
if [ "$rc" -eq 0 ] && [ "$(grep -c '^[A-Z_]*=' "$project/.env.local" 2> /dev/null)" = 2 ] && [ "$mode" = "-rw-------" ] \
   && echo "$out" | grep -q '^  STRIPE_SECRET_KEY$'; then
  ok "pull-secrets writes .env.local (2 variables, mode 600) and lists names"
else
  say_fail "pull-secrets should write 2 variables with mode 600 (exit $rc, mode $mode):"; show
fi

# Run again with nothing new: the file must not be touched, because a dev
# server that watches .env.local reloads on every write.
env_file="$project/.env.local"
touch -t 200001010000 "$env_file" "$tmp/old-stamp"
inode1="$(ls -i "$env_file" | awk '{print $1}')"
KEEP_ENV=1 run_pull pull-again
inode2="$(ls -i "$env_file" | awk '{print $1}')"
if [ "$rc" -eq 0 ] && [ "$inode1" = "$inode2" ] && [ -z "$(find "$env_file" -newer "$tmp/old-stamp")" ]; then
  ok "pull-secrets leaves .env.local untouched when nothing changed"
else
  say_fail "pull-secrets rewrote .env.local with the same content (exit $rc, inode $inode1 -> $inode2):"; show
fi

# Local lines stay, in place. An outside line that sets a managed name is
# dropped, so each name is set once.
{ echo "BEFORE=1"; cat "$env_file"; echo "OTHER=keep"; echo "STRIPE_SECRET_KEY=old-local"; } > "$env_file.x"
mv "$env_file.x" "$env_file"
KEEP_ENV=1 run_pull pull-local
names_in_order="$(grep -oE '^[A-Z_]+=' "$env_file" | tr -d '=' | tr '\n' ' ')"
if [ "$rc" -eq 0 ] && [ "$names_in_order" = "BEFORE STRIPE_SECRET_KEY RESEND_API_KEY OTHER " ] \
   && ! grep -q 'old-local' "$env_file"; then
  ok "pull-secrets keeps local lines in place and replaces only its block"
else
  say_fail "pull-secrets should keep BEFORE and OTHER, replace its block in place, and drop the old STRIPE_SECRET_KEY (got: $names_in_order):"; show
fi

run_pull pull-zero FAKE_BWS=zero
if [ "$rc" -ne 0 ] && echo "$out" | grep -q '0 secrets' && [ ! -f "$project/.env.local" ]; then
  ok "pull-secrets fails on 0 secrets and writes no file"
else
  say_fail "pull-secrets should fail on 0 secrets (exit $rc):"; show
fi
run_pull pull-fail FAKE_BWS=fail
if [ "$rc" -ne 0 ] && [ ! -f "$project/.env.local" ]; then
  ok "pull-secrets fails when bws fails"
else
  say_fail "pull-secrets should fail when bws fails (exit $rc):"; show
fi
run_pull pull-no-token BWS_ACCESS_TOKEN=
[ "$rc" -ne 0 ] && ok "pull-secrets fails without BWS_ACCESS_TOKEN" \
  || say_fail "pull-secrets should fail without BWS_ACCESS_TOKEN."

# --- No value in any output ------------------------------------------------
leaks=0
for v in $ALL_FAKES; do
  if grep -qF -- "$v" "$outputs"; then
    say_fail "a secret value appeared in the output: $(grep -nF -- "$v" "$outputs" | head -1 | cut -d: -f1 | sed 's/^/line /')"
    leaks=1
  fi
done
[ "$leaks" -eq 0 ] && ok "no secret value appears in any output ($(grep -c "^### run: " "$outputs") runs checked)"

[ "$fail" -eq 0 ] && echo "PASS: env probes" || echo "FAIL: env probes"
exit "$fail"
