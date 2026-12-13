#!/usr/bin/env bash
set -euo pipefail

REPO="${1:-}"
BRANCH="${2:-main}"
RULESET_NAME="require-ci-clean-build"
DEPLOY_KEY_TITLE="semantic-release"

if ! command -v gh >/dev/null 2>&1; then
  echo "Error: GitHub CLI (gh) is required." >&2
  exit 1
fi

if [[ -z "$REPO" ]]; then
  REPO="$(gh repo view --json nameWithOwner --jq '.nameWithOwner')"
fi

echo "Applying branch protection for ${REPO} on ${BRANCH}..."

gh repo edit "$REPO" --enable-auto-merge

existing_id="$(gh api "repos/${REPO}/rulesets" --jq ".[] | select(.name==\"${RULESET_NAME}\") | .id" | head -n 1 || true)"
if [[ -n "$existing_id" ]]; then
  echo "Removing existing ruleset '${RULESET_NAME}' (id: ${existing_id})..."
  gh api --method DELETE "repos/${REPO}/rulesets/${existing_id}"
fi

# github-actions[bot] cannot be a ruleset bypass actor on a user-owned repo.
# Write deploy keys can; Release pushes CHANGELOG commits with the
# "semantic-release" deploy key (secret RELEASE_DEPLOY_KEY) over SSH.
# Keep only that write deploy key — every write key inherits this bypass.
deploy_key_count="$(gh api "repos/${REPO}/keys" --jq "[.[] | select(.read_only==false)] | length")"
deploy_key_named="$(gh api "repos/${REPO}/keys" --jq "[.[] | select(.title==\"${DEPLOY_KEY_TITLE}\" and .read_only==false)] | length")"
if [[ "$deploy_key_named" -lt 1 ]]; then
  echo "Warning: no write deploy key titled '${DEPLOY_KEY_TITLE}'. Release pushes to ${BRANCH} will fail GH013 until one exists and RELEASE_DEPLOY_KEY is set." >&2
fi
if [[ "$deploy_key_count" -gt 1 ]]; then
  echo "Warning: ${deploy_key_count} write deploy keys present; all bypass the build check. Prefer a single '${DEPLOY_KEY_TITLE}' key." >&2
fi

# Require `build` — CI workflow job name, and mirrored by aube-lock on renovate/**
# branches so platform automerge can arm without a GITHUB_TOKEN re-run.
gh api --method POST "repos/${REPO}/rulesets" --input - <<JSON
{
  "name": "${RULESET_NAME}",
  "target": "branch",
  "enforcement": "active",
  "conditions": {
    "ref_name": {
      "include": ["refs/heads/${BRANCH}"],
      "exclude": []
    }
  },
  "bypass_actors": [
    {
      "actor_id": null,
      "actor_type": "DeployKey",
      "bypass_mode": "always"
    }
  ],
  "rules": [
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": false,
        "required_status_checks": [
          { "context": "build" }
        ]
      }
    }
  ]
}
JSON

echo "Done. '${BRANCH}' now requires: build."
echo "Write deploy keys bypass that check (used by semantic-release over SSH)."
echo "Strict 'up to date with base' is off so auto-merge can finish when main moves."
echo "Renovate PRs auto-merge after aube-lock (or CI) marks build green."
