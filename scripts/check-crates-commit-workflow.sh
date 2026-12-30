#!/usr/bin/env bash
# Shape of the crates commit workflow (check.yml): the generic check scripts/check-commit-workflow.sh with the values of this workflow.
# Usage: check-crates-commit-workflow.sh [crates-commit.yml]
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec bash "$here/check-commit-workflow.sh" check-crates-commit-workflow "${1:-$here/../.github/workflows/crates-commit.yml}" crates-commit fetch-crates "git push origin HEAD:refs/heads/main" "crates_run_id crates_artifact dry_run"
