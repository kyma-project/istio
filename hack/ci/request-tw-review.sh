#!/usr/bin/env bash

# Request Technical Writer review for PRs updated in the last hour that contain
# a release note block but don't yet have TW review requested.
#
# Usage:
#   request-tw-review.sh <repository>
#
# <repository>  GitHub repository in owner/name format (e.g. kyma-project/istio)
#
# Required env:
#   GH_TOKEN    GitHub token with pull-requests:write access

set -euo pipefail

SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
# shellcheck source=common.sh
source "${SCRIPT_DIR}/common.sh"

require_tools gh jq date awk sed
require_vars GH_TOKEN

require_positional REPO "${1:-}"

cutoff=$(date -u '+%Y-%m-%dT00:00:00Z')

start_group "Scanning PRs updated since start of today (UTC): $cutoff"

gh pr list \
  --repo "$REPO" \
  --state all \
  --limit 100 \
  --json number,body,updatedAt,state \
| jq -c --arg cutoff "$cutoff" '.[] | select(.updatedAt >= $cutoff)' \
| while read -r pr; do
    number=$(echo "$pr" | jq -r '.number')
    state=$(echo "$pr" | jq -r '.state')
    updated_at=$(echo "$pr" | jq -r '.updatedAt')

    start_group "PR #$number (state: $state, updatedAt: $updated_at)"
    increase_log_indent

    body=$(echo "$pr" | jq -r '.body')
    block=$(echo "$body" | awk '/^```release-notes-/{found=1; next} found && /^```/{found=0; next} found{print}' | sed '/^[[:space:]]*$/d')
    if [ -z "$block" ]; then
      log "No release note block, skipping"
      decrease_log_indent
      end_group
      continue
    fi

    log "Release note block found, requesting TW review"
    if ! gh pr edit "$number" --add-reviewer kyma-project/technical-writers --repo "$REPO"; then
      log "ERROR: Failed to request TW review"
    else
      log "TW review requested successfully"
    fi

    decrease_log_indent
    end_group
  done

end_group
