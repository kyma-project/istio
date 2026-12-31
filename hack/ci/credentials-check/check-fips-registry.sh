#!/usr/bin/env bash

# Verifies access to the FIPS image registry (europe-docker.pkg.dev/kyma-project/restricted-prod)
# using a bearer token passed via FIPS_REGISTRY_TOKEN.
#
# In CI: the token is obtained automatically after google-github-actions/auth completes the
# OIDC exchange with GCP, then captured via: gcloud auth print-access-token
#
# Locally:
#   export FIPS_REGISTRY_TOKEN=$(gcloud auth print-access-token)

set -eo pipefail
script_dir="$(dirname "$(readlink -f "$0")")"
# shellcheck source=../common.sh
source "${script_dir}/../common.sh"

require_vars FIPS_REGISTRY_TOKEN

start_group "Authenticate against FIPS registry"
HTTP_STATUS=$(curl --silent --output /dev/null --write-out "%{http_code}" \
  --header "Authorization: Bearer ${FIPS_REGISTRY_TOKEN}" \
  "https://europe-docker.pkg.dev/v2/kyma-project/restricted-prod/sap.com/istio-pilot-fips/tags/list")
echo "HTTP status: ${HTTP_STATUS}"
if [ "${HTTP_STATUS}" -ne 200 ]; then
  >&2 echo "FAIL: registry returned HTTP ${HTTP_STATUS} — token may be expired or lack access to the FIPS registry"
  exit 1
fi
end_group

echo "PASS: FIPS registry credentials are valid"
