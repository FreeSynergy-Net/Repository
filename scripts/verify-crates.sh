#!/usr/bin/env bash
# Check a crates tree (the artifact `crates-site` of index-nightly, or crates/ of the live site) by its own data; nothing in it is executed.
#   MANIFEST.sha256 ("<64 hex>  <path>" lines) names EXACTLY the non-.crate files (config.json, the sparse index files and the class file crates-class.tsv), each with its sha256;
#   every index file lies where the sparse-index layout puts its crate name (1/, 2/, 3/<c>/, <ab>/<cd>/); every row has name, vers, cksum;
#   the .crate files are EXACTLY the ones the rows name, at CRATE_PATH, and the sha256 of each equals the cksum of its row (no extra, no missing file);
#   only plain files and folders, safe names, a bounded size. The manifest is REQUIRED here (fetch-site.sh needs it to know the names).
# Usage: verify-crates.sh DIR                full check (prints one summary line)
#        verify-crates.sh --manifest DIR     only parse MANIFEST.sha256: prints "<sha256> <path>" per line (fetch-site.sh)
#        verify-crates.sh --list DIR         check the non-.crate files against the manifest, print "<cksum> <crate path>" per row (fetch-site.sh)
# Same rules as the verify step of job assemble in publish.yml, except that MANIFEST.sha256 must exist; CRATE_PATH is the same.
set -euo pipefail
mode=full
case ${1:-} in --manifest) mode=manifest; shift ;; --list) mode=list; shift ;; esac
dir=${1:?usage: verify-crates.sh [--manifest|--list] DIR}
[[ -d $dir ]] || { echo "error: $dir is not a folder" >&2; exit 1; }
cd "$dir"
exec python3 -I - "$mode" <<'PY'
import hashlib, json, os, re, sys
CRATE_PATH = "crates/{name}/{name}-{vers}.crate"  # relative to the root of the crates tree (as in job assemble of publish.yml)
CLASS_FILE = "crates-class.tsv"  # the producer's class file (read by verify-crate-attestations.sh); named in the manifest, not an index file
MAX_FILES = 20000                # bound (data, ONE place)
MAX_BYTES = 2 * 1024 ** 3        # total bytes of all files
PATH_RE = re.compile(r"[A-Za-z0-9._@+-]+(/[A-Za-z0-9._@+-]+)*")
NAME_RE = re.compile(r"[a-z0-9_-]+")
VERS_RE = re.compile(r"[0-9A-Za-z.+-]+")
SHA_RE = re.compile(r"[0-9a-f]{64}")
mode = sys.argv[1]
def die(msg):
    print("error: " + msg, file=sys.stderr); sys.exit(1)
def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""): h.update(block)
    return h.hexdigest()
def safe(path):
    return PATH_RE.fullmatch(path) is not None and not any(c in (".", "..") for c in path.split("/"))
def index_path(name):
    return {1: "1/", 2: "2/", 3: "3/" + name[0] + "/"}.get(len(name), name[:2] + "/" + name[2:4] + "/") + name
if not os.path.isfile("MANIFEST.sha256") or os.path.islink("MANIFEST.sha256"): die("MANIFEST.sha256 is missing")
listed = {}
lines = open("MANIFEST.sha256", encoding="utf-8").read().split("\n")
if lines and lines[-1] == "": lines.pop()
if not lines: die("MANIFEST.sha256 is empty")
for line in lines:
    m = re.fullmatch(r"([0-9a-f]{64})  (.+)", line)
    if not m or not safe(m.group(2)): die("bad manifest line (unsafe path or form): " + line)
    if m.group(2) in listed: die("duplicate path in manifest: " + m.group(2))
    if m.group(2).endswith(".crate") or m.group(2) == "MANIFEST.sha256": die("the manifest may not name a .crate or itself: " + m.group(2))
    listed[m.group(2)] = m.group(1)
if "config.json" not in listed: die("MANIFEST.sha256 does not name config.json")
if mode == "manifest":
    for p, h in listed.items(): print(h, p)
    sys.exit(0)
actual = set()
for root, dirs, files in os.walk("."):
    for d in dirs:
        if os.path.islink(os.path.join(root, d)): die("symlink: " + os.path.relpath(os.path.join(root, d), "."))
    for fn in files:
        rel = os.path.relpath(os.path.join(root, fn), ".")
        if os.path.islink(rel) or not os.path.isfile(rel): die("not a plain file: " + rel)
        if os.stat(rel).st_nlink > 1: die("hard link: " + rel)
        if not safe(rel): die("unsafe path: " + rel)
        actual.add(rel)
total = sum(os.path.getsize(p) for p in actual)
if len(actual) > MAX_FILES or total > MAX_BYTES: die("the crates tree is too big: %d files, %d bytes (max %d files, %d bytes)" % (len(actual), total, MAX_FILES, MAX_BYTES))
actual.discard("MANIFEST.sha256")
crates = {p for p in actual if p.endswith(".crate")}
others = actual - crates
if set(listed) != others: die("non-.crate files differ from MANIFEST.sha256: extra %r, missing %r" % (sorted(others - set(listed)), sorted(set(listed) - others)))
for path, want in listed.items():
    if sha(path) != want: die("sha256 differs from MANIFEST.sha256: " + path)
try:
    if not isinstance(json.load(open("config.json", encoding="utf-8")), dict): die("config.json is not a JSON object")
except ValueError: die("config.json is not JSON")
index_files = sorted(others - {"config.json", CLASS_FILE})
if not index_files: die("no index file")
for path in index_files:
    if not NAME_RE.fullmatch(os.path.basename(path)) or path != index_path(os.path.basename(path)):
        die("not a sparse-index path: " + path)
expected = {}
for path in index_files:
    for line in open(path, encoding="utf-8").read().split("\n"):
        if not line.strip(): continue
        try: row = json.loads(line)
        except ValueError: die("index row is not JSON in " + path)
        if not isinstance(row, dict): die("index row is not an object in " + path)
        name, vers, ck = row.get("name"), row.get("vers"), row.get("cksum")
        if not (isinstance(name, str) and isinstance(vers, str) and isinstance(ck, str)): die("index row without name, vers, cksum in " + path)
        if name != name.lower(): die("uppercase letters in an index row name are refused: " + name)
        if name != os.path.basename(path) or not VERS_RE.fullmatch(vers) or not SHA_RE.fullmatch(ck): die("bad index row in %s: %s %s" % (path, name, vers))
        crate = CRATE_PATH.format(name=name, vers=vers)
        if not safe(crate) or crate in expected: die("bad or duplicate crate path: " + crate)
        expected[crate] = ck
if not expected: die("the index names no crate")
if mode == "list":
    for p, h in sorted(expected.items()): print(h, p)
    sys.exit(0)
if set(expected) != crates: die(".crate files differ from the index rows: extra %r, missing %r" % (sorted(crates - set(expected)), sorted(set(expected) - crates)))
for crate, want in sorted(expected.items()):
    if sha(crate) != want: die("sha256 of %s differs from the cksum of its index row" % crate)
print("crates tree verified: %d index files, %d crates, manifest present" % (len(index_files), len(crates)))
PY
