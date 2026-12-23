#!/usr/bin/env bash
# Checks the project's keys and settings without ever printing a value.
# Copy it to dev/check-env.sh and fill in the TAILOR tables.
# See .agents/setup/accounts.md, which says when to run it.
#
# Usage:
#   dev/check-env.sh             Check every vendor in the tables
#   dev/check-env.sh stripe      Check one vendor, right after its setup step
#
# It prints variable NAMES, never values:
#   SET / MISSING        for each required variable
#   OK / REJECTED / UNREACHABLE / FAIL / SKIP   for each vendor probe
# Each probe calls one cheap read-only endpoint.
# Exit code 0 means every check passed.
#
# Needs only bash and curl. Every base URL can be changed with the variable
# named next to it, so tests can point the probes at a fake server.
set -uo pipefail
cd "$(dirname "$0")/.."

# <!-- TAILOR: the files to read values from, first one wins: the one
# dev/pull-secrets.sh writes, then any file of non-secret local settings, such
# as .env.development. Values are read, never printed. Variables already in
# the environment win over every file. -->
ENV_FILES="${ENV_FILES:-.env.local}"

# <!-- TAILOR: required variables, one "vendor NAME" per line. Delete the lines
# of vendors the project doesn't use. Use the names from accounts.md. -->
REQUIRED='
bitwarden BWS_ACCESS_TOKEN
bitwarden BWS_ORGANIZATION_ID
stripe STRIPE_SECRET_KEY
stripe NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY
supabase NEXT_PUBLIC_SUPABASE_URL
supabase NEXT_PUBLIC_SUPABASE_ANON_KEY
sentry NEXT_PUBLIC_SENTRY_DSN
sentry SENTRY_AUTH_TOKEN
sentry SENTRY_ORG
posthog NEXT_PUBLIC_POSTHOG_KEY
posthog NEXT_PUBLIC_POSTHOG_HOST
resend RESEND_API_KEY
r2 R2_ACCOUNT_ID
r2 R2_ACCESS_KEY_ID
r2 R2_SECRET_ACCESS_KEY
r2 R2_BUCKET
'

# <!-- TAILOR: one probe per vendor: "vendor|kind|key variable|URL|OK answers".
# kind: bearer (Authorization: Bearer), apikey (apikey header), sigv4 (S3 style,
# key variable is "ID_VAR:SECRET_VAR"), reach (only checks the host answers),
# bitwarden and vercel (built in, see below). {NAME} in a URL is replaced by
# that variable. OK answers: HTTP codes, or "code:text" when the body must also
# contain text. Any other 401 or 403 counts as a rejected key. -->
PROBES='
bitwarden|bitwarden|BWS_ACCESS_TOKEN|-|-
stripe|bearer|STRIPE_SECRET_KEY|{STRIPE_API_BASE}/v1/customers?limit=1|200
supabase|apikey|NEXT_PUBLIC_SUPABASE_ANON_KEY|{NEXT_PUBLIC_SUPABASE_URL}/auth/v1/settings|200
sentry|bearer|SENTRY_AUTH_TOKEN|{SENTRY_API_BASE}/api/0/organizations/{SENTRY_ORG}/releases/?per_page=1|200
posthog|reach|-|{NEXT_PUBLIC_POSTHOG_HOST}/|-
resend|bearer|RESEND_API_KEY|{RESEND_API_BASE}/domains|200 401:restricted_api_key
r2|sigv4|R2_ACCESS_KEY_ID:R2_SECRET_ACCESS_KEY|{R2_ENDPOINT}/{R2_BUCKET}?list-type=2&max-keys=1|200
vercel|vercel|VERCEL_TOKEN|-|-
'

# <!-- TAILOR: the variables Vercel's Preview environment must have, one
# "NAME targets" per line. Targets are comma-separated, in this order:
# development,preview,production. The vercel probe runs only when VERCEL_TOKEN
# and VERCEL_PROJECT_ID are set (see accounts.md, Vercel). -->
VERCEL_VARS='
NEXT_PUBLIC_SUPABASE_URL preview
NEXT_PUBLIC_SUPABASE_ANON_KEY preview
STRIPE_SECRET_KEY preview
NEXT_PUBLIC_STRIPE_PUBLISHABLE_KEY preview
RESEND_API_KEY preview
'

# Base URLs. Change them only for a fake server in tests, or for an EU region.
: "${BWS_IDENTITY_URL:=https://identity.bitwarden.com}"
: "${BWS_API_URL:=https://api.bitwarden.com}"
: "${STRIPE_API_BASE:=https://api.stripe.com}"
: "${SENTRY_API_BASE:=https://sentry.io}"
: "${RESEND_API_BASE:=https://api.resend.com}"
: "${VERCEL_API_BASE:=https://api.vercel.com}"
: "${R2_ENDPOINT:=https://{R2_ACCOUNT_ID}.r2.cloudflarestorage.com}"
export BWS_IDENTITY_URL BWS_API_URL STRIPE_API_BASE SENTRY_API_BASE RESEND_API_BASE VERCEL_API_BASE R2_ENDPOINT

problems=0
problem() { echo "$*"; problems=$((problems + 1)); }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

wanted() {
  # True when the vendor was asked for, or no vendor was named.
  [ "$#" -lt 2 ] && return 0
  local v="$1"; shift
  for a in "$@"; do [ "$a" = "$v" ] && return 0; done
  return 1
}

load_env_file() {
  # Sets each NAME=value from the file that isn't set yet. No code runs.
  [ -f "$1" ] || return 0
  local line name value
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#export }"
    case "$line" in ''|'#'*) continue ;; esac
    name="${line%%=*}"
    grep -Eq '^[A-Za-z_][A-Za-z0-9_]*$' <<< "$name" || continue
    [ -n "${!name:-}" ] && continue
    value="${line#*=}"
    case "$value" in
      \"*\") value="${value#\"}"; value="${value%\"}" ;;
      \'*\') value="${value#\'}"; value="${value%\'}" ;;
    esac
    printf -v "$name" '%s' "$value"
    export "${name?}"
  done < "$1"
}

fill() {
  # Replaces {NAME} with the value of NAME. A value may hold another {NAME}.
  local s="$1" name i=0
  while [ "$i" -lt 10 ] && grep -q '{[A-Za-z_][A-Za-z0-9_]*}' <<< "$s"; do
    name="$(echo "$s" | sed 's/.*{\([A-Za-z_][A-Za-z0-9_]*\)}.*/\1/')"
    s="${s//\{$name\}/${!name:-}}"
    i=$((i + 1))
  done
  printf '%s' "$s"
}

host_of() { echo "$1" | sed -E 's#^[a-z]+://##; s#[/?].*$##'; }

quote() {
  # Quotes a value for a curl config file.
  local v="$1"
  v="${v//\\/\\\\}"
  v="${v//\"/\\\"}"
  printf '"%s"' "$v"
}

call() {
  # call <config lines> <url> ; prints the HTTP code, keeps the body in $work/body.
  # Keys travel in the config on stdin, so they never show in the process list.
  local config="$1" url="$2" code
  code="$(printf '%s\n' "$config" | curl -s -K - -o "$work/body" -w '%{http_code}' \
            --connect-timeout 5 --max-time 15 "$url" 2>/dev/null)"
  [ -n "$code" ] || code=000
  echo "$code"
}

matches_ok() {
  # matches_ok <code> <ok list>
  local code="$1" want
  for want in $2; do
    case "$want" in
      *:*) [ "$code" = "${want%%:*}" ] && grep -qF "${want#*:}" "$work/body" && return 0 ;;
      *) [ "$code" = "$want" ] && return 0 ;;
    esac
  done
  return 1
}

report() {
  # report <vendor> <key var> <code> <url> <ok list>
  local vendor="$1" var="$2" code="$3" url="$4" ok="$5"
  if [ "$code" = 000 ]; then
    problem "UNREACHABLE $vendor: no answer from $(host_of "$url"). Add it to the allowed hosts."
  elif matches_ok "$code" "$ok"; then
    echo "OK          $vendor"
  elif [ "$code" = 401 ] || [ "$code" = 403 ]; then
    problem "REJECTED    $vendor: $var was refused (HTTP $code). Make a new key and paste it again."
  else
    problem "FAIL        $vendor: unexpected HTTP $code from $(host_of "$url")."
  fi
}

json_walk() {
  # json_walk count <field>  : number of objects in the top-level array <field>
  # json_walk vercel         : "NAME<tab>target" for each variable in "envs"
  # Prints names and counts only. Values are read and dropped.
  awk -v mode="$1" -v field="${2:-}" '
    { s = s $0 "\n" }
    END {
      n = length(s); d = 0; i = 1; count = 0
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == "\"") {
          str = ""; j = i + 1
          while (j <= n) {
            e = substr(s, j, 1)
            if (e == "\\") { str = str substr(s, j, 2); j += 2; continue }
            if (e == "\"") break
            str = str e; j++
          }
          i = j + 1
          k = i
          while (k <= n && substr(s, k, 1) ~ /[ \t\r\n]/) k++
          if (substr(s, k, 1) == ":") { key[d] = str; i = k + 1; continue }
          if (mode == "vercel" && inenv) {
            if (d == 3 && key[3] == "key") name = str
            if (d == 3 && key[3] == "target") targets = targets " " str
            if (d == 4 && kind[4] == "[" && pkey[4] == "target") targets = targets " " str
          }
          continue
        }
        if (c == "{" || c == "[") {
          d++; kind[d] = c; pkey[d] = key[d - 1]; key[d] = ""
          if (d == 3 && c == "{" && kind[2] == "[") {
            if (mode == "count" && pkey[2] == field) count++
            if (mode == "vercel" && pkey[2] == "envs") { inenv = 1; name = ""; targets = "" }
          }
          i++; continue
        }
        if (c == "}" || c == "]") {
          if (d == 3 && inenv) {
            m = split(targets, t, " ")
            if (m == 0) print name "\t-"
            for (x = 1; x <= m; x++) print name "\t" t[x]
            inenv = 0
          }
          d--; i++; continue
        }
        i++
      }
      if (mode == "count") print count
    }'
}

probe_bitwarden() {
  local token="${BWS_ACCESS_TOKEN:-}" org="${BWS_ORGANIZATION_ID:-}" rest id secret code access url n
  case "$token" in
    0.*.*:*) ;;
    *) problem "FAIL        bitwarden: BWS_ACCESS_TOKEN doesn't look like a Secrets Manager access token. Copy it again."; return ;;
  esac
  rest="${token#0.}"; id="${rest%%.*}"; rest="${rest#*.}"; secret="${rest%%:*}"
  url="$BWS_IDENTITY_URL/connect/token"
  code="$(call "data = \"grant_type=client_credentials\"
data = \"scope=api.secrets\"
data-urlencode = $(quote "client_id=$id")
data-urlencode = $(quote "client_secret=$secret")" "$url")"
  case "$code" in
    200) ;;
    000) problem "UNREACHABLE bitwarden: no answer from $(host_of "$url"). Add it to the allowed hosts."; return ;;
    400|401) problem "REJECTED    bitwarden: BWS_ACCESS_TOKEN was refused (HTTP $code). Make a new access token."; return ;;
    *) problem "FAIL        bitwarden: unexpected HTTP $code from $(host_of "$url")."; return ;;
  esac
  access="$(sed -n 's/.*"access_token" *: *"\([^"]*\)".*/\1/p' "$work/body")"
  [ -n "$access" ] || { problem "FAIL        bitwarden: the login answer had no access token."; return; }
  url="$BWS_API_URL/organizations/$org/secrets"
  code="$(call "header = $(quote "Authorization: Bearer $access")" "$url")"
  case "$code" in
    200) ;;
    000) problem "UNREACHABLE bitwarden: no answer from $(host_of "$url"). Add it to the allowed hosts."; return ;;
    401|403|404) problem "REJECTED    bitwarden: no access to organization BWS_ORGANIZATION_ID (HTTP $code). Check the organization ID."; return ;;
    *) problem "FAIL        bitwarden: unexpected HTTP $code from $(host_of "$url")."; return ;;
  esac
  n="$(json_walk count secrets < "$work/body")"
  if [ "${n:-0}" -gt 0 ] 2>/dev/null; then
    echo "OK          bitwarden ($n secrets readable)"
  else
    problem "FAIL        bitwarden: the machine account sees 0 secrets. Give it \"Can read\" on the dev project, and add secrets to that project."
  fi
}

probe_vercel() {
  local url code have name want got
  if [ -z "${VERCEL_TOKEN:-}" ] || [ -z "${VERCEL_PROJECT_ID:-}" ]; then
    echo "SKIP        vercel: VERCEL_TOKEN or VERCEL_PROJECT_ID not set. Check the Preview variables by eye (accounts.md)."
    return
  fi
  url="$VERCEL_API_BASE/v10/projects/$VERCEL_PROJECT_ID/env"
  [ -n "${VERCEL_TEAM_ID:-}" ] && url="$url?teamId=$VERCEL_TEAM_ID"
  code="$(call "header = $(quote "Authorization: Bearer $VERCEL_TOKEN")" "$url")"
  if [ "$code" != 200 ]; then
    report vercel VERCEL_TOKEN "$code" "$url" 200
    return
  fi
  have="$(json_walk vercel < "$work/body")"
  local bad=0
  while read -r name want; do
    [ -n "$name" ] || continue
    got="$(printf '%s\n' "$have" | awk -F'\t' -v n="$name" '$1 == n { print $2 }' | sort -u | paste -s -d, -)"
    if [ -z "$got" ]; then
      problem "MISSING     vercel: $name is not set in Vercel (wanted: $want)."; bad=1
    elif [ "$got" != "$want" ]; then
      problem "FAIL        vercel: $name is set for $got, wanted $want."; bad=1
    fi
  done <<< "$VERCEL_VARS"
  for name in $(printf '%s\n' "$have" | cut -f1 | sort -u); do
    grep -qx "$name" <<< "$(printf '%s\n' "$VERCEL_VARS" | awk '{ print $1 }')" \
      || echo "NOTE        vercel: $name is in Vercel but not in the list."
  done
  [ "$bad" -eq 0 ] && echo "OK          vercel (Preview variable names and targets match the list)"
}

for f in $ENV_FILES; do load_env_file "$f"; done

echo "== Variables (names only)"
while read -r vendor name; do
  [ -n "$vendor" ] || continue
  wanted "$vendor" "$@" || continue
  if [ -n "${!name:-}" ]; then
    echo "SET         $name"
  else
    problem "MISSING     $name ($vendor)"
  fi
done <<< "$REQUIRED"

echo "== Probes"
while IFS='|' read -r vendor kind var url ok; do
  [ -n "$vendor" ] || continue
  wanted "$vendor" "$@" || continue
  case "$kind" in
    bitwarden) probe_bitwarden; continue ;;
    vercel) probe_vercel; continue ;;
  esac
  url="$(fill "$url")"
  case "$kind" in
    bearer|apikey)
      if [ -z "${!var:-}" ]; then echo "SKIP        $vendor: $var not set"; continue; fi
      header="Authorization: Bearer ${!var}"
      [ "$kind" = apikey ] && header="apikey: ${!var}"
      code="$(call "header = $(quote "$header")" "$url")"
      report "$vendor" "$var" "$code" "$url" "$ok" ;;
    sigv4)
      id_var="${var%%:*}"; secret_var="${var#*:}"
      if [ -z "${!id_var:-}" ] || [ -z "${!secret_var:-}" ]; then echo "SKIP        $vendor: $id_var or $secret_var not set"; continue; fi
      if ! grep -q aws-sigv4 <<< "$(curl --help all 2>/dev/null)"; then
        problem "FAIL        $vendor: this curl is too old for S3 signing. Install curl 7.75 or later."; continue
      fi
      code="$(call "aws-sigv4 = \"aws:amz:auto:s3\"
user = $(quote "${!id_var}:${!secret_var}")" "$url")"
      report "$vendor" "$id_var" "$code" "$url" "$ok" ;;
    reach)
      case "$url" in http*://?*) ;; *) echo "SKIP        $vendor: no URL set"; continue ;; esac
      code="$(call "" "$url")"
      if [ "$code" = 000 ]; then
        problem "UNREACHABLE $vendor: no answer from $(host_of "$url"). Add it to the allowed hosts."
      else
        echo "OK          $vendor (host answers; this key is public and has no check)"
      fi ;;
    *) problem "FAIL        $vendor: unknown probe kind \"$kind\" in PROBES." ;;
  esac
done <<< "$PROBES"

echo
if [ "$problems" -eq 0 ]; then
  echo "check-env: PASS"
  exit 0
fi
echo "check-env: FAIL ($problems to fix)"
exit 1
