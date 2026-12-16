#!/bin/bash
# SPDX-FileCopyrightText: NOI Techpark <digital@noi.bz.it>
#
# SPDX-License-Identifier: CC0-1.0
#
# Fetch and cache a Mobilitätsverbünde Österreich (DBP) OAuth2 access token in
# $STATE_DIR/.mv-token, serialized with flock so parallel Make jobs retrieve the
# token once and reuse it instead of tripping Keycloak's quick-login check.
#
# Prints the bearer token on stdout.

set -euo pipefail

STATE_DIR="${STATE_DIR:-.}"
MV_TOKEN_URL="${MV_TOKEN_URL:-https://user.mobilitaetsverbuende.at/auth/realms/dbp-public/protocol/openid-connect/token}"
MV_CLIENT_ID="${MV_CLIENT_ID:-dbp-public-ui}"
TOKEN_FILE="$STATE_DIR/.mv-token"
LOCK_FILE="$STATE_DIR/.mv-token.lock"
MARGIN=30

umask 077
mkdir -p "$STATE_DIR"
exec 9>"$LOCK_FILE"
flock 9

now=$(date +%s)
if [ -r "$TOKEN_FILE" ]; then
  {
    IFS= read -r expires_at || true
    IFS= read -r token || true
  } < "$TOKEN_FILE"
  if [[ "${expires_at:-}" =~ ^[0-9]+$ ]] && [ -n "${token:-}" ] && [ "$now" -lt $((expires_at - MARGIN)) ]; then
    printf '%s\n' "$token"
    exit 0
  fi
fi

: "${MV_USERNAME:?export MV_USERNAME and MV_PASSWORD}"
: "${MV_PASSWORD:?export MV_USERNAME and MV_PASSWORD}"

resp=$(curl -fsS -X POST -d "client_id=$MV_CLIENT_ID" -d grant_type=password -d scope=openid \
  --data-urlencode "username=$MV_USERNAME" \
  --data-urlencode "password=$MV_PASSWORD" \
  "$MV_TOKEN_URL") || {
  echo >&2
  echo "$MV_TOKEN_URL did not answer -- curl's own line is the one above." >&2
  exit 1
}

parsed=$(printf '%s' "$resp" | python3 -c '
import json, sys
d = json.load(sys.stdin)
tok = d["access_token"]
exp = int(d.get("expires_in") or 300)
print(exp)
print(tok)
' 2>/dev/null) || {
  echo >&2
  echo "$MV_TOKEN_URL answered without an access_token. It sent:" >&2
  printf '%s' "$resp" | head -c 200 >&2
  echo >&2
  exit 1
}

{
  IFS= read -r expires_in
  IFS= read -r token
} <<<"$parsed"

expires_at=$((now + expires_in))
printf '%s\n%s\n' "$expires_at" "$token" > "$TOKEN_FILE.tmp"
mv -f "$TOKEN_FILE.tmp" "$TOKEN_FILE"
printf '%s\n' "$token"
