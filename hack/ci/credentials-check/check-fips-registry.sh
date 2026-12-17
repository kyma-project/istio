#!/usr/bin/env bash

# Verifies FIPS_REGISTRY_SA by authenticating against the FIPS image registry
# (europe-docker.pkg.dev/kyma-project/restricted-prod) using the service account JSON.

set -eo pipefail
script_dir="$(dirname "$(readlink -f "$0")")"
# shellcheck source=../common.sh
source "${script_dir}/../common.sh"

require_vars FIPS_REGISTRY_SA

start_group "Validate service account JSON"
if ! echo "${FIPS_REGISTRY_SA}" | jq empty 2>/dev/null; then
  >&2 echo "FAIL: FIPS_REGISTRY_SA is not valid JSON"
  exit 1
fi

CLIENT_EMAIL=$(echo "${FIPS_REGISTRY_SA}" | jq -r '.client_email // empty')
if [ -z "${CLIENT_EMAIL}" ]; then
  >&2 echo "FAIL: FIPS_REGISTRY_SA has no client_email field"
  exit 1
fi
end_group

start_group "Generate JWT and obtain access token"
PRIVATE_KEY=$(echo "${FIPS_REGISTRY_SA}" | jq -r '.private_key')
IAT=$(date +%s)
EXP=$((IAT + 3600))

HEADER=$(printf '{"alg":"RS256","typ":"JWT"}' | base64 | tr -d '=' | tr '+/' '-_' | tr -d '\n')
PAYLOAD=$(printf '{"iss":"%s","scope":"https://www.googleapis.com/auth/cloud-platform","aud":"https://oauth2.googleapis.com/token","iat":%d,"exp":%d}' \
  "${CLIENT_EMAIL}" "${IAT}" "${EXP}" | base64 | tr -d '=' | tr '+/' '-_' | tr -d '\n')

SIGNING_INPUT="${HEADER}.${PAYLOAD}"
PRIVATE_KEY_FILE=$(mktemp)
echo "${PRIVATE_KEY}" > "${PRIVATE_KEY_FILE}"
SIGNATURE=$(printf '%s' "${SIGNING_INPUT}" | openssl dgst -sha256 -sign "${PRIVATE_KEY_FILE}" | base64 | tr -d '=' | tr '+/' '-_' | tr -d '\n')
rm -f "${PRIVATE_KEY_FILE}"

JWT="${SIGNING_INPUT}.${SIGNATURE}"

TOKEN_RESPONSE=$(curl --silent --write-out "\n%{http_code}" \
  --request POST \
  --header "Content-Type: application/x-www-form-urlencoded" \
  --data "grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer" \
  --data-urlencode "assertion=${JWT}" \
  "https://oauth2.googleapis.com/token")
TOKEN_HTTP_STATUS=$(echo "${TOKEN_RESPONSE}" | tail -n1)
TOKEN_BODY=$(echo "${TOKEN_RESPONSE}" | sed '$d')

echo "OAuth2 HTTP status: ${TOKEN_HTTP_STATUS}"
if [ "${TOKEN_HTTP_STATUS}" -ne 200 ]; then
  >&2 echo "FAIL: OAuth2 token exchange failed with HTTP ${TOKEN_HTTP_STATUS} — service account may be invalid or expired"
  >&2 echo "Response: ${TOKEN_BODY}"
  exit 1
fi

ACCESS_TOKEN=$(echo "${TOKEN_BODY}" | jq -r '.access_token // empty')
if [ -z "${ACCESS_TOKEN}" ]; then
  >&2 echo "FAIL: OAuth2 response did not contain an access token"
  >&2 echo "Response: ${TOKEN_BODY}"
  exit 1
fi
end_group

start_group "Authenticate against FIPS registry"
HTTP_STATUS=$(curl --silent --output /dev/null --write-out "%{http_code}" \
  --header "Authorization: Bearer ${ACCESS_TOKEN}" \
  "https://europe-docker.pkg.dev/v2/kyma-project/restricted-prod/sap.com/istio-pilot-fips/tags/list")
echo "HTTP status: ${HTTP_STATUS}"
if [ "${HTTP_STATUS}" -ne 200 ]; then
  >&2 echo "FAIL: registry returned HTTP ${HTTP_STATUS} — service account may lack access to the FIPS registry"
  exit 1
fi
end_group

echo "PASS: FIPS registry credentials are valid"
