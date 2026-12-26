#!/usr/bin/env bash
# Download parts of the LIVE site by its SIGNED index chain (never a directory listing): exactly the files a verified index names, each checked
# against its hash on arrival. Parts: apt (InRelease/Release.gpg -> Release -> Packages -> pool, plus the apt key and sources files), rpm
# (repomd.xml.asc -> repomd.xml -> primary -> packages, plus the repo file, the key and freesynergy-release.noarch.rpm), top (index.html),
# crates (MANIFEST.sha256 -> config.json and the sparse index files -> each .crate the index rows name; NOT signed: verify-crates.sh and the
# attestations carry its integrity). apt and rpm need --key and --fingerprint and are verified BEFORE any name in them is followed.
# A missing apt/ or rpm/ is an error (pre-condition: the first full publish was run once by a person). A missing crates/ (neither MANIFEST.sha256
# nor config.json) prints a notice and leaves no crates/ folder; a crates/ with config.json but without MANIFEST.sha256 is an error.
# Refused: redirects (any status but 200, and 404 only where named), a host other than the base, http, a name with `..`, `.`, an absolute path or other
# characters, more than MAX_FILES files or MAX_BYTES bytes in one run, a single file above the bound of its kind (MAX_FILE_BYTES), an existing non-empty OUTDIR.
# Usage: fetch-site.sh [--key KEY.asc --fingerprint FPR] BASE_URL OUTDIR PART...      (BASE_URL = https://host, no path, no trailing slash)
#        fetch-site.sh --check-unchanged DIR BASE_URL      (the signed roots of DIR (InRelease per suite, absent suites, repomd.xml, index.html) still equal the live ones)
# Tests only: FS_FETCH_SITE_TEST_HTTP=1 also allows exactly http://127.0.0.1:<port>. No workflow sets it (scripts/check-crates-workflow.sh refuses the name).
set -euo pipefail
MAX_BYTES=$((2 * 1024 * 1024 * 1024)) # all files of one run together
MAX_FILES=20000                       # number of files of one run
# Bytes of ONE file by kind (data, ONE place; curl --max-filesize, so a bad live site cannot fill the runner with one file). The kind is read from the name.
declare -A MAX_FILE_BYTES=(
  [crate]=$((128 * 1024 * 1024))      # *.crate
  [deb]=$((512 * 1024 * 1024))        # *.deb
  [rpm]=$((512 * 1024 * 1024))        # *.rpm
  [meta]=$((256 * 1024 * 1024))       # everything else: Release, Packages, repodata, index rows, manifest, key and top files
)
file_kind() { case $1 in *.crate) echo crate ;; *.deb) echo deb ;; *.rpm) echo rpm ;; *) echo meta ;; esac; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$here/site-index-lib.sh"
key="" want="" check=""
while [[ ${1:-} == --* ]]; do
  case $1 in
    --key) key=${2:?}; shift 2 ;;
    --fingerprint) want=${2:?}; want=${want^^}; want=${want// /}; shift 2 ;;
    --check-unchanged) check=${2:?}; shift 2 ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
base=${1:?usage: fetch-site.sh [--key K --fingerprint F] BASE_URL OUTDIR PART...}
proto="=https"
if [[ ${FS_FETCH_SITE_TEST_HTTP:-} == 1 && $base =~ ^http://127\.0\.0\.1:[0-9]+$ ]]; then
  proto="=http"; echo "notice: TEST MODE (plain http to 127.0.0.1)" >&2
elif [[ ! $base =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?$ ]]; then
  fs_die "BASE_URL must be https://<host> without path or trailing slash: $base"
fi
FS_TMP=$(mktemp -d); export FS_TMP
trap 'gpgconf --homedir "$FS_TMP/gh" --kill gpg-agent >/dev/null 2>&1 || true; rm -rf "$FS_TMP"' EXIT
nfiles=0 nbytes=0

# get REL DEST [404ok]: one file; exit 1 (only with 404ok) when the server says 404; any other status but 200 is an error (redirects included).
get() {
  local rel=$1 dest=$2 code size kind bound
  safe_rel "$rel" || fs_die "unsafe path: $rel"
  nfiles=$((nfiles + 1))
  [[ $nfiles -le $MAX_FILES ]] || fs_die "too many files (more than $MAX_FILES)"
  mkdir -p "$(dirname "$dest")" || fs_die "cannot create the folder of $dest"
  kind=$(file_kind "$rel"); bound=${MAX_FILE_BYTES[$kind]}; [[ $((MAX_BYTES - nbytes + 1)) -ge $bound ]] || bound=$((MAX_BYTES - nbytes + 1))
  code=$(curl --proto "$proto" --proto-redir "$proto" --max-redirs 0 -sS --retry 3 --connect-timeout 20 --max-time 900 \
    --max-filesize "$bound" -o "$dest.part" -w '%{http_code}' "$base/$rel" < /dev/null) || { rm -f "$dest.part"; fs_die "download failed: $rel"; }
  if [[ $code == 404 && ${3:-} == 404ok ]]; then rm -f "$dest.part"; nfiles=$((nfiles - 1)); return 1; fi
  [[ $code == 200 ]] || { rm -f "$dest.part"; fs_die "HTTP $code for $rel (only 200 is accepted; redirects are refused)"; }
  size=$(stat -c %s "$dest.part"); nbytes=$((nbytes + size))
  [[ $nbytes -le $MAX_BYTES ]] || fs_die "too many bytes (more than $MAX_BYTES)"
  mv "$dest.part" "$dest" || fs_die "cannot write $dest"
}
# check_hash FILE ALGO HEX [SIZE]
check_hash() {
  local tool
  case $2 in SHA256) tool=sha256sum ;; SHA512) tool=sha512sum ;; *) fs_die "algorithm $2" ;; esac
  [[ $($tool "$1" | cut -d' ' -f1) == "$3" ]] || fs_die "$2 mismatch: ${1#"$out"/}"
  [[ -z ${4:-} || $(stat -c %s "$1") == "$4" ]] || fs_die "size mismatch: ${1#"$out"/}"
}
# fetch REL ALGO HEX [SIZE]: get + check_hash; a file already fetched (same name named twice) is only checked again.
fetch() { [[ -f $out/$1 ]] || get "$1" "$out/$1"; check_hash "$out/$1" "$2" "$3" "${4:-}"; }

keyring() {
  [[ -n $key && -n $want ]] || fs_die "parts apt and rpm need --key and --fingerprint"
  [[ -f $FS_TMP/kr.pgp ]] && return 0
  mkdir -m 700 "$FS_TMP/gh"
  gpg --homedir "$FS_TMP/gh" --batch -q --dearmor --output "$FS_TMP/kr.pgp" < "$key"
}
# sig_ok LABEL gpgv-args...: GOODSIG and VALIDSIG, none of the bad statuses, primary key of every VALIDSIG == the pinned fingerprint.
sig_ok() {
  local label=$1 st p; shift
  st=$(gpgv --homedir "$FS_TMP/gh" --keyring "$FS_TMP/kr.pgp" --status-fd=1 "$@" 2> /dev/null || true)
  if grep -q -E '^\[GNUPG:\] (EXPKEYSIG|EXPSIG|REVKEYSIG|BADSIG|ERRSIG|NO_PUBKEY)( |$)' <<< "$st" || ! grep -q '^\[GNUPG:\] GOODSIG ' <<< "$st"; then
    fs_die "signature of $label is not a good signature of the pinned key"
  fi
  p=$(awk '$1=="[GNUPG:]" && $2=="VALIDSIG" {print toupper($12)}' <<< "$st" | sort -u)
  [[ $p == "$want" ]] || fs_die "$label is signed by primary key '$p', not by the pinned $want"
}
verify_apt_sigs() { # SUITE_DIR (local): both signatures, and InRelease text == Release
  sig_ok "$1/InRelease" --output "$FS_TMP/inrelease.txt" "$1/InRelease"
  sig_ok "$1/Release.gpg" "$1/Release.gpg" "$1/Release"
  cmp -s <(cat "$FS_TMP/inrelease.txt"; echo) <(cat "$1/Release"; echo) || fs_die "InRelease text differs from Release in $1"
}

fetch_apt() {
  local s d n=0 h sz p algo
  keyring
  for s in $FS_APT_SUITES; do
    d=apt/dists/$s
    get "$d/InRelease" "$out/$d/InRelease" 404ok || { echo "suite $s: not on the live site"; continue; }
    get "$d/Release" "$out/$d/Release"; get "$d/Release.gpg" "$out/$d/Release.gpg"
    verify_apt_sigs "$out/$d"
    n=$((n + 1))
    apt_release_entries "$out/$d/Release" SHA256 > "$FS_TMP/l256"
    [[ -s $FS_TMP/l256 ]] || fs_die "$d/Release has no SHA256 section"
    while read -r h sz p; do fetch "$d/$p" SHA256 "$h" "$sz"; done < "$FS_TMP/l256"
    apt_release_entries "$out/$d/Release" SHA512 > "$FS_TMP/l512"
    while read -r h sz p; do
      [[ -f $out/$d/$p ]] || fs_die "$d/Release names $p under SHA512 but not under SHA256"
      check_hash "$out/$d/$p" SHA512 "$h" "$sz"
    done < "$FS_TMP/l512"
    if grep -q '^Acquire-By-Hash: yes$' "$out/$d/Release"; then
      for algo in SHA256 SHA512; do
        if [[ $algo == SHA256 ]]; then cp "$FS_TMP/l256" "$FS_TMP/lbh"; else cp "$FS_TMP/l512" "$FS_TMP/lbh"; fi
        while read -r h sz p; do fetch "$d/${p%/*}/by-hash/$algo/$h" "$algo" "$h" "$sz"; done < "$FS_TMP/lbh"
      done
    fi
    while read -r h sz p; do
      [[ $p == */Packages ]] || continue
      apt_packages_entries "$out/$d/$p" > "$FS_TMP/lpk"
      while read -r h sz p; do fetch "apt/$p" SHA256 "$h" "$sz"; done < "$FS_TMP/lpk"
    done < "$FS_TMP/l256"
  done
  [[ $n -gt 0 ]] || fs_die "apt/ is missing on the live site (no suite of: $FS_APT_SUITES). Pre-condition: the first full publish run was done once by a person"
  for p in $FS_APT_TOP; do get "apt/$p" "$out/apt/$p"; done
  echo "apt: $n suite(s) fetched and checked against their signed Release"
}

fetch_rpm() {
  local d=rpm/$FS_RPM_CHANNEL h sz t p prim=""
  keyring
  get "$d/repodata/repomd.xml" "$out/$d/repodata/repomd.xml" 404ok || fs_die "rpm/ is missing on the live site ($d/repodata/repomd.xml: 404). Pre-condition: the first full publish run was done once by a person"
  get "$d/repodata/repomd.xml.asc" "$out/$d/repodata/repomd.xml.asc"
  "$here/verify-repomd.sh" "$key" "$want" "$out/$d/repodata/repomd.xml" "$out/$d/repodata/repomd.xml.asc" || fs_die "repomd.xml signature check failed"
  rpm_xml_entries repomd "$out/$d/repodata/repomd.xml" > "$FS_TMP/lmd"
  while read -r h sz t p; do
    fetch "$d/$p" SHA256 "$h"
    if [[ $t == primary ]]; then [[ -z $prim ]] || fs_die "repomd.xml names two primary files"; prim=$p; fi
  done < "$FS_TMP/lmd"
  [[ -n $prim ]] || fs_die "repomd.xml names no primary file"
  fs_decompress "$out/$d/$prim" "$FS_TMP/primary.xml"
  rpm_xml_entries primary "$FS_TMP/primary.xml" > "$FS_TMP/lpr"
  while read -r h sz t p; do fetch "$d/$p" SHA256 "$h" "$sz"; done < "$FS_TMP/lpr"
  for p in $FS_RPM_TOP; do get "rpm/$p" "$out/rpm/$p"; done
  echo "rpm: channel $FS_RPM_CHANNEL fetched and checked against its signed repomd.xml ($(wc -l < "$FS_TMP/lpr") packages)"
}

fetch_crates() {
  local h p
  if ! get crates/MANIFEST.sha256 "$out/crates/MANIFEST.sha256" 404ok; then
    get crates/config.json "$out/crates/config.json" 404ok && fs_die "crates/ has config.json but no MANIFEST.sha256 on the live site"
    rmdir "$out/crates" 2> /dev/null || true
    echo "notice: crates/ is not on the live site (nothing to carry along)"; return 0
  fi
  "$here/verify-crates.sh" --manifest "$out/crates" > "$FS_TMP/lmf"
  while read -r h p; do fetch "crates/$p" SHA256 "$h"; done < "$FS_TMP/lmf"
  "$here/verify-crates.sh" --list "$out/crates" > "$FS_TMP/lcr"
  while read -r h p; do fetch "crates/$p" SHA256 "$h"; done < "$FS_TMP/lcr"
  "$here/verify-crates.sh" "$out/crates"
}

if [[ -n $check ]]; then
  # The signed roots of an earlier fetch must still be the live ones (a deploy between fetch and deploy would otherwise be undone).
  out=$FS_TMP/now
  for s in $FS_APT_SUITES; do
    r=apt/dists/$s/InRelease
    if [[ -f $check/$r ]]; then get "$r" "$out/$r"; cmp -s "$out/$r" "$check/$r" || fs_die "the live $r changed since it was verified"
    elif get "$r" "$out/$r" 404ok; then fs_die "the live site has a new suite $s since it was verified"; fi
  done
  for r in "rpm/$FS_RPM_CHANNEL/repodata/repomd.xml" "$FS_SITE_TOP"; do get "$r" "$out/$r"; cmp -s "$out/$r" "$check/$r" || fs_die "the live $r changed since it was verified"; done
  echo "the signed roots of $check are still the live ones"; exit 0
fi
out=${2:?usage: fetch-site.sh [--key K --fingerprint F] BASE_URL OUTDIR PART...}; shift 2
[[ $# -ge 1 ]] || fs_die "name at least one part (apt rpm top crates)"
mkdir -p "$out"; [[ -z $(ls -A "$out") ]] || fs_die "OUTDIR $out is not empty"
out=$(cd "$out" && pwd)
for part in "$@"; do
  case $part in
    apt) fetch_apt ;;
    rpm) fetch_rpm ;;
    top) for p in $FS_SITE_TOP; do get "$p" "$out/$p"; done ;;
    crates) fetch_crates ;;
    *) fs_die "unknown part: $part (apt rpm top crates)" ;;
  esac
done
only_plain "$out"
echo "fetched $nfiles file(s), $nbytes byte(s) from $base into $out"
