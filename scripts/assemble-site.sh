#!/usr/bin/env bash
# Assemble ONE site from the verified signed site (apt/, rpm/, top files) and a verified crates tree (new crates/). The signed part goes in
# BYTE-IDENTICAL: its recursive sha256 list after assembling must equal the list before, and (with --signed-sha) that list must be the one the
# verifying job recorded (sha256 of the list, a job output). The same for crates/ (--crates-sha). Only plain files and folders; OUT must not exist.
# Usage: assemble-site.sh [--signed-sha SHA] [--crates-sha SHA] SIGNED_DIR CRATES_DIR OUT
#        assemble-site.sh --list-sha DIR      prints the sha256 of the recursive sha256 list of DIR (what the verifying jobs record)
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$here/site-index-lib.sh"
if [[ ${1:-} == --list-sha ]]; then only_plain "${2:?}"; hashlist "$2" | sha256sum | cut -d' ' -f1; exit 0; fi
ssha="" csha=""
while [[ ${1:-} == --* ]]; do
  case $1 in --signed-sha) ssha=${2:?}; shift 2 ;; --crates-sha) csha=${2:?}; shift 2 ;; *) echo "unknown option $1" >&2; exit 2 ;; esac
done
signed=${1:?usage: assemble-site.sh [--signed-sha S] [--crates-sha C] SIGNED_DIR CRATES_DIR OUT}; crates=${2:?}; out=${3:?}
for d in "$signed" "$crates"; do [[ -d $d ]] || fs_die "$d is not a folder"; only_plain "$d"; done
[[ ! -e $out && ! -L $out ]] || fs_die "$out already exists"
[[ ! -e $signed/crates ]] || fs_die "the signed site already holds crates/"
FS_TMP=$(mktemp -d); export FS_TMP; trap 'rm -rf "$FS_TMP"' EXIT
hashlist "$signed" > "$FS_TMP/signed.before"
hashlist "$crates" > "$FS_TMP/crates.before"
[[ -s $FS_TMP/signed.before && -s $FS_TMP/crates.before ]] || fs_die "an input is empty"
for x in signed:"$ssha" crates:"$csha"; do
  name=${x%%:*} want=${x#*:}
  [[ -z $want ]] && continue
  [[ $want =~ ^[0-9a-f]{64}$ ]] || fs_die "--$name-sha is not a sha256"
  [[ $(sha256sum < "$FS_TMP/$name.before" | cut -d' ' -f1) == "$want" ]] || fs_die "the $name tree is not the one that was verified (sha256 list differs)"
done
mkdir -p "$out/crates"
cp -a "$signed/." "$out/"
cp -a "$crates/." "$out/crates/"
only_plain "$out"
# after: the site without crates/ is byte for byte the signed site; crates/ is byte for byte the crates tree
(cd "$out" && find . -path ./crates -prune -o -type f -print0 | LC_ALL=C sort -z | xargs -0 -r sha256sum) > "$FS_TMP/signed.after"
hashlist "$out/crates" > "$FS_TMP/crates.after"
cmp -s "$FS_TMP/signed.before" "$FS_TMP/signed.after" || { diff "$FS_TMP/signed.before" "$FS_TMP/signed.after" | head -5 >&2; fs_die "apt/, rpm/ or a top file changed while assembling"; }
cmp -s "$FS_TMP/crates.before" "$FS_TMP/crates.after" || fs_die "crates/ changed while assembling"
echo "site assembled in $out: signed part byte-identical ($(wc -l < "$FS_TMP/signed.after") files, list $(sha256sum < "$FS_TMP/signed.after" | cut -d' ' -f1)), crates/ $(wc -l < "$FS_TMP/crates.after") files"
