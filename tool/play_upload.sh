#!/usr/bin/env bash
# Uploads an app bundle to a Google Play track.
# Usage: PLAY_SERVICE_ACCOUNT_JSON=... play_upload.sh <bundle.aab> <track> <release name>
set -euo pipefail

bundle="$1"
track="$2"
name="$3"
package="${PLAY_PACKAGE:-app.grindset}"

key_file=$(mktemp)
trap 'rm -f "$key_file"' EXIT
printf '%s' "$PLAY_SERVICE_ACCOUNT_JSON" | jq -r .private_key > "$key_file"
email=$(printf '%s' "$PLAY_SERVICE_ACCOUNT_JSON" | jq -r .client_email)

call() {
  local response
  if ! response=$(curl -sS --fail-with-body "$@"); then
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

token=$(call https://oauth2.googleapis.com/token \
  --data-urlencode 'grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer' \
  --data-urlencode "assertion=$header.$claims.$signature" | jq -r .access_token)
echo "::add-mask::$token"

api="https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$package/edits"
auth="Authorization: Bearer $token"

edit=$(call -X POST -H "$auth" -H 'Content-Type: application/json' -d '{}' "$api" | jq -r .id)
code=$(call -X POST -H "$auth" -H 'Content-Type: application/octet-stream' --data-binary "@$bundle" \
  "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/$package/edits/$edit/bundles?uploadType=media" | jq -r .versionCode)
jq -n --arg track "$track" --arg name "$name" --arg code "$code" \
  '{track: $track, releases: [{name: $name, versionCodes: [$code], status: "completed"}]}' |
  call -X PUT -H "$auth" -H 'Content-Type: application/json' --data-binary @- "$api/$edit/tracks/$track" > /dev/null
call -X POST -H "$auth" "$api/$edit:commit" > /dev/null

echo "Uploaded version code $code to the $track track as $name."
