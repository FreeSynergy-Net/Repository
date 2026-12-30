#!/usr/bin/env bash
# Self test of check-site-preview-workflow.sh: the real file is green and every mutant is red (each with the message of the rule it breaks).
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
base=${TEST_TMPDIR:-${TMPDIR:-}}
[ -n "$base" ] || { echo "set TEST_TMPDIR (not /tmp)"; exit 1; }
w=$(mktemp -d "$base/site-preview-test.XXXXXX"); trap 'rm -rf "$w"' EXIT
real="$here/../.github/workflows/site-preview.yml"
bash "$here/check-site-preview-workflow.sh" "$real" >/dev/null || { echo "FAIL: the real workflow is red"; exit 1; }
mutant() { # <name> <sed expression> <expected text>
  sed -e "$2" "$real" >"$w/$1.yml"
  out=$(bash "$here/check-site-preview-workflow.sh" "$w/$1.yml" 2>&1) && { echo "FAIL: mutant $1 is green"; exit 1; }
  grep -q -F "$3" <<<"$out" || { echo "FAIL: mutant $1 is red for another reason: $out"; exit 1; }
  echo "ok: $1"
}
mutant push-other-ref 's#origin HEAD:refs/heads/site-preview#origin HEAD:refs/heads/other#' "git push must be exactly"
# shellcheck disable=SC2016 # a sed text with a shell variable name inside single quotes, not an expansion
mutant push-force 's#--force-with-lease=refs/heads/site-preview:"$old"#--force#' "git push must be exactly"
mutant dry-run-off 's#^        default: true#        default: false#' "dry_run must default to true"
# shellcheck disable=SC2016 # a GitHub expression inside a sed text, not a shell variable
mutant secrets 's#GITHUB_TOKEN_PLACEHOLDER##;s#^    needs: \[build-index\]#    needs: [build-index]\n    env2: ${{ secrets.TOKEN }}#' "names secrets"
mutant id-token 's#^      contents: write#      contents: write\n      id-token: write#' "id-token"
mutant unpinned 's#actions/checkout@[0-9a-f]\{40\}#actions/checkout@v7#' "pinned by a full 40-hex sha"
mutant write-in-fetch 's#^    timeout-minutes: 30#    timeout-minutes: 30\n    permissions:\n      contents: write#' "contents: write must stand exactly once"
# shellcheck disable=SC2016 # a GitHub expression inside a sed text, not a shell variable
mutant push-always 's#if: ${{ !inputs.dry_run }}#if: ${{ true }}#' "only without dry_run"
mutant on-push 's#^  workflow_dispatch:#  push:\n  workflow_dispatch:#' "workflow_dispatch only"
echo "site preview workflow check selftest OK"
