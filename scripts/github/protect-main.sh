#!/usr/bin/env bash
# Protect the main branch with a GitHub *ruleset* - repository settings as code.
#   scripts/github/protect-main.sh
#
# After this:
#   - nobody (you included) can push directly to main: changes go through PRs
#   - a PR can only merge when the "CI passed" check is green and up to date
#   - main cannot be force-pushed or deleted
# Solo developer note: required approvals = 0, because GitHub does not let you
# approve your own PR. In a team you would set 1 or 2.
set -euo pipefail
# shellcheck source=../lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/../lib.sh"
require_cmd gh

repo="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
info "creating ruleset 'protect-main' on $repo"

gh api --method POST "repos/$repo/rulesets" --input - <<'JSON'
{
  "name": "protect-main",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    {
      "type": "pull_request",
      "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": true
      }
    },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": true,
        "required_status_checks": [{ "context": "CI passed" }]
      }
    }
  ]
}
JSON
ok "main is protected - see Settings > Rules > Rulesets"
