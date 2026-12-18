#!/usr/bin/env bash
# Uploads an app bundle to a Google Play track.
# Usage: PLAY_SERVICE_ACCOUNT_JSON=... play_upload.sh <bundle.aab> <track> <release name>
set -euo pipefail

bundle="$1"
track="$2"
name="$3"
package="${PLAY_PACKAGE:-app.grindset}"

if [ -z "${PLAY_SERVICE_ACCOUNT_JSON:-}" ]; then
  echo '::error::PLAY_SERVICE_ACCOUNT_JSON is missing or empty.' >&2
  exit 1
fi

umask 077
key_file=$(mktemp)
token_cfg=$(mktemp)
auth_cfg=$(mktemp)
trap 'rm -f "$key_file" "$token_cfg" "$auth_cfg"' EXIT
chmod 600 "$key_file" "$token_cfg" "$auth_cfg"

printf '%s' "$PLAY_SERVICE_ACCOUNT_JSON" | jq -er '.private_key | select(type == "string" and length > 0)' > "$key_file"
email=$(printf '%s' "$PLAY_SERVICE_ACCOUNT_JSON" | jq -er '.client_email | select(type == "string" and length > 0)')

call() {
  local response
  if ! response=$(curl -sS --fail-with-body --connect-timeout 30 --max-time 300 "$@"); then
    printf '%s\n' "$response" >&2
    return 1
  fi
  printf '%s' "$response"
}

b64() { openssl base64 -e -A | tr '+/' '-_' | tr -d '='; }
now=$(date +%s)
header=$(printf '{"alg":"RS256","typ":"JWT"}' | b64)
claims=$(jq -cn --arg iss "$email" --argjson iat "$now" \
  '{iss: $iss, scope: "https://www.googleapis.com/auth/androidpublisher", aud: "https://oauth2.googleapis.com/token", iat: $iat, exp: ($iat + 600)}' | b64)
signature=$(printf '%s.%s' "$header" "$claims" | openssl dgst -sha256 -sign "$key_file" -binary | b64)

printf 'data-urlencode = "grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer"\n' > "$token_cfg"
printf 'data-urlencode = "assertion=%s.%s.%s"\n' "$header" "$claims" "$signature" >> "$token_cfg"

token=$(call -K "$token_cfg" https://oauth2.googleapis.com/token | jq -er '.access_token | select(type == "string" and length > 0)')
echo "::add-mask::$token"

jq -rn --arg h "Authorization: Bearer $token" '"header = \($h | tojson)"' > "$auth_cfg"

api="https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$package/edits"

edit=$(call -K "$auth_cfg" -X POST -H 'Content-Type: application/json' -d '{}' "$api" | jq -er '.id | select(type == "string" and length > 0)')
code=$(call -K "$auth_cfg" -X POST -H 'Content-Type: application/octet-stream' --data-binary "@$bundle" \
  "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/$package/edits/$edit/bundles?uploadType=media" | jq -er '.versionCode')
jq -n --arg track "$track" --arg name "$name" --arg code "$code" \
  '{track: $track, releases: [{name: $name, versionCodes: [$code], status: "completed"}]}' |
  call -K "$auth_cfg" -X PUT -H 'Content-Type: application/json' --data-binary @- "$api/$edit/tracks/$track" > /dev/null
call -K "$auth_cfg" -X POST -H 'Content-Length: 0' "$api/$edit:commit" > /dev/null

echo "Uploaded version code $code to the $track track as $name."
