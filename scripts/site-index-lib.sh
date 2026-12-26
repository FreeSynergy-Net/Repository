# shellcheck shell=bash disable=SC2034
# Helpers of fetch-site.sh, verify-site.sh and assemble-site.sh (sourced, never run). They READ the signed indexes of the site and print the names
# and hashes those indexes give; every name passes safe_rel first. Nothing here trusts a directory listing: what exists is what a signed index names.
# Data (ONE place): the apt suites that may exist, the rpm channel, the files at the top of the site that make-site.sh and publish.yml write.
FS_APT_SUITES="stable testing"
FS_RPM_CHANNEL="stable"
FS_APT_TOP="freesynergy-archive-keyring.pgp freesynergy-archive-keyring.asc freesynergy.sources"
FS_RPM_TOP="freesynergy.repo RPM-GPG-KEY-freesynergy freesynergy-release.noarch.rpm"
FS_SITE_TOP="index.html"
FS_MAX_INDEX_BYTES=$((1024 * 1024 * 1024)) # bound for one decompressed index (primary.xml): generous but finite

fs_die() { echo "error: $*" >&2; exit 1; }

# safe_rel PATH: a relative path of plain name characters, no empty, `.` or `..` part, not absolute. Exit 1 otherwise.
safe_rel() {
  local p=$1 part
  [[ $p =~ ^[A-Za-z0-9._+~-]+(/[A-Za-z0-9._+~-]+)*$ ]] || return 1
  IFS=/ read -r -a parts <<< "$p"
  for part in "${parts[@]}"; do [[ $part != . && $part != .. ]] || return 1; done
}

# hashlist DIR: the sha256 list of every regular file below DIR (sorted, paths relative to DIR). The same command is written inline in publish.yml.
hashlist() { (cd "$1" && find . -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum); }

# only_plain DIR: refuse symlinks, hard links and special files (Pages refuses them, and a link could point out of the tree).
only_plain() {
  [[ -z $(find "$1" -type l -print -quit) ]] || fs_die "$1 contains a symlink: $(find "$1" -type l -print -quit)"
  [[ -z $(find "$1" ! -type f ! -type d -print -quit) ]] || fs_die "$1 contains a special file"
  [[ -z $(find "$1" -type f -links +1 -print -quit) ]] || fs_die "$1 contains a hard link"
}

# apt_release_entries RELEASE ALGO: "<hash> <size> <path>" of section ALGO (SHA256, SHA512) of a Release file; refuses an unsafe path.
apt_release_entries() {
  local line
  while IFS= read -r line; do
    read -r h s p <<< "$line"
    safe_rel "$p" || fs_die "unsafe path in Release ($2): $p"
    [[ $s =~ ^[0-9]+$ ]] || fs_die "bad size in Release ($2): $p"
    echo "$h $s $p"
  done < <(awk -v sec="$2:" '$0 == sec {s=1; next} /^[^ ]/ {s=0} s && NF==3 {print $1, $2, $3} s && NF!=3 {print "BAD"}' "$1")
}

# apt_packages_entries PACKAGES: "<sha256> <size> <pool path>" of every stanza; each must carry Filename, Size, SHA256 and lie below pool/.
apt_packages_entries() {
  local line
  while IFS= read -r line; do
    read -r h s fn <<< "$line"
    [[ $h =~ ^[0-9a-f]{64}$ && $s =~ ^[0-9]+$ && -n ${fn:-} ]] || fs_die "Packages stanza without Filename, Size or SHA256 in $1"
    if ! safe_rel "$fn" || [[ $fn != pool/* ]]; then fs_die "unsafe Filename in $1: $fn"; fi
    echo "$h $s $fn"
  done < <(awk 'BEGIN{RS=""; FS="\n"} {fn=""; sz=""; h=""; for(i=1;i<=NF;i++){ if($i ~ /^Filename: /) fn=substr($i,11); if($i ~ /^Size: /) sz=substr($i,7); if($i ~ /^SHA256: /) h=substr($i,9)} print h, sz, fn}' "$1")
}

# apt_suite_expected SUITE_DIR (below apt/dists): every file name below dists/<suite> that the VERIFIED Release names, plus the signature files and by-hash copies.
# RULE for every caller of these helpers: write their output to a file in the main shell first (`f > list`), never read them through `< <(...)` or a pipe:
# an error inside a process substitution would only end the subshell and the caller would go on with a cut list (fail open).
apt_suite_expected() {
  local d=$1 h s p algo l
  l=$(mktemp -p "${FS_TMP:?FS_TMP must be set}")
  printf '%s\n' InRelease Release Release.gpg
  apt_release_entries "$d/Release" SHA256 > "$l"
  while read -r h s p; do echo "$p"; done < "$l"
  if grep -q '^Acquire-By-Hash: yes$' "$d/Release"; then
    for algo in SHA256 SHA512; do
      apt_release_entries "$d/Release" "$algo" > "$l"
      while read -r h s p; do
        [[ $p == */* ]] || fs_die "by-hash for a file at the top of the suite is not expected: $p"
        echo "${p%/*}/by-hash/$algo/$h"
      done < "$l"
    done
  fi
}

# fs_decompress FILE OUT: one index file by its extension, bounded by FS_MAX_INDEX_BYTES (a bigger result is refused, not cut).
fs_decompress() {
  local tool
  case $1 in *.gz) tool=(gzip -dc) ;; *.xz) tool=(xz -dc) ;; *.zst) tool=(zstd -dcq) ;; *.bz2) tool=(bzip2 -dc) ;; *.xml) tool=(cat) ;; *) fs_die "unknown compression: $1" ;; esac
  "${tool[@]}" < "$1" | head -c "$((FS_MAX_INDEX_BYTES + 1))" > "$2" || fs_die "cannot decompress $1"
  [[ $(stat -c %s "$2") -le $FS_MAX_INDEX_BYTES ]] || fs_die "decompressed index is too big: $1"
}

# rpm_xml_entries repomd|primary FILE: "<sha256> <size or -> <type or -> <href>" per <data> (repomd) or per <package> (primary). Only sha256, no xml:base,
# every href safe; the parser reads files whose signature (repomd.xml) or hash (primary, checked against the signed repomd.xml) was checked BEFORE.
rpm_xml_entries() {
  python3 -I - "$1" "$2" <<'PY'
import re, sys, xml.etree.ElementTree as ET
kind, path = sys.argv[1], sys.argv[2]
SAFE = re.compile(r"[A-Za-z0-9._+~-]+(/[A-Za-z0-9._+~-]+)*")
def die(m): print("error: " + m, file=sys.stderr); sys.exit(1)
def local(tag): return tag.rsplit("}", 1)[-1]
def child(e, name):
    got = [c for c in e if local(c.tag) == name]
    if len(got) != 1: die("%s: element %s needs exactly one <%s>" % (path, local(e.tag), name))
    return got[0]
try: root = ET.parse(path).getroot()
except ET.ParseError as e: die("%s is not XML: %s" % (path, e))
want = "data" if kind == "repomd" else "package"
n = 0
for e in root.iter():
    if local(e.tag) != want: continue
    loc, ck = child(e, "location"), child(e, "checksum")
    if any(local(k) == "base" for k in loc.attrib): die("%s: xml:base is refused" % path)
    href = loc.attrib.get("href", "")
    if not SAFE.fullmatch(href) or any(p in (".", "..") for p in href.split("/")): die("%s: unsafe href %r" % (path, href))
    if ck.attrib.get("type") != "sha256" or not re.fullmatch(r"[0-9a-f]{64}", (ck.text or "").strip()): die("%s: checksum of %s is not sha256" % (path, href))
    if kind == "repomd":
        if not href.startswith("repodata/"): die("%s: data outside repodata/: %s" % (path, href))
        size, typ = "-", e.attrib.get("type", "")
        if not re.fullmatch(r"[a-z_]+", typ): die("%s: bad data type %r" % (path, typ))
    else:
        size, typ = child(e, "size").attrib.get("package", ""), "-"
        if not size.isdigit(): die("%s: package %s has no size" % (path, href))
    print((ck.text or "").strip(), size, typ, href); n += 1
if n == 0: die("%s names no %s" % (path, want))
PY
}
