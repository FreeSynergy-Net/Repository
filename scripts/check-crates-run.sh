#!/usr/bin/env bash
# The run check of the crates commit workflow: CRATES_RUN_ID must be a numeric id of a successful run of the pinned workflow on the pinned branch, started by an
# accepted event, in and from the pinned repository (a fork run on a branch called main fails on head_repository). Reads the run with `gh api --jq`; every field must
# be present and equal, a missing field is red. Env: GH_TOKEN, CRATES_RUN_ID, CRATES_ARTIFACT, and the data block CRATES_SOURCE_REPO, CRATES_WORKFLOW_NAME,
# CRATES_WORKFLOW_PATH, CRATES_EVENTS (space separated), CRATES_BRANCH.
set -euo pipefail
[[ ${CRATES_RUN_ID:-} =~ ^[0-9]+$ ]] || { echo "::error::crates_run_id must be digits only"; exit 1; }
[[ ${CRATES_ARTIFACT:-} =~ ^[A-Za-z0-9._-]+$ ]] || { echo "::error::crates_artifact must be a plain name"; exit 1; }
src=${CRATES_SOURCE_REPO:?}
IFS=$'\t' read -r name path conclusion branch event head_repo repo < <(
  gh api "repos/$src/actions/runs/$CRATES_RUN_ID" --jq '[.name, .path, .conclusion, .head_branch, .event, .head_repository.full_name, .repository.full_name] | map(. // "(missing)") | @tsv')
bad=()
[ "$name" = "${CRATES_WORKFLOW_NAME:?}" ] || bad+=(name)
[ "$path" = "${CRATES_WORKFLOW_PATH:?}" ] || bad+=(path)
[ "$conclusion" = success ] || bad+=(conclusion)
[ "$branch" = "${CRATES_BRANCH:?}" ] || bad+=(head_branch)
case " ${CRATES_EVENTS:?} " in *" $event "*) ;; *) bad+=(event) ;; esac
[ "$head_repo" = "$src" ] || bad+=(head_repository)
[ "$repo" = "$src" ] || bad+=(repository)
if [ "${#bad[@]}" -gt 0 ]; then
  echo "::error::the run is not an accepted run of $src (wrong or missing: ${bad[*]}): name=$name path=$path conclusion=$conclusion head_branch=$branch event=$event head_repository=$head_repo repository=$repo"
  exit 1
fi
echo "run accepted: name=$name path=$path conclusion=$conclusion head_branch=$branch event=$event repository=$repo"
