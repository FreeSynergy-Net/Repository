#!/usr/bin/env bash
# Every .crate of a crates tree (checked first by verify-crates.sh) belongs to ONE class, READ from the producer's file crates-class.tsv (named in
# MANIFEST.sha256; the class is never inferred from a missing attestation):
#   attested  the file carries a build attestation: `gh attestation verify` does the cryptography with the flags below, then the JSON it printed is read again
#             (the exit code alone is not trusted): a non-empty list; in EVERY entry the predicate type, exactly one subject whose name is the file name and whose
#             sha256 is the sha256 of the file, the OIDC issuer, a signer workflow of the release workflow below at a tag or pinned by its full 40-hex commit (then exactly the commit the producer named), a GitHub-hosted runner, the source
#             repository EXACTLY the one data/crate-sources.toml allows for that crate name, the source ref EXACTLY refs/tags/v<version>, and the signer commit
#             the one named in crates-class.tsv. A crate name that is not on the list is refused; so is an attested (name, version) that class imported holds.
#             A name may be imported at OLD versions and attested from a later version on: every attested version of such a name must be strictly HIGHER by semantic
#             versioning (2.0.0, pre-release aware: 0.9.0-rc.1 < 0.9.0; 0.10.0 > 0.9.0; build metadata is ignored, so 0.2.0+b1 is not higher than 0.2.0) than every imported
#             version of that name on data/crate-import.toml, so a listed import can never win a version requirement against an attested release; a version of such a
#             name that is not semver is refused. The rule is one pair rule over the import list and the crates of the tree, so it holds from both sides.
#   imported  an old-index crate, served unchanged, NOT attested: it passes only when its exact triple (name, version, sha256) is listed in data/crate-import.toml
#             (its name may also be on data/crate-sources.toml: then every attested version of it must be higher, see above). Nothing is claimed for it beyond "imported, integrity by the listed hash".
# Both data files are read at the reviewed revision of this repository (next to the scripts), never from the downloaded tree. Any failure = exit 1, the file is named.
# crates-class.tsv (one line per .crate, TAB separated, no other line): name, version, class, sha256 (equal to the index row cksum), provenance.
#   provenance of attested: <repository URL>#<tag>#<40-hex signer commit>      provenance of imported: import:<40-hex commit of the frozen reference>
# Needs gh and GH_TOKEN. Usage: verify-crate-attestations.sh DIR
set -euo pipefail
# The values of the attestation (data, ONE place; the same as the floors of the index generator in fs-tool-release).
OWNER="FreeSynergy-Net"
SIGNER_WORKFLOW="FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml"
PREDICATE_TYPE="https://slsa.dev/provenance/v1"
OIDC_ISSUER="https://token.actions.githubusercontent.com"
HOSTNAME_GH="github.com"
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SOURCES="$here/../data/crate-sources.toml"   # allow-list: crate name -> the ONE repository that may attest it
IMPORTS="$here/../data/crate-import.toml"    # class imported: exact triples (name, version, sha256)
SIGNERS="$here/../data/accepted-signers.toml"  # the release workflow commits that may sign by commit (never from the producer)
dir=${1:?usage: verify-crate-attestations.sh DIR}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; export ID_CACHE=$tmp/ids; mkdir "$ID_CACHE"
"$here/verify-crates.sh" "$dir" > /dev/null
"$here/verify-crates.sh" --list "$dir" > "$tmp/list"
# The plan: every crate gets its class from crates-class.tsv and passes the data checks; prints "A<TAB>ck<TAB>rel<TAB>repo<TAB>tag<TAB>signer" for each crate that needs an attestation
# and "I<TAB>rel" for each imported crate. Any refusal = exit 1.
python3 -I - "$dir" "$tmp/list" "$SOURCES" "$IMPORTS" "https://$HOSTNAME_GH/$OWNER/" > "$tmp/plan" <<'PY' || exit $?
import os, re, sys, tomllib
root, listfile, sources_f, imports_f, owner_prefix = sys.argv[1:]
NAME_RE = re.compile(r"[a-z0-9_-]+"); VERS_RE = re.compile(r"[0-9A-Za-z.+-]+"); SHA_RE = re.compile(r"[0-9a-f]{64}"); COMMIT_RE = re.compile(r"[0-9a-f]{40}")
def die(m): print("error: " + m, file=sys.stderr); sys.exit(1)
SEMVER_RE = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?")
def semver_key(v):
    """Semantic Versioning 2.0.0 precedence as a comparable key; None when v is not a semantic version. Build metadata is dropped."""
    m = SEMVER_RE.fullmatch(v)
    if not m: return None
    pre = m.group(4)
    if pre is None: tail = (1, ())
    else: tail = (0, tuple((0, int(i), "") if i.isdigit() else (1, 0, i) for i in pre.split(".")))
    return (int(m.group(1)), int(m.group(2)), int(m.group(3)), tail)
def load(path, what, keys):
    try: data = tomllib.load(open(path, "rb"))
    except (OSError, ValueError) as e: die("%s (%s) cannot be read: %s" % (what, os.path.basename(path), e))
    if set(data) - {"crate"} or not isinstance(data.get("crate", []), list): die("%s: only [[crate]] entries are allowed" % what)
    rows = data.get("crate", [])
    for r in rows:
        if not isinstance(r, dict) or set(r) != set(keys) or not all(isinstance(r[k], str) for k in keys): die("%s: every [[crate]] needs exactly %s as strings" % (what, ", ".join(keys)))
        if not NAME_RE.fullmatch(r["name"]): die("%s: bad crate name %r" % (what, r["name"]))
    return rows
sources = {}
for r in load(sources_f, "the crate source allow-list", ("name", "repository")):
    if r["name"] in sources: die("the crate source allow-list names %s twice" % r["name"])
    if not r["repository"].startswith(owner_prefix) or not re.fullmatch(r"[A-Za-z0-9._/:-]+", r["repository"]): die("the crate source allow-list: repository of %s is not of the owner: %r" % (r["name"], r["repository"]))
    sources[r["name"]] = r["repository"]
imports = set()
for r in load(imports_f, "the import list", ("name", "version", "sha256")):
    t = (r["name"], r["version"], r["sha256"])
    if not VERS_RE.fullmatch(r["version"]) or not SHA_RE.fullmatch(r["sha256"]): die("the import list: bad version or sha256 of %s" % r["name"])
    if t in imports: die("the import list names %s %s twice" % (r["name"], r["version"]))
    imports.add(t)
import_versions = {(n, v) for n, v, _ in imports}
crates = []
for line in open(listfile).read().splitlines():
    ck, rel = line.split(" ", 1)
    m = re.fullmatch(r"crates/([^/]+)/\1-(.+)\.crate", rel)
    if not m: die("unexpected crate path " + rel)
    crates.append((ck, rel, m.group(1), m.group(2)))
cls_path = os.path.join(root, "crates-class.tsv")
if not os.path.isfile(cls_path) or os.path.islink(cls_path): die("crates-class.tsv is missing (the producer must write the class of every .crate; it is never inferred)")
cls = {}
lines = open(cls_path, encoding="utf-8").read().split("\n")
if lines and lines[-1] == "": lines.pop()
for line in lines:
    f = line.split("\t")
    if len(f) != 5: die("bad line in crates-class.tsv (need 5 TAB separated fields): " + line)
    if (f[0], f[1]) in cls: die("crates-class.tsv names %s %s twice" % (f[0], f[1]))
    cls[(f[0], f[1])] = f[2:]
want = {(n, v) for _, _, n, v in crates}
if set(cls) != want: die("crates-class.tsv and the index rows differ: extra %r, missing %r" % (sorted(set(cls) - want), sorted(want - set(cls))))
imported = 0
for ck, rel, name, vers in crates:
    klass, sha, prov = cls[(name, vers)]
    if sha != ck: die("crates-class.tsv: sha256 of %s differs from its index row" % rel)
    if klass == "imported":
        if not re.fullmatch(r"import:[0-9a-f]{40}", prov): die("%s: provenance of an imported crate must be import:<40-hex commit>, got %r" % (rel, prov))
        # A name may be imported at its OLD versions and attested from a later version on (fs-object 0.9.0 after the imported 0.8.x): the import list pins each old
        # version by its exact triple (next line); the order against every attested version is checked in the attested branch below.
        if (name, vers, ck) not in imports: die("%s: class imported, but its triple (name, version, sha256) is not on the import list" % rel)
        print("I\t" + rel); imported += 1
    elif klass == "attested":
        if (name, vers) in import_versions: die("%s: class attested, but the import list holds %s %s (one version, one class, one hash)" % (rel, name, vers))
        if name not in sources: die("%s: crate name %s is not on the crate source allow-list" % (rel, name))
        mine = semver_key(vers)
        for n2, v2 in sorted(import_versions):
            if n2 != name: continue
            other = semver_key(v2)
            if mine is None or other is None: die("%s: %s is attested and also imported (%s): both versions must be semantic versions to be ordered" % (rel, name, v2))
            if not mine > other: die("%s: attested %s %s is not higher than the imported %s %s (an attested version must be strictly higher than every imported version of its name)" % (rel, name, vers, name, v2))
        p = prov.split("#")
        if len(p) != 3 or not COMMIT_RE.fullmatch(p[2]): die("%s: provenance of an attested crate must be <repository>#<tag>#<40-hex signer commit>, got %r" % (rel, prov))
        if p[0] != sources[name]: die("%s: provenance names repository %r, the allow-list says %r" % (rel, p[0], sources[name]))
        if p[1] != "v" + vers: die("%s: provenance tag %r is not v%s" % (rel, p[1], vers))
        print("\t".join(("A", ck, rel, p[0], p[1], p[2])))
    else: die("%s: unknown class %r in crates-class.tsv (attested or imported)" % (rel, klass))
PY
n=0
while IFS=$'\t' read -r kind ck rel repo tag signer; do
  [[ $kind == A ]] || continue
  f=$dir/$rel
  [[ $(sha256sum "$f" | cut -d' ' -f1) == "$ck" ]] || { echo "error: sha256 of $rel differs from its index row" >&2; exit 1; }
  if ! gh attestation verify "$f" --owner "$OWNER" --signer-workflow "$SIGNER_WORKFLOW" --predicate-type "$PREDICATE_TYPE" \
    --cert-oidc-issuer "$OIDC_ISSUER" --hostname "$HOSTNAME_GH" --deny-self-hosted-runners --format json > "$tmp/out.json" 2> "$tmp/err" < /dev/null; then
    echo "error: no valid attestation of $OWNER for $rel: $(tail -3 "$tmp/err" | tr '\n' ' ')" >&2; exit 1
  fi
  python3 -I - "$tmp/out.json" "${rel##*/}" "$ck" "$PREDICATE_TYPE" "$OIDC_ISSUER" "https://$HOSTNAME_GH/$SIGNER_WORKFLOW@" "$repo" "refs/tags/$tag" "$signer" "$SIGNERS" "$SOURCES" <<'PY' || exit $?
import json, os, re, subprocess, sys, time, tomllib
path, name, digest, ptype, issuer, signer, repo, ref, signer_sha, signers_file, sources_file = sys.argv[1:]
try: accepted = {e.get("sha") for e in tomllib.load(open(signers_file, "rb")).get("signer", [])}
except (OSError, ValueError): print("error: the accepted signer list is unreadable", file=sys.stderr); sys.exit(1)
try: bound = {c.get("name"): c.get("repository") for c in tomllib.load(open(sources_file, "rb")).get("crate", [])}
except (OSError, ValueError): print("error: the crate source list is unreadable", file=sys.stderr); sys.exit(1)
BARE = re.compile(r"([a-z0-9_-]+)-([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?)\.crate")
SUBJECTS_MAX = 512
def die(m): print("error: attestation of %s: %s" % (name, m), file=sys.stderr); sys.exit(1)
def repo_id(url):
    # The numeric id of the repository at `url` as ("ok", id), ("mismatch", None) or ("unreadable", why). `gh api` follows a rename redirect, so the
    # answer must also name the repository by the SAME full name as the url: a url that is only an old name of another repository is a mismatch.
    # A repository that GitHub says is not found is a mismatch (deterministic). A failed call (network, rate limit, server error) is retried three
    # times and then "unreadable": that is no security finding, the run just could not ask (exit 3, like the nightly's could-not-ask). The answer is
    # cached per repository in the one run (ID_CACHE), so a repository is asked once, not once per crate.
    m = re.fullmatch(r"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)", url)
    if m is None: return ("mismatch", None)
    full = m.group(1)
    cache = os.environ.get("ID_CACHE")
    cfile = os.path.join(cache, full.replace("/", "__")) if cache else None
    if cfile and os.path.isfile(cfile):
        kind, _, value = open(cfile).read().partition("\t")
        return (kind, value or None)
    why = ""
    for attempt in range(3):
        got = subprocess.run(["gh", "api", "repos/" + full, "--jq", '[.id, .full_name] | @tsv'], capture_output=True, text=True, stdin=subprocess.DEVNULL)
        if got.returncode == 0:
            fields = got.stdout.strip().split("\t")
            ok = len(fields) == 2 and fields[0].isdigit() and fields[1].lower() == full.lower()
            result = ("ok", fields[0]) if ok else ("mismatch", None)
            break
        why = (got.stderr or got.stdout).strip().replace("\n", " ")[-200:]
        if "Not Found" in why or "HTTP 404" in why:
            result = ("mismatch", None)
            break
        if attempt < 2: time.sleep(float(os.environ.get("FS_ID_RETRY_SLEEP", "2")) * (attempt + 1))
    else:
        return ("unreadable", why)
    if cfile:
        with open(cfile, "w") as f: f.write(result[0] + "\t" + (result[1] or ""))
    return result
try: entries = json.load(open(path))
except ValueError: die("the verify output is not JSON")
if not isinstance(entries, list) or not entries: die("the verify output holds no attestation")
for e in entries:
    r = e.get("verificationResult") if isinstance(e, dict) else None
    st = r.get("statement") if isinstance(r, dict) else None
    if not isinstance(st, dict): die("an entry has no statement")
    if st.get("predicateType") != ptype: die("predicate type %r" % st.get("predicateType"))
    subj = st.get("subject")
    # a release of several crates is attested ONCE with every .crate file as a subject: this crate counts when ONE subject holds exactly its bare name AND its sha256
    if not isinstance(subj, list) or not subj or not all(isinstance(x, dict) for x in subj): die("the statement must name its subjects")
    if len(subj) > SUBJECTS_MAX: die("the statement names more than %d subjects" % SUBJECTS_MAX)
    names = [x.get("name") for x in subj]
    if len(set(map(str, names))) != len(names): die("a subject name is repeated")
    for n in names:
        m = BARE.fullmatch(n) if isinstance(n, str) else None
        if m is None: die("subject name %r is not a bare <name>-<version>.crate file name" % n)
        if bound.get(m.group(1)) != repo: die("subject %s is not bound to the repository %s of this statement by the crate source list" % (n, repo))
    if not any(x.get("name") == name and (x.get("digest") or {}).get("sha256") == digest for x in subj): die("no subject names this file with its sha256")
    cert = (r.get("signature") or {}).get("certificate")
    if not isinstance(cert, dict): die("no certificate")
    if cert.get("issuer") != issuer: die("issuer %r" % cert.get("issuer"))
    uri = str(cert.get("buildSignerURI", ""))
    tail = uri[len(signer):] if uri.startswith(signer) else ""
    # exactly the release workflow at a semver tag, or at ONE full lower-case 40-hex commit that is the commit the producer named; BOTH forms need that commit on the accepted list (a tag can be moved: the list is the trust)
    tag_ok = re.fullmatch(r"refs/tags/v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?", tail) is not None
    sha_ok = re.fullmatch(r"[0-9a-f]{40}", tail) is not None and tail == signer_sha
    if not (tag_ok or sha_ok): die("signer %r is neither the release workflow at a semver tag nor at the commit named by the producer" % uri)
    if cert.get("buildSignerDigest") != signer_sha: die("signer commit %r is not the one named by the producer (%s)" % (cert.get("buildSignerDigest"), signer_sha))
    if signer_sha not in accepted: die("signer commit %s is not on the accepted signer list of this repository" % signer_sha)
    if cert.get("runnerEnvironment") != "github-hosted": die("runner %r" % cert.get("runnerEnvironment"))
    # The repository is bound by its numeric id on EVERY certificate (also when the name matches): the id of the allow-listed repository, asked now, must be the
    # id the certificate carries. The certificate names the repository as it was when it signed; after a rename the name differs and the id is what binds.
    state, rid = repo_id(repo)
    if state == "unreadable":
        print("error: attestation of %s: could not read the id of %s from GitHub (3 tries): %s" % (name, repo, rid), file=sys.stderr); sys.exit(3)
    if cert.get("sourceRepositoryURI") != repo or rid is None or str(cert.get("sourceRepositoryIdentifier")) != rid:
        if rid is None or str(cert.get("sourceRepositoryIdentifier")) != rid: die("source repo %r (id %s) is not the allow-listed repository %s of this crate (id %s)" % (cert.get("sourceRepositoryURI"), cert.get("sourceRepositoryIdentifier"), repo, rid))
        print("note: %s was signed under the former name %s of the same repository (id %s)" % (name, cert.get("sourceRepositoryURI"), rid))
    if cert.get("sourceRepositoryRef") != ref: die("source ref %r is not %s" % (cert.get("sourceRepositoryRef"), ref))
PY
  n=$((n + 1))
done < "$tmp/plan"
imp=$(grep -c '^I' "$tmp/plan" || true)
echo "attestations verified: $n .crate file(s) of $OWNER (repository and tag bound to the allow-list); $imp imported, not attested (exact triples of the import list)"
