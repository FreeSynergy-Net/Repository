#!/usr/bin/env bash
# Every .crate of a crates tree (checked first by verify-crates.sh) must carry a build attestation of the organisation: `gh attestation verify` does the
# cryptography with the flags below, then the JSON it printed is read again (the exit code alone is not trusted): a non-empty list; in EVERY entry
# the predicate type, exactly one subject whose name is the file name and whose sha256 is the sha256 of the file, the OIDC issuer, a signer workflow
# at a tag of the release workflow below, a GitHub-hosted runner and a source repo of the owner. Any failure = exit 1, the file is named.
# Limit (honest): the tree does not say which repo and tag made a crate, so the source repo, source ref and signer commit are not pinned per crate
# here (the index generator pins them when it writes the row). Needs gh and GH_TOKEN.
# Usage: verify-crate-attestations.sh DIR
set -euo pipefail
# The values of the attestation (data, ONE place; the same as the floors of the index generator in fs-tool-release).
OWNER="FreeSynergy-Net"
SIGNER_WORKFLOW="FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml"
PREDICATE_TYPE="https://slsa.dev/provenance/v1"
OIDC_ISSUER="https://token.actions.githubusercontent.com"
HOSTNAME_GH="github.com"
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
dir=${1:?usage: verify-crate-attestations.sh DIR}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
"$here/verify-crates.sh" "$dir" > /dev/null
"$here/verify-crates.sh" --list "$dir" > "$tmp/list"
n=0
while read -r ck rel; do
  f=$dir/$rel
  [[ $(sha256sum "$f" | cut -d' ' -f1) == "$ck" ]] || { echo "error: sha256 of $rel differs from its index row" >&2; exit 1; }
  if ! gh attestation verify "$f" --owner "$OWNER" --signer-workflow "$SIGNER_WORKFLOW" --predicate-type "$PREDICATE_TYPE" \
    --cert-oidc-issuer "$OIDC_ISSUER" --hostname "$HOSTNAME_GH" --deny-self-hosted-runners --format json > "$tmp/out.json" 2> "$tmp/err" < /dev/null; then
    echo "error: no valid attestation of $OWNER for $rel: $(tail -3 "$tmp/err" | tr '\n' ' ')" >&2; exit 1
  fi
  python3 -I - "$tmp/out.json" "${rel##*/}" "$ck" "$PREDICATE_TYPE" "$OIDC_ISSUER" "https://$HOSTNAME_GH/$SIGNER_WORKFLOW@refs/tags/" "https://$HOSTNAME_GH/$OWNER/" <<'PY' || exit 1
import json, sys
path, name, digest, ptype, issuer, signer, repo = sys.argv[1:]
def die(m): print("error: attestation of %s: %s" % (name, m), file=sys.stderr); sys.exit(1)
try: entries = json.load(open(path))
except ValueError: die("the verify output is not JSON")
if not isinstance(entries, list) or not entries: die("the verify output holds no attestation")
for e in entries:
    r = e.get("verificationResult") if isinstance(e, dict) else None
    st = r.get("statement") if isinstance(r, dict) else None
    if not isinstance(st, dict): die("an entry has no statement")
    if st.get("predicateType") != ptype: die("predicate type %r" % st.get("predicateType"))
    subj = st.get("subject")
    if not isinstance(subj, list) or len(subj) != 1 or not isinstance(subj[0], dict): die("the statement must name exactly one subject")
    if subj[0].get("name") != name: die("subject name %r" % subj[0].get("name"))
    if (subj[0].get("digest") or {}).get("sha256") != digest: die("subject digest differs from the file")
    cert = (r.get("signature") or {}).get("certificate")
    if not isinstance(cert, dict): die("no certificate")
    if cert.get("issuer") != issuer: die("issuer %r" % cert.get("issuer"))
    if not str(cert.get("buildSignerURI", "")).startswith(signer): die("signer %r is not the release workflow at a tag" % cert.get("buildSignerURI"))
    if cert.get("runnerEnvironment") != "github-hosted": die("runner %r" % cert.get("runnerEnvironment"))
    if not str(cert.get("sourceRepositoryURI", "")).startswith(repo): die("source repo %r is not of the owner" % cert.get("sourceRepositoryURI"))
PY
  n=$((n + 1))
done < "$tmp/list"
echo "attestations verified: $n .crate file(s) of $OWNER"
