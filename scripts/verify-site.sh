#!/usr/bin/env bash
# Verify a fetched copy of the signed site (apt/, rpm/ and the top files) against its OWN signed indexes and the pinned key, and check that it holds
# EXACTLY the files those indexes name (no extra file, no missing file, no link):
#   apt: every suite below apt/dists is one of FS_APT_SUITES and passes verify-apt.sh (signatures, Release -> Packages(.gz/.xz) -> each .deb);
#   rpm: verify-repomd.sh (repomd.xml.asc, pinned key), each hash of repomd.xml, each package hash and size of primary, check-rpm-signed.sh on every .rpm;
#   top: index.html, the apt key and sources files and rpm/freesynergy.repo must equal what make-site.sh makes from the verified tree and the key;
#        rpm/RPM-GPG-KEY-freesynergy must equal what pubkey.sh exports; rpm/freesynergy-release.noarch.rpm must be signed and equal the one in the channel.
# No crates/ here (it is checked by verify-crates.sh). Needs gpg, gpgv, rpm, python3, sha256sum, gzip, xz (zstd for a .zst primary).
# Usage: verify-site.sh KEY.asc FPR BASE_URL SITE       (KEY.asc = output of pubkey.sh; BASE_URL as for make-site.sh, e.g. https://repository.freesynergy.net/apt/)
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck disable=SC1091
source "$here/site-index-lib.sh"
key=${1:?usage: verify-site.sh KEY.asc FPR BASE_URL SITE}; want=${2:?}; base=${3:?}; site=${4:?}
want=${want^^}; want=${want// /}
[[ -d $site ]] || fs_die "$site is not a folder"
site=$(cd "$site" && pwd)
FS_TMP=$(mktemp -d); export FS_TMP
trap 'rm -rf "$FS_TMP"' EXIT
only_plain "$site"
[[ -d $site/apt/dists ]] || fs_die "apt/ is missing (pre-condition: the first full publish run was done once by a person)"
[[ -f $site/rpm/$FS_RPM_CHANNEL/repodata/repomd.xml ]] || fs_die "rpm/ is missing (pre-condition: the first full publish run was done once by a person)"
[[ ! -e $site/crates ]] || fs_die "$site holds crates/ (not part of the signed site)"
exp=$FS_TMP/expected; : > "$exp"

# --- apt
n=0
for d in "$site"/apt/dists/*; do
  s=${d##*/}
  [[ -d $d && " $FS_APT_SUITES " == *" $s "* ]] || fs_die "unknown entry below apt/dists: $s"
  "$here/verify-apt.sh" --fingerprint "$want" "$site/apt" "$s" "$key" || fs_die "apt suite $s failed verification"
  apt_suite_expected "$d" > "$FS_TMP/suite"
  sed "s|^|apt/dists/$s/|" "$FS_TMP/suite" >> "$exp"
  apt_release_entries "$d/Release" SHA256 > "$FS_TMP/l256"
  while read -r _ _ p; do
    [[ $p == */Packages ]] || continue
    apt_packages_entries "$d/$p" > "$FS_TMP/lpk"
    while read -r _ _ fn; do echo "apt/$fn" >> "$exp"; done < "$FS_TMP/lpk"
  done < "$FS_TMP/l256"
  n=$((n + 1))
done
[[ $n -gt 0 ]] || fs_die "apt/dists holds no suite"
for p in $FS_APT_TOP; do echo "apt/$p" >> "$exp"; done

# --- rpm
ch=$site/rpm/$FS_RPM_CHANNEL
"$here/verify-repomd.sh" "$key" "$want" "$ch/repodata/repomd.xml" "$ch/repodata/repomd.xml.asc" || fs_die "repomd.xml signature check failed"
printf 'rpm/%s/repodata/repomd.xml\nrpm/%s/repodata/repomd.xml.asc\n' "$FS_RPM_CHANNEL" "$FS_RPM_CHANNEL" >> "$exp"
rpm_xml_entries repomd "$ch/repodata/repomd.xml" > "$FS_TMP/lmd"
prim=""
while read -r h _ t p; do
  [[ -f $ch/$p && $(sha256sum "$ch/$p" | cut -d' ' -f1) == "$h" ]] || fs_die "missing or sha256 mismatch: rpm/$FS_RPM_CHANNEL/$p"
  echo "rpm/$FS_RPM_CHANNEL/$p" >> "$exp"
  if [[ $t == primary ]]; then [[ -z $prim ]] || fs_die "repomd.xml names two primary files"; prim=$p; fi
done < "$FS_TMP/lmd"
[[ -n $prim ]] || fs_die "repomd.xml names no primary file"
fs_decompress "$ch/$prim" "$FS_TMP/primary.xml"
rpm_xml_entries primary "$FS_TMP/primary.xml" > "$FS_TMP/lpr"
rpm --dbpath "$FS_TMP/rdb" --import "$key"
while read -r h sz _ p; do
  f=$ch/$p
  [[ -f $f && $(sha256sum "$f" | cut -d' ' -f1) == "$h" && $(stat -c %s "$f") == "$sz" ]] || fs_die "missing, size or sha256 mismatch: rpm/$FS_RPM_CHANNEL/$p"
  "$here/check-rpm-signed.sh" --dbpath "$FS_TMP/rdb" "$f" || fs_die "rpm/$FS_RPM_CHANNEL/$p is not signed by the pinned key"
  echo "rpm/$FS_RPM_CHANNEL/$p" >> "$exp"
done < "$FS_TMP/lpr"
for p in $FS_RPM_TOP; do echo "rpm/$p" >> "$exp"; done

# --- top files: made again from the verified tree and the key, then compared byte for byte
mkdir "$FS_TMP/r"; ln -s "$site/apt/dists" "$FS_TMP/r/dists"; ln -s "$site/apt/pool" "$FS_TMP/r/pool"
"$here/make-site.sh" "$FS_TMP/r" "$FS_TMP/regen" "$key" "$base" "$want" > /dev/null || fs_die "make-site.sh refused the key or the base URL"
for p in $FS_SITE_TOP apt/freesynergy-archive-keyring.pgp apt/freesynergy-archive-keyring.asc apt/freesynergy.sources rpm/freesynergy.repo; do
  cmp -s "$FS_TMP/regen/$p" "$site/$p" || fs_die "$p differs from what make-site.sh makes from the verified tree and the pinned key"
done
"$here/pubkey.sh" "$key" "$want" "$FS_TMP/rpmkey.asc"
cmp -s "$FS_TMP/rpmkey.asc" "$site/rpm/RPM-GPG-KEY-freesynergy" || fs_die "rpm/RPM-GPG-KEY-freesynergy is not the pinned key"
"$here/check-rpm-signed.sh" --dbpath "$FS_TMP/rdb" "$site/rpm/freesynergy-release.noarch.rpm" || fs_die "rpm/freesynergy-release.noarch.rpm is not signed by the pinned key"
rel=(); for f in "$ch"/freesynergy-release-*.noarch.rpm; do [[ -f $f ]] && rel+=("$f"); done
[[ ${#rel[@]} == 1 ]] || fs_die "the channel must hold exactly one freesynergy-release package, found ${#rel[@]}"
cmp -s "${rel[0]}" "$site/rpm/freesynergy-release.noarch.rpm" || fs_die "rpm/freesynergy-release.noarch.rpm differs from the one in the signed channel"
echo "$FS_SITE_TOP" >> "$exp"

# --- exactly these files: every name must be safe, nothing extra, nothing missing
while read -r p; do safe_rel "$p" || fs_die "unsafe name in an index: $p"; done < "$exp"
LC_ALL=C sort -u "$exp" > "$FS_TMP/exp.sorted"
(cd "$site" && find . -type f -printf '%P\n') | LC_ALL=C sort > "$FS_TMP/act.sorted"
extra=$(LC_ALL=C comm -13 "$FS_TMP/exp.sorted" "$FS_TMP/act.sorted" | head -5)
[[ -z $extra ]] || fs_die "file(s) not named by a signed index (no extra file): $(paste -sd' ' <<< "$extra")"
missing=$(LC_ALL=C comm -23 "$FS_TMP/exp.sorted" "$FS_TMP/act.sorted" | head -5)
[[ -z $missing ]] || fs_die "file(s) named by an index are missing: $(paste -sd' ' <<< "$missing")"
echo "site verified: $n apt suite(s), $(wc -l < "$FS_TMP/lpr") rpm package(s), $(wc -l < "$FS_TMP/act.sorted") files, all named by a signed index or made again from the pinned key"
