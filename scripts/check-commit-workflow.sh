#!/usr/bin/env bash
# Shape of a commit workflow of this repo (check.yml): ONE read job (verify/build) and ONE write job `commit`, nothing else. Usage:
#   check-commit-workflow.sh LABEL WORKFLOW GROUP READ_JOB PUSH_LINE "INPUT INPUT ..."
# Rules (text checks on the lines without comments, no parser): trigger workflow_dispatch only; the named inputs exist and dry_run defaults to true;
# top permissions exactly contents: read; NO secrets, NO environment, no id-token, no pages permission, no signing key; jobs exactly READ_JOB and commit;
# `contents: write` stands exactly once and it is in the job commit; every `uses:` is pinned by a full 40-hex sha; `git push` stands exactly once and is
# the ONE exact line PUSH_LINE (so no --force, no other ref) and sits in a step that runs only without dry_run; the concurrency group is GROUP without cancel.
# Threat model (honest): this protects against MISTAKES, not against someone who can change the workflow and this check.
set -euo pipefail
label=${1:?usage: check-commit-workflow.sh LABEL WORKFLOW GROUP READ_JOB PUSH_LINE INPUTS}; wf=${2:?}; group=${3:?}; readjob=${4:?}; pushline=${5:?}; inputs=${6:?}
[ -f "$wf" ] || { echo "$label: $wf is missing"; exit 1; }
body=$(grep -v -E '^[[:space:]]*#' "$wf")
red=0
bad() { echo "$label: $1"; red=1; }
has() { grep -q -E "$1" <<<"$body"; }
count() { grep -c -E "$1" <<<"$body" || true; }
triggers=$(sed -n '/^on:/,/^permissions:/p' <<<"$body" | grep -c -E '^  [a-z_]+:' || true)
if [ "$triggers" != 1 ] || ! has '^  workflow_dispatch:'; then bad "the trigger must be workflow_dispatch only"; fi
for k in $inputs; do has "^      $k:" || bad "input $k is missing"; done
sed -n '/^      dry_run:/,/^permissions:/p' <<<"$body" | grep -q -E 'default: true' || bad "input dry_run must default to true"
[ "$(awk '/^permissions:/{getline; print; exit}' <<<"$body")" = "  contents: read" ] || bad "top permissions must be exactly contents: read"
if has '(\$\{\{[^}]*secrets|secrets\.)'; then bad "the workflow names secrets"; fi
if has '^[[:space:]]*(-[[:space:]]+)?environment[[:space:]]*:'; then bad "the workflow has an environment"; fi
if has 'id-token|pages:[[:space:]]*write|apt-signing|GPG_'; then bad "id-token, pages or a signing key is named"; fi
jobs=$(sed -n '/^jobs:/,$p' <<<"$body" | tail -n +2 | grep -E '^  [a-z][a-z-]*:$' | tr -d ' :' | tr '\n' ' ')
[ "$jobs" = "$readjob commit " ] || bad "jobs must be exactly $readjob and commit, got: $jobs"
[ "$(count 'contents:[[:space:]]*write')" = 1 ] || bad "contents: write must stand exactly once"
sed -n '/^  commit:$/,$p' <<<"$body" | grep -q -E 'contents:[[:space:]]*write' || bad "contents: write must be in the job commit"
unpinned=$(grep -E '^[[:space:]]*(-[[:space:]]+)?uses:' <<<"$body" | grep -v -E 'uses:[[:space:]]+[A-Za-z0-9_./-]+@[0-9a-f]{40}([[:space:]]|$)' || true)
[ -z "$unpinned" ] || bad "every uses: must be pinned by a full 40-hex sha: $unpinned"
[ "$(count 'git push')" = 1 ] || bad "git push must stand exactly once"
[ "$(grep -E 'git push' <<<"$body" | sed -e 's/^[[:space:]]*//')" = "$pushline" ] || bad "git push must be exactly: $pushline"
step=$(sed -n '/name: "Commit and push/,$p' <<<"$body" | sed -n '1,/git push/p')
# shellcheck disable=SC2016 # a GitHub expression, not a shell variable
grep -q -F 'if: ${{ !inputs.dry_run }}' <<<"$step" || bad "the push step must run only without dry_run"
if ! has "^  group: $group\$" || ! has '^  cancel-in-progress: false$'; then bad "concurrency group $group without cancel is required"; fi
if [ "$red" = 0 ]; then echo "$label: shape ok"; fi
exit "$red"
