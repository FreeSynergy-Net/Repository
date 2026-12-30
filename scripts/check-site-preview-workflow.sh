#!/usr/bin/env bash
# Shape of the site preview workflow (check.yml): the generic check scripts/check-commit-workflow.sh with the values of this workflow.
# Usage: check-site-preview-workflow.sh [site-preview.yml]
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec bash "$here/check-commit-workflow.sh" check-site-preview-workflow "${1:-$here/../.github/workflows/site-preview.yml}" site-preview build-index 'git push --force-with-lease=refs/heads/site-preview:"$old" origin HEAD:refs/heads/site-preview' "key_ref dry_run"
