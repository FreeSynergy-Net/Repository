#!/usr/bin/env bash
# The live crates/ tree must still be the one a verifying job fetched: fetch it again by its own manifest and index rows (fetch-site.sh checks it fully),
# take the sha256 of its recursive file list (assemble-site.sh --list-sha) and compare it with the recorded one. No live crates/ now while one was recorded
# (or the other way round) is a difference. Run as the step right before the deploy, inside the pages concurrency group (a crates-only deploy that landed
# since the fetch would otherwise be replaced by the older tree). Needs no secret and no id-token.
# Usage: recheck-live-crates.sh BASE_URL PRESENT LIST_SHA     PRESENT = true|false (a crates/ tree was fetched earlier), LIST_SHA = its recorded list sha256 (empty when false)
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
base=${1:?usage: recheck-live-crates.sh BASE_URL PRESENT LIST_SHA}; present=${2:?}; want=${3:-}
[[ $present == true || $present == false ]] || { echo "error: PRESENT must be true or false" >&2; exit 1; }
if [[ $present == true ]]; then [[ $want =~ ^[0-9a-f]{64}$ ]] || { echo "error: no recorded sha256 list for the carried crates/ tree" >&2; exit 1; }; fi
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
"$here/fetch-site.sh" "$base" "$tmp/live" crates > "$tmp/log" || { cat "$tmp/log" >&2; echo "error: the live crates/ could not be fetched and verified again" >&2; exit 1; }
if [[ -d $tmp/live/crates ]]; then
  [[ $present == true ]] || { echo "error: the live site has a crates/ tree now that was not there when carry-crates looked (another deploy landed)" >&2; exit 1; }
  got=$("$here/assemble-site.sh" --list-sha "$tmp/live/crates")
  [[ $got == "$want" ]] || { echo "error: the live crates/ is no longer the tree carry-crates fetched (sha256 list differs: another deploy landed)" >&2; exit 1; }
else
  [[ $present == false ]] || { echo "error: the live crates/ tree is gone since carry-crates fetched it" >&2; exit 1; }
fi
echo "the live crates/ is still the carried one (present=$present)"
