#!/usr/bin/env bash
# Self-test of the crates-only deploy path (fetch-site.sh, verify-site.sh, verify-crates.sh, verify-crate-attestations.sh, assemble-site.sh, the carry step of
# publish.yml and check-crates-workflow.sh) on a LOCAL fixture site built by the repo's own scripts (build-apt.sh, sign-apt.sh, sign-rpm.sh, build-rpm.sh,
# pubkey.sh, make-site.sh) with THROWAWAY keys, served by a local http server on 127.0.0.1 (FS_FETCH_SITE_TEST_HTTP=1: test mode of fetch-site.sh; no workflow
# sets it). `gh` is a fake that prints attestation JSON (no network). The scripts under test are a COPY of scripts/ next to FIXTURE allow-lists (data/crate-sources.toml,
# data/crate-import.toml of the copy), because the shipped lists are not the fixture; the shipped scripts read their lists at ../data of their own folder, so no switch is needed.
# Every refusal row must fail for the intended reason (the message is printed) and has a MUTANT: a COPY of the scripts made here with that one check removed
# by sed, which must turn the row green (or, for a path row, let the file leave the tree). The shipped scripts carry no test switch.
# Temporary files: below TMPDIR (set it outside /tmp, e.g. TMPDIR=/srv/.../tmp scripts/test_crates_only.sh). Needs gpg, gpgv, curl, python3 (+yaml), rpm,
# rpmbuild, rpmsign, createrepo_c, apt-ftparchive, dpkg-deb or ar, xz, gzip; without them: SKIPPED (red in CI).
# shellcheck disable=SC2015,SC2016,SC2086
set -uo pipefail
export LC_ALL=C
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
wfdir=$here/../.github/workflows
missing=()
for t in gpg gpgv curl python3 rpm rpmbuild rpmsign createrepo_c apt-ftparchive xz gzip sha256sum; do command -v "$t" > /dev/null || missing+=("$t"); done
command -v dpkg-deb > /dev/null || command -v ar > /dev/null || missing+=("dpkg-deb/ar")
python3 -c 'import yaml' 2> /dev/null || missing+=("python3-yaml")
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "SKIPPED ALL: missing ${missing[*]}"; [[ -z ${CI:-} ]] || { echo "FAIL tools missing in CI"; exit 1; }; exit 0
fi
T=$(mktemp -d); export TMPDIR=$T/tmp; mkdir "$TMPDIR"
export GNUPGHOME=$T/gh1
srv=""
cleanup() { [[ -n $srv ]] && kill "$srv" 2> /dev/null; for h in "$T/gh1" "$T/gh2"; do gpgconf --homedir "$h" --kill gpg-agent > /dev/null 2>&1 || true; done; rm -rf "$T"; }
trap cleanup EXIT
fails=0
pass() { echo "ok   $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }
BASE=https://repository.example.invalid/apt/

# --- throwaway keys (no passphrase), test packages ---------------------------------------------------------------
genkey() { mkdir -m 700 "$1"; printf 'Key-Type: EDDSA\nKey-Curve: ed25519\nKey-Usage: sign\nName-Real: %s\nName-Email: t@example.org\nExpire-Date: 0\n%%no-protection\n%%commit\n' "$2" > "$1/spec"; GNUPGHOME=$1 gpg --batch -q --generate-key "$1/spec" 2> /dev/null; }
genkey "$T/gh1" fs-test-1; genkey "$T/gh2" fs-test-2
FPR=$(gpg --batch --list-keys --with-colons | awk -F: '/^fpr:/ {print $10; exit}')
FPR2=$(GNUPGHOME=$T/gh2 gpg --batch --list-keys --with-colons | awk -F: '/^fpr:/ {print $10; exit}')
gpg --batch --armor --export "$FPR" > "$T/raw.asc"
"$here/pubkey.sh" "$T/raw.asc" "$FPR" "$T/key.asc"
KEY=$T/key.asc
mkdeb() { # outdir name version arch
  local d=$T/mk.$2.$3; mkdir -p "$d/pkg/DEBIAN" "$d/pkg/usr/share/$2" "$1"
  printf 'Package: %s\nVersion: %s\nArchitecture: %s\nMaintainer: FreeSynergy test <t@example.org>\nDescription: self-test package\n' "$2" "$3" "$4" > "$d/pkg/DEBIAN/control"
  echo "payload $3" > "$d/pkg/usr/share/$2/file"
  if command -v dpkg-deb > /dev/null; then dpkg-deb --build --root-owner-group "$d/pkg" "$1/$2_$3_$4.deb" > /dev/null
  else (cd "$d/pkg/DEBIAN" && tar --owner=0 --group=0 -czf "$d/control.tar.gz" ./control); (cd "$d/pkg" && tar --owner=0 --group=0 --exclude=./DEBIAN -czf "$d/data.tar.gz" .)
    echo '2.0' > "$d/debian-binary"; (cd "$d" && ar rc "$1/$2_$3_$4.deb" debian-binary control.tar.gz data.tar.gz); fi
}
mkrpm() { # outdir name version
  printf 'Name: %s\nVersion: %s\nRelease: 1\nSummary: t\nLicense: MIT\nBuildArch: noarch\n%%description\nt\n%%files\n' "$2" "$3" > "$T/$2.spec"
  rpmbuild -bb --define "_topdir $T/rb" "$T/$2.spec" > /dev/null 2>&1 && cp "$T/rb/RPMS/noarch/$2-$3-1.noarch.rpm" "$1/"
}

# --- the fixture site, made like publish.yml makes it -------------------------------------------------------------
echo "== fixture"
mkdeb "$T/debs-s" foo 1.0 amd64; mkdeb "$T/debs-s" bar 2.0 all; mkdeb "$T/debs-t" foo 1.1~pre1 amd64
"$here/build-apt.sh" --arch amd64,arm64 "$T/debs-s" stable "$T/repo" > /dev/null && "$here/build-apt.sh" --arch amd64,arm64 "$T/debs-t" testing "$T/repo" > /dev/null || { echo "FAIL fixture: build-apt.sh"; exit 1; }
for s in stable testing; do "$here/sign-apt.sh" --key "$FPR" "$T/repo" "$s" > /dev/null || { echo "FAIL fixture: sign-apt.sh"; exit 1; }; done
mkdir "$T/rpms"; mkrpm "$T/rpms" fs-demo 1.0 && mkrpm "$T/rpms" freesynergy-release 0.0.1 || { echo "FAIL fixture: rpmbuild"; exit 1; }
{ "$here/sign-rpm.sh" --key "$FPR" packages "$T/rpms" && "$here/build-rpm.sh" "$T/rpms" stable "$T/rt" && "$here/sign-rpm.sh" --key "$FPR" repo "$T/rt/rpm/stable"; } > /dev/null 2>&1 || { echo "FAIL fixture: rpm signing or index"; exit 1; }
"$here/pubkey.sh" "$T/raw.asc" "$FPR" "$T/rt/rpm/RPM-GPG-KEY-freesynergy"
cp "$T"/rt/rpm/stable/freesynergy-release-*.noarch.rpm "$T/rt/rpm/freesynergy-release.noarch.rpm"
"$here/make-site.sh" "$T/repo" "$T/site" "$KEY" "$BASE" "$FPR" > /dev/null || { echo "FAIL fixture: make-site.sh"; exit 1; }
mkdir -p "$T/site/rpm"; cp -a "$T/rt/rpm/." "$T/site/rpm/"
# crates tree as index-nightly makes it: config.json, MANIFEST.sha256, sparse index files, crates/<name>/<name>-<vers>.crate
C=$T/crates; mkdir -p "$C/fs/-l" "$C/3/a" "$C/crates/fs-lib" "$C/crates/abc"
printf '{"dl":"https://repository.example.invalid/crates/{crate}/{crate}-{version}.crate"}\n' > "$C/config.json"
for v in 1.0.0 1.1.0; do echo "crate fs-lib $v" > "$C/crates/fs-lib/fs-lib-$v.crate"; done; echo "crate abc 0.1.0" > "$C/crates/abc/abc-0.1.0.crate"
row() { printf '{"name":"%s","vers":"%s","deps":[],"cksum":"%s","features":{},"yanked":false}\n' "$1" "$2" "$(sha256sum "$C/crates/$1/$1-$2.crate" | cut -d' ' -f1)"; }
{ row fs-lib 1.0.0; row fs-lib 1.1.0; } > "$C/fs/-l/fs-lib"; row abc 0.1.0 > "$C/3/a/abc"
SIGNER=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; IMPORT_COMMIT=cccccccccccccccccccccccccccccccccccccccc
mkmanifest() { (cd "$1" && find . -type f ! -name '*.crate' ! -name MANIFEST.sha256 | sed 's|^\./||' | LC_ALL=C sort | while read -r f; do printf '%s  %s\n' "$(sha256sum "$f" | cut -d' ' -f1)" "$f"; done) > "$1/MANIFEST.sha256"; }
clsline() { # TREE NAME VERS CLASS [PROVENANCE]: one line of crates-class.tsv for a crate file that exists in TREE
  local p=${5:-}; [[ -n $p ]] || { [[ $4 == attested ]] && p=https://github.com/FreeSynergy-Net/$2#v$3#$SIGNER || p=import:$IMPORT_COMMIT; }
  printf '%s\t%s\t%s\t%s\t%s\n' "$2" "$3" "$4" "$(sha256sum "$1/crates/$2/$2-$3.crate" | cut -d' ' -f1)" "$p" >> "$1/crates-class.tsv"
}
addcrate() { # TREE NAME VERS CLASS [PROVENANCE]: a new crate (file, index row, class line); the manifest is made again
  local d=$1 n=$2 v=$3 ip
  mkdir -p "$d/crates/$n"; echo "crate $n $v" > "$d/crates/$n/$n-$v.crate"
  case ${#n} in 3) ip=3/${n:0:1}/$n ;; *) ip=${n:0:2}/${n:2:2}/$n ;; esac
  mkdir -p "$d/$(dirname "$ip")"
  printf '{"name":"%s","vers":"%s","deps":[],"cksum":"%s","features":{},"yanked":false}\n' "$n" "$v" "$(sha256sum "$d/crates/$n/$n-$v.crate" | cut -d' ' -f1)" >> "$d/$ip"
  clsline "$d" "$n" "$v" "${@:4}"; mkmanifest "$d"
}
: > "$C/crates-class.tsv"; clsline "$C" fs-lib 1.0.0 attested; clsline "$C" fs-lib 1.1.0 attested; clsline "$C" abc 0.1.0 attested
mkmanifest "$C"
# fixture allow-lists (the real files ship empty): fs-lib, abc, dualx may be attested; old-kernel 0.5.0 is a listed import, dualx 0.1.0, 0.2.0 and 0.9.0-rc.1 are listed imports of a name that is ALSO on the
# source list (the deliberate overlap behind the "one version, one class" row, the row that a listed name may be imported at old versions and the semver order rows), old-bad 0.1.0 is listed with another hash
shaof() { echo "crate $1 $2" | sha256sum | cut -d' ' -f1; }
mkdir -p "$T/fx/data"
{ for n in fs-lib abc dualx; do printf '[[crate]]\nname = "%s"\nrepository = "https://github.com/FreeSynergy-Net/%s"\n\n' "$n" "$n"; done; } > "$T/fx/data/crate-sources.toml"
{ for x in "old-kernel 0.5.0 $(shaof old-kernel 0.5.0)" "dualx 0.1.0 $(shaof dualx 0.1.0)" "dualx 0.2.0 $(shaof dualx 0.2.0)" "dualx 0.9.0-rc.1 $(shaof dualx 0.9.0-rc.1)" "old-bad 0.1.0 $(shaof old-bad 9.9.9)"; do
    set -- $x; printf '[[crate]]\nname = "%s"\nversion = "%s"\nsha256 = "%s"\n\n' "$1" "$2" "$3"; done; } > "$T/fx/data/crate-import.toml"
printf '[[signer]]\nsha = "%s"\n' "$SIGNER" > "$T/fx/data/accepted-signers.toml"
cp -a "$here" "$T/fx/scripts"; FXS=$T/fx/scripts
# the live site = the signed site + crates/
mkdir "$T/live"; cp -a "$T/site/." "$T/live/"; mkdir "$T/live/crates"; cp -a "$C/." "$T/live/crates/"
pass "fixture built by build-apt.sh, sign-apt.sh, rpmbuild + sign-rpm.sh + build-rpm.sh, pubkey.sh, make-site.sh ($(find "$T/live" -type f | wc -l) files)"

# --- local server (127.0.0.1, random port); a file .redirect names ONE path that answers 302 to another host ------------
mkdir "$T/www" "$T/srvbin"
cat > "$T/srvbin/server.py" << 'PY'
import functools, http.server, os, sys
root, port_file = sys.argv[1], sys.argv[2]
class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        rp = os.path.join(root, ".redirect")
        if os.path.exists(rp) and self.path == open(rp).read().strip():
            self.send_response(302); self.send_header("Location", "http://127.0.0.2:9/elsewhere"); self.end_headers(); return
        return super().do_GET()
s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(H, directory=root))
open(port_file + ".tmp", "w").write(str(s.server_address[1])); os.rename(port_file + ".tmp", port_file)
s.serve_forever()
PY
python3 -I "$T/srvbin/server.py" "$T/www" "$T/port" & srv=$!
for _ in $(seq 50); do [[ -s $T/port ]] && break; sleep 0.1; done
[[ -s $T/port ]] || { echo "FAIL local server did not start"; exit 1; }
URL=http://127.0.0.1:$(cat "$T/port")
export FS_FETCH_SITE_TEST_HTTP=1
serve() { find "$T/www" -mindepth 1 -delete; cp -a "$1/." "$T/www/"; } # serve DIR: the server now answers with the files of DIR
variant() { rm -rf "$T/v"; cp -a "$T/live" "$T/v"; } # a fresh copy of the live site in $T/v to change

# --- fake gh: `attestation verify FILE ...` prints JSON for the file (bad digest for names in $T/bad-digest, exit 1 for names in $T/bad-attest) -------
mkdir "$T/bin"; printf '%s\n' "FreeSynergy-Net/fs-lib 111" "FreeSynergy-Net/fs-other 222" > "$T/repo-ids"; : > "$T/api-fail"; export FS_ID_RETRY_SLEEP=0; : > "$T/bad-digest"; : > "$T/bad-attest"; : > "$T/gh-over"
cat > "$T/bin/gh" << F
#!/usr/bin/env bash
if [[ \$1 == api ]]; then echo "\$*" >> "$T/gh-api.log"; r=\${2#repos/}; nf=\$(grep "^\$r " "$T/api-fail" | cut -d' ' -f2); if [[ \${nf:-0} -gt 0 ]]; then grep -v "^\$r " "$T/api-fail" > "$T/api-fail.n"; echo "\$r \$((nf - 1))" >> "$T/api-fail.n"; mv "$T/api-fail.n" "$T/api-fail"; echo "HTTP 502 Bad Gateway" >&2; exit 1; fi; id=\$(grep "^\$r " "$T/repo-ids" | cut -d' ' -f2); id=\${id:-7000}; fn=\$(grep "^\$r " "$T/repo-ids" | cut -d' ' -f3); printf '%s\\t%s\\n' "\$id" "\${fn:-\$r}"; exit 0; fi
echo "\$*" >> "$T/gh.log"
[[ \$1 == attestation && \$2 == verify ]] || exit 9
f=\$3; n=\${f##*/}; d=\$(sha256sum "\$f" | cut -d' ' -f1); b=\${n%.crate}; vers=\${b##*-}; cname=\${b%-*}
repo=https://github.com/FreeSynergy-Net/\$cname; ref=refs/tags/v\$vers; sd=$SIGNER; subj=self; uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@refs/tags/v1.0.0
rid=\$(grep "^\${repo#https://github.com/} " "$T/repo-ids" | cut -d' ' -f2); rid=\${rid:-7000}
for kv in \$(grep "^\$n " "$T/gh-over" | cut -d' ' -f2-); do case \$kv in repo=*) repo=\${kv#repo=}; rid=\$(grep "^\${repo#https://github.com/} " "$T/repo-ids" | cut -d' ' -f2); rid=\${rid:-7000} ;; rid=*) rid=\${kv#rid=} ;; uri=*) uri=\${kv#uri=} ;; subj=*) subj=\${kv#subj=} ;; ref=*) ref=\${kv#ref=} ;; signer=*) sd=\${kv#signer=} ;; esac; done
grep -qxF "\$n" "$T/bad-attest" && { echo "no attestation" >&2; exit 1; }
grep -qxF "\$n" "$T/bad-digest" && d=0000000000000000000000000000000000000000000000000000000000000000
subjects=; IFS=, read -ra toks <<< "\$subj"
for t in "\${toks[@]}"; do case \$t in
  self) sub="{\\"name\\":\\"\$n\\",\\"digest\\":{\\"sha256\\":\\"\$d\\"}}" ;;
  sib:*) sf=\${t#sib:}; sub="{\\"name\\":\\"\$sf\\",\\"digest\\":{\\"sha256\\":\\"\$(sha256sum "\$(dirname "\$f")/\$sf" | cut -d' ' -f1)\\"}}" ;;
  bad:*) sf=\${t#bad:}; sub="{\\"name\\":\\"\$sf\\",\\"digest\\":{\\"sha256\\":\\"1111111111111111111111111111111111111111111111111111111111111111\\"}}" ;;
  ghost:*) sf=\${t#ghost:}; sub="{\\"name\\":\\"\$sf\\",\\"digest\\":{\\"sha256\\":\\"2222222222222222222222222222222222222222222222222222222222222222\\"}}" ;;
esac; subjects=\${subjects:+\$subjects,}\$sub; done
printf '[{"verificationResult":{"statement":{"predicateType":"https://slsa.dev/provenance/v1","subject":[%s]},"signature":{"certificate":{"issuer":"https://token.actions.githubusercontent.com","buildSignerURI":"%s","runnerEnvironment":"github-hosted","sourceRepositoryURI":"%s","sourceRepositoryIdentifier":"%s","sourceRepositoryRef":"%s","buildSignerDigest":"%s"}}}}]\n' "\$subjects" "\$uri" "\$repo" "\$rid" "\$ref" "\$sd"
F
chmod +x "$T/bin/gh"

# --- the steps under test; S = the scripts folder (the shipped one or a mutant copy) -----------------------------------
n=0
newout() { n=$((n + 1)); OUT=$T/o$n; }
c_signed() { newout; "$S/fetch-site.sh" --key "$KEY" --fingerprint "$FPR" "$URL" "$OUT" apt rpm top && "$S/verify-site.sh" "$KEY" "$FPR" "$BASE" "$OUT"; }
c_fetch() { newout; "$S/fetch-site.sh" --key "$KEY" --fingerprint "$FPR" "$URL" "$OUT" "$@"; }
c_verify() { "$S/verify-site.sh" "$KEY" "$FPR" "$BASE" "$1"; }
c_crates() { "$S/verify-crates.sh" "$1"; }
c_attest() { PATH=$T/bin:$PATH "$S/verify-crate-attestations.sh" "$1"; }
c_unchanged() { "$S/fetch-site.sh" --check-unchanged "$1" "$URL"; }
c_assemble() { rm -rf "$T/asm"; "$S/assemble-site.sh" --signed-sha "$3" --crates-sha "$4" "$1" "$2" "$T/asm"; }
c_carry() { # the carry step of job assemble in publish.yml (extracted from the workflow; a mutant copy lives in $S/carry.sh)
  local sc=$T/carry.sh; [[ $S == "$FXS" ]] || sc=$S/carry.sh
  rm -rf "$T/cr"; mkdir -p "$T/cr/site"; cp -a "$1" "$T/cr/crates-live"; (cd "$T/cr" && LIST_SHA=$2 bash -e "$sc")
}
python3 -I - "$wfdir/publish.yml" "$T/carry.sh" << 'PY'
import sys, yaml
steps = [s for s in yaml.safe_load(open(sys.argv[1]))["jobs"]["assemble"]["steps"] if s.get("name", "").startswith("Carry the live crates/ tree along")]
assert len(steps) == 1, "publish.yml: exactly one carry step expected"
open(sys.argv[2], "w").write(steps[0]["run"])
PY
# mutant NAME FILE SED [FILE SED]...: a copy of all scripts (and the carry step) with the given sed applied; M = its folder. A sed that changes nothing is a FAIL.
mutant() {
  local name=$1 f; shift; rm -rf "$T/m-$name"; mkdir -p "$T/m-$name"; M=$T/m-$name/scripts; cp -a "$here" "$M"; cp -a "$T/fx/data" "$T/m-$name/data"; cp "$T/carry.sh" "$M/carry.sh"
  while [[ $# -ge 2 ]]; do
    f=$1; cp "$M/$f" "$T/before"; sed -i -e "$2" "$M/$f"
    cmp -s "$M/$f" "$T/before" && fail "mutant $name: sed on $f changed nothing"
    shift 2
  done
}
# refuse NAME REGEX MUTANT-DIR STEP ARGS...: the shipped step must fail with REGEX in its output; the mutant (if given) must pass.
refuse() {
  local name=$1 re=$2 m=$3; shift 3
  if S=$FXS "$@" > "$T/out" 2>&1; then fail "$name: accepted (must be refused)"
  elif grep -qE -- "$re" "$T/out"; then pass "$name: refused: $(grep -E -- "$re" "$T/out" | head -1 | cut -c1-160)"
  else fail "$name: refused for another reason: $(tail -2 "$T/out" | tr '\n' ' ')"; fi
  [[ -z $m ]] && return
  if S=$m "$@" > "$T/mout" 2>&1; then pass "$name: MUTANT without the check goes green"; else fail "$name: mutant is still red: $(tail -2 "$T/mout" | tr '\n' ' ')"; fi
}
S=$FXS

# --- (a) good site + good crates ------------------------------------------------------------------------------------
echo "== (a) good site and good crates"
serve "$T/live"
if c_signed > "$T/out" 2>&1; then pass "(a) fetch + verify of the live signed site: $(tail -1 "$T/out" | cut -c1-120)"; else fail "(a) good site refused: $(tail -3 "$T/out")"; fi
GOOD=$OUT
diff <(cd "$T/site" && find . -type f -print0 | sort -z | xargs -0 sha256sum) <(cd "$GOOD" && find . -type f -print0 | sort -z | xargs -0 sha256sum) > /dev/null \
  && pass "(a) the fetched apt/, rpm/ and top files are byte for byte the served signed site" || fail "(a) the fetched tree differs from the served signed site"
newout; if "$S/fetch-site.sh" "$URL" "$OUT" crates > "$T/out" 2>&1 && c_crates "$OUT/crates" >> "$T/out" 2>&1; then pass "(a) live crates/ fetched by its manifest and index rows and verified"; else fail "(a) live crates refused: $(tail -3 "$T/out")"; fi
diff -r "$C" "$OUT/crates" > /dev/null && pass "(a) the fetched crates/ equals the served one" || fail "(a) fetched crates/ differs"
: > "$T/gh.log"
if c_attest "$C" > "$T/out" 2>&1; then pass "(a) attestations: $(tail -1 "$T/out")"; else fail "(a) attestations refused: $(tail -3 "$T/out")"; fi
grep -q -- "--owner FreeSynergy-Net --signer-workflow FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml --predicate-type https://slsa.dev/provenance/v1" "$T/gh.log" && [[ $(wc -l < "$T/gh.log") == 3 ]] \
  && pass "(a) gh attestation verify ran once per .crate with owner, signer workflow and predicate type" || fail "(a) gh calls: $(cat "$T/gh.log")"
SSHA=$("$S/assemble-site.sh" --list-sha "$GOOD"); CSHA=$("$S/assemble-site.sh" --list-sha "$C")
if c_assemble "$GOOD" "$C" "$SSHA" "$CSHA" > "$T/out" 2>&1; then pass "(a) assembled: $(tail -1 "$T/out" | cut -c1-140)"; else fail "(a) assemble refused: $(tail -3 "$T/out")"; fi
diff <(cd "$GOOD" && find . -path './apt/*' -o -path './rpm/*' | sort | while read -r f; do [[ -f $f ]] && sha256sum "$f"; done) \
  <(cd "$T/asm" && find . -path './apt/*' -o -path './rpm/*' | sort | while read -r f; do [[ -f $f ]] && sha256sum "$f"; done) > /dev/null \
  && pass "(a) apt/ and rpm/ hashes identical before and after assembling" || fail "(a) apt/ or rpm/ changed by assembling"
diff -r "$T/live" "$T/asm" > /dev/null && pass "(a) the assembled site equals the live site (same signed part, same crates)" || fail "(a) assembled site differs from the live one"
c_unchanged "$GOOD" > "$T/out" 2>&1 && pass "(a) live signed roots unchanged: accepted" || fail "(a) unchanged roots refused: $(tail -2 "$T/out")"
c_carry "$C" "$CSHA" > "$T/out" 2>&1 && diff -r "$C" "$T/cr/site/crates" > /dev/null && pass "(a) carry step of publish.yml: the verified crates tree is carried along" || fail "(a) carry step refused: $(tail -2 "$T/out")"

# --- (b) tampered .deb ---------------------------------------------------------------------------------------------
echo "== (b)-(e) signed site refusals"
variant; f=$(find "$T/v/apt/pool" -name 'foo_1.0_amd64.deb'); printf 'X' | dd of="$f" bs=1 seek=40 conv=notrunc 2> /dev/null; serve "$T/v"
mutant skip-hash-check fetch-site.sh 's/^check_hash() {$/check_hash() { return 0/' verify-apt.sh '/bad "SHA256 mismatch: \$fn"/d;/bad "size mismatch: \$fn"/d'
refuse "(b) tampered .deb (same size)" 'SHA256 mismatch: .*foo_1.0_amd64.deb' "$M" c_signed
# --- (c) tampered Release signature: InRelease and Release.gpg made by another key --------------------------------
variant; GNUPGHOME=$T/gh2 "$here/sign-apt.sh" --key "$FPR2" "$T/v/apt" testing > /dev/null; serve "$T/v"
mutant skip-signature fetch-site.sh 's/^verify_apt_sigs() {.*$/verify_apt_sigs() { return 0/' verify-apt.sh 's/^check_sig() {$/check_sig() { echo "signature ok (mutant)"; return 0/'
refuse "(c) Release signature by another key" 'signature of .*testing/InRelease is not a good signature of the pinned key' "$M" c_signed
variant; sed -i 's/^Label: FreeSynergy/Label: Evil/' "$T/v/apt/dists/stable/Release"; serve "$T/v"
refuse "(c2) Release changed after signing (old signatures)" 'stable/Release.gpg is not a good signature|InRelease text differs' "" c_signed
# --- (d) extra file in apt/ not named by the index ------------------------------------------------------------------
rm -rf "$T/d"; cp -a "$GOOD" "$T/d"; mkdir -p "$T/d/apt/pool/stable/x"; echo extra > "$T/d/apt/pool/stable/x/extra_1_amd64.deb"
mutant skip-extra-file verify-site.sh '/^\[\[ -z \$extra \]\]/d'
refuse "(d) extra file in apt/pool not named by a signed index" 'not named by a signed index.*apt/pool/stable/x/extra_1_amd64.deb' "$M" c_verify "$T/d"
variant; mkdir -p "$T/v/apt/pool/stable/x"; echo extra > "$T/v/apt/pool/stable/x/extra_1_amd64.deb"; serve "$T/v"
c_signed > "$T/out" 2>&1 && [[ ! -e $OUT/apt/pool/stable/x/extra_1_amd64.deb ]] && pass "(d2) an extra file on the live site is never fetched (no listing is read)" || fail "(d2) extra live file: $(tail -2 "$T/out")"
# --- (e) missing rpm/ (and missing apt/) ------------------------------------------------------------------------------
variant; rm -rf "$T/v/rpm"; serve "$T/v"
mutant no-rpm-precondition fetch-site.sh 's/404ok || fs_die "rpm\/ is missing on the live site/404ok || return 0 # /'
refuse "(e) rpm/ missing on the live site (pre-condition)" 'rpm/ is missing on the live site' "$M" c_fetch apt rpm top
variant; rm -rf "$T/v/apt"; serve "$T/v"
refuse "(e2) apt/ missing on the live site (pre-condition)" 'apt/ is missing on the live site' "" c_fetch apt rpm top
rm -rf "$T/d"; cp -a "$GOOD" "$T/d"; rm -rf "$T/d/rpm"
refuse "(e3) verify-site refuses a tree without rpm/" 'rpm/ is missing' "" c_verify "$T/d"

# --- (f), (g) crates ------------------------------------------------------------------------------------------------
echo "== (f)-(h) crates and paths"
rm -rf "$T/c"; cp -a "$C" "$T/c"; echo tampered > "$T/c/crates/abc/abc-0.1.0.crate"
mutant skip-cksum verify-crates.sh 's/^    if sha(crate) != want: die(.*/    pass/'
refuse "(f) .crate whose sha256 differs from the index cksum" 'sha256 of crates/abc/abc-0.1.0.crate differs from the cksum' "$M" c_crates "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; echo extra > "$T/c/crates/abc/abc-9.9.9.crate"
mutant skip-extra-crate verify-crates.sh 's/^if set(expected) != crates: die(.*/pass/'
refuse "(g) extra .crate file not named by an index row" '\.crate files differ from the index rows: extra .*abc-9.9.9.crate' "$M" c_crates "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; echo '{}' > "$T/c/3/a/abd"
refuse "(g2) extra index file not in the manifest" 'non-.crate files differ from MANIFEST.sha256' "" c_crates "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; rm "$T/c/MANIFEST.sha256"
refuse "(g3) crates tree without MANIFEST.sha256" 'MANIFEST.sha256 is missing' "" c_crates "$T/c"
# attestation: digest in the JSON differs from the file; gh refuses
: > "$T/gh.log"; echo abc-0.1.0.crate > "$T/bad-digest"
mutant skip-digest verify-crate-attestations.sh '/no subject names this file with its sha256/d'
refuse "(f2) attestation JSON names another digest than the file" 'no subject names this file with its sha256' "$M" c_attest "$C"
: > "$T/bad-digest"; echo fs-lib-1.1.0.crate > "$T/bad-attest"
refuse "(f3) gh attestation verify refuses one .crate" 'no valid attestation of FreeSynergy-Net for crates/fs-lib/fs-lib-1.1.0.crate' "" c_attest "$C"
: > "$T/bad-attest"
# repository, tag and signer bound to the allow-list (item: ANY org repo may no longer attest ANY crate name)
: > "$T/gh.log"; echo "fs-lib-1.1.0.crate repo=https://github.com/FreeSynergy-Net/fs-other" > "$T/gh-over"
mutant skip-repo-bind verify-crate-attestations.sh 's/^    if cert.get("sourceRepositoryURI") != repo or rid is None or str(cert.get("sourceRepositoryIdentifier")) != rid:$/    if False:/'
refuse "(f4) attestation by ANOTHER repository of the organisation than the allow-listed one" 'source repo .*fs-other.* is not the allow-listed repository https://github.com/FreeSynergy-Net/fs-lib' "$M" c_attest "$C"
# the id is bound on EVERY certificate: the same name with ANOTHER id is refused too (a repository deleted and created again under the name)
echo "fs-lib-1.1.0.crate rid=333" > "$T/gh-over"
mutant skip-id-same-name verify-crate-attestations.sh 's/^    if cert.get("sourceRepositoryURI") != repo or rid is None or str(cert.get("sourceRepositoryIdentifier")) != rid:$/    if cert.get("sourceRepositoryURI") != repo:/'
refuse "(f4a) the same repository name with ANOTHER repository id is refused" 'source repo .*fs-lib.* \(id 333\) is not the allow-listed repository https://github.com/FreeSynergy-Net/fs-lib of this crate \(id 111\)' "$M" c_attest "$C"
# a renamed repository: the certificate names the former name, the numeric id is the allow-listed repository's (111): accepted; another id: refused
echo "fs-lib-1.1.0.crate repo=https://github.com/FreeSynergy-Net/fs-lib-old rid=111" > "$T/gh-over"
if S=$FXS c_attest "$C" > "$T/out" 2>&1 && grep -q "signed under the former name https://github.com/FreeSynergy-Net/fs-lib-old of the same repository (id 111)" "$T/out"; then pass "(f4b) a certificate with the former name and the same repository id is accepted"; else fail "(f4b) former name with the same id refused: $(tail -2 "$T/out" | tr '\n' ' ')"; fi
echo "fs-lib-1.1.0.crate repo=https://github.com/FreeSynergy-Net/fs-lib-old rid=222" > "$T/gh-over"
mutant skip-id-bind verify-crate-attestations.sh '/^        if rid is None or str(cert.get("sourceRepositoryIdentifier")) != rid: die/d'
refuse "(f4c) a former name with ANOTHER repository id is refused" 'source repo .*fs-lib-old.* \(id 222\) is not the allow-listed repository https://github.com/FreeSynergy-Net/fs-lib of this crate \(id 111\)' "$M" c_attest "$C"
# the id lookup: asked ONCE per repository in a run; a failing call is retried three times; a repository that cannot be asked is "could not read" (exit 3), no security finding
: > "$T/gh-over"; : > "$T/gh-api.log"
if S=$FXS c_attest "$C" > "$T/out" 2>&1 && [[ $(grep -c 'repos/FreeSynergy-Net/fs-lib ' "$T/gh-api.log") == 1 ]]; then pass "(f4e) the id of a repository is asked once per run, not once per crate"; else fail "(f4e) id lookups: $(grep -c 'repos/FreeSynergy-Net/fs-lib ' "$T/gh-api.log")"; fi
mutant skip-id-cache verify-crate-attestations.sh 's/cache = os.environ.get("ID_CACHE")/cache = None/'
: > "$T/gh-api.log"; S=$M c_attest "$C" > "$T/mout" 2>&1; [[ $(grep -c 'repos/FreeSynergy-Net/fs-lib ' "$T/gh-api.log") -gt 1 ]] && pass "(f4e) MUTANT without the cache asks again for every crate" || fail "(f4e) mutant still asks once"
echo "FreeSynergy-Net/fs-lib 2" > "$T/api-fail"
if S=$FXS c_attest "$C" > "$T/out" 2>&1; then pass "(f4g) two failed id calls are retried and the third answers"; else fail "(f4g) retry: $(tail -2 "$T/out" | tr '\n' ' ')"; fi
mutant skip-id-retry verify-crate-attestations.sh 's/for attempt in range(3):/for attempt in range(1):/'
echo "FreeSynergy-Net/fs-lib 2" > "$T/api-fail"
if S=$M c_attest "$C" > "$T/mout" 2>&1; then fail "(f4g) mutant without the retry still passes"; else pass "(f4g) MUTANT without the retry fails on two bad answers"; fi
echo "FreeSynergy-Net/fs-lib 99" > "$T/api-fail"
S=$FXS c_attest "$C" > "$T/out" 2>&1; rc=$?
if [[ $rc == 3 ]] && grep -qF 'could not read the id of https://github.com/FreeSynergy-Net/fs-lib from GitHub (3 tries)' "$T/out"; then pass "(f4h) an id that cannot be read is 'could not read' with exit 3, not a mismatch"; else fail "(f4h) rc=$rc: $(tail -2 "$T/out" | tr '\n' ' ')"; fi
: > "$T/api-fail"
# the allow-listed url must itself be the repository's current name: gh follows a rename redirect, so a url that is only an OLD name of another repository answers with another full name
cp "$T/repo-ids" "$T/repo-ids.keep"; printf '%s\n' "FreeSynergy-Net/fs-lib 111 FreeSynergy-Net/elsewhere" "FreeSynergy-Net/fs-other 222" > "$T/repo-ids"
echo "fs-lib-1.1.0.crate repo=https://github.com/FreeSynergy-Net/fs-lib-old rid=111" > "$T/gh-over"
mutant skip-full-name verify-crate-attestations.sh 's/ and fields\[1\].lower() == full.lower()//'
refuse "(f4d) the allow-listed url is only an old name of ANOTHER repository (gh redirect): refused" 'source repo .* is not the allow-listed repository https://github.com/FreeSynergy-Net/fs-lib of this crate \(id None\)' "$M" c_attest "$C"
mv "$T/repo-ids.keep" "$T/repo-ids"
echo "abc-0.1.0.crate ref=refs/tags/v9.9.9" > "$T/gh-over"
mutant skip-tag-bind verify-crate-attestations.sh '/sourceRepositoryRef") != ref: die/d'
refuse "(f5) attestation at another tag than v<version>" 'source ref .*v9.9.9.* is not refs/tags/v0.1.0' "$M" c_attest "$C"
echo "abc-0.1.0.crate signer=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" > "$T/gh-over"
mutant skip-signer-bind verify-crate-attestations.sh '/buildSignerDigest") != signer_sha: die/d'
refuse "(f6) attestation by another signer commit than the producer named" 'signer commit .*bbbb.* is not the one named by the producer' "$M" c_attest "$C"
# the signer URI: the release workflow at a tag, or pinned by its full 40-hex commit that equals the producer's signer commit; nothing else
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@$SIGNER" > "$T/gh-over"
newout; if c_attest "$C" > "$T/out" 2>&1; then pass "(f6a) the signer pinned by the full commit the producer named is accepted"; else fail "(f6a) the commit-pinned signer refused: $(tail -2 "$T/out" | tr '\n' ' ')"; fi
mutant skip-signer-uri verify-crate-attestations.sh 's/^    if not (tag_ok or sha_ok): die(.*$/    pass/'
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" > "$T/gh-over"
refuse "(f6b) a 40-hex signer commit that is not the producer's" 'is neither the release workflow at a semver tag nor at the commit named by the producer' "$M" c_attest "$C"
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@${SIGNER:0:12}" > "$T/gh-over"
refuse "(f6c) a short commit in the signer URI" 'is neither the release workflow at a semver tag nor at the commit' "$M" c_attest "$C"
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@refs/heads/main" > "$T/gh-over"
refuse "(f6d) the release workflow at a branch" 'is neither the release workflow at a semver tag nor at the commit' "$M" c_attest "$C"
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/other.yml@$SIGNER" > "$T/gh-over"
refuse "(f6e) another workflow path of the tool repository at the right commit" 'is neither the release workflow at a semver tag nor at the commit' "$M" c_attest "$C"
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-other/.github/workflows/release.yml@$SIGNER" > "$T/gh-over"
refuse "(f6f) the release workflow of another repository at the right commit" 'is neither the release workflow at a semver tag nor at the commit' "$M" c_attest "$C"
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@${SIGNER^^}" > "$T/gh-over"
refuse "(f6h) an upper-case commit in the signer URI" 'is neither the release workflow at a semver tag nor at the commit' "$M" c_attest "$C"
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@$SIGNER/x" > "$T/gh-over"
refuse "(f6i) a suffix after the commit in the signer URI" 'is neither the release workflow at a semver tag nor at the commit' "$M" c_attest "$C"
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@refs/tags/latest" > "$T/gh-over"
refuse "(f6j) a tag that is no semver tag" 'is neither the release workflow at a semver tag nor at the commit' "$M" c_attest "$C"
# the list is the trust: a producer-named commit that equals the certificate's digest but is not on the list is refused, for the commit form AND the tag form
rm -rf "$T/fx2"; mkdir -p "$T/fx2"; cp -a "$T/fx/data" "$T/fx2/data"; cp -a "$here" "$T/fx2/scripts"
printf '[[signer]]\nsha = "dddddddddddddddddddddddddddddddddddddddd"\n' > "$T/fx2/data/accepted-signers.toml"
for form in "https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@$SIGNER" "https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@refs/tags/v1.0.0"; do
  echo "abc-0.1.0.crate uri=$form" > "$T/gh-over"
  if S=$T/fx2/scripts c_attest "$C" > "$T/out" 2>&1; then fail "(f6k) a signer commit that is not on the accepted list was accepted ($form)"
  elif grep -q 'is not on the accepted signer list' "$T/out"; then pass "(f6k) a signer commit that is not on the accepted list is refused ($form)"; else fail "(f6k) refused for another reason: $(tail -2 "$T/out" | tr '\n' ' ')"; fi
done
echo "abc-0.1.0.crate uri=https://github.com/FreeSynergy-Net/fs-tool-release/.github/workflows/release.yml@refs/tags/v1.0.0" > "$T/gh-over"
newout; if c_attest "$C" > "$T/out" 2>&1; then pass "(f6g) the tag form stays accepted"; else fail "(f6g) the tag form refused: $(tail -2 "$T/out" | tr '\n' ' ')"; fi
# a release of several crates is attested once with every file as a subject: this crate counts when ONE subject holds exactly its bare name AND its sha256
echo "fs-lib-1.0.0.crate subj=self,sib:fs-lib-1.1.0.crate" > "$T/gh-over"; echo "fs-lib-1.1.0.crate subj=self,sib:fs-lib-1.0.0.crate" >> "$T/gh-over"
newout; if c_attest "$C" > "$T/out" 2>&1; then pass "(g1) two crates of one repository named in one statement both pass"; else fail "(g1) a two-subject statement refused: $(tail -2 "$T/out" | tr '\n' ' ')"; fi
echo "fs-lib-1.1.0.crate subj=bad:fs-lib-1.1.0.crate" > "$T/gh-over"
mutant skip-subject-digest verify-crate-attestations.sh '/no subject names this file with its sha256/d'
refuse "(g2) a wrong digest for the crate itself in the statement refuses THAT crate" 'attestation of fs-lib-1.1.0.crate: no subject names this file with its sha256' "$M" c_attest "$C"
grep -q 'attestation of fs-lib-1.0.0.crate' "$T/out" && fail "(g2) the other crate of the statement was refused too" || pass "(g2) the other crate is not blamed"
echo "fs-lib-1.1.0.crate subj=ghost:fs-lib-9.9.9.crate" > "$T/gh-over"
refuse "(g3) a statement that names no subject of this file (another version only)" 'no subject names this file with its sha256' "$M" c_attest "$C"
echo "fs-lib-1.1.0.crate subj=self,ghost:abc-0.1.0.crate" > "$T/gh-over"
mutant skip-subject-bind verify-crate-attestations.sh '/is not bound to the repository %s of this statement/d'
refuse "(g4) a statement that also lists a file of ANOTHER repository (bundling another repository's bytes)" 'is not bound to the repository https://github.com/FreeSynergy-Net/fs-lib of this statement' "$M" c_attest "$C"
echo "fs-lib-1.1.0.crate subj=self,self" > "$T/gh-over"
mutant skip-subject-repeat verify-crate-attestations.sh '/a subject name is repeated/d'
refuse "(g5) a repeated subject name (even with the same digest)" 'a subject name is repeated' "$M" c_attest "$C"
echo "fs-lib-1.1.0.crate subj=self,ghost:sub/fs-lib-1.0.0.crate" > "$T/gh-over"
mutant skip-subject-bare verify-crate-attestations.sh 's/if m is None: die(.*$/if m is None: continue/'
refuse "(g6) a subject name that is not a bare <name>-<version>.crate file name" 'is not a bare <name>-<version>.crate file name' "$M" c_attest "$C"
echo "fs-lib-1.1.0.crate subj=self,ghost:fs-lib-1.0.0.crate.sig" > "$T/gh-over"
refuse "(g6b) a subject name with another suffix" 'is not a bare <name>-<version>.crate file name' "$M" c_attest "$C"
many=self; for k in $(seq 1 512); do many="$many,ghost:fs-lib-0.0.$k.crate"; done
echo "fs-lib-1.1.0.crate subj=$many" > "$T/gh-over"
mutant skip-subject-max verify-crate-attestations.sh '/names more than %d subjects/d'
refuse "(g7) a statement with more than 512 subjects" 'names more than 512 subjects' "$M" c_attest "$C"
: > "$T/gh-over"
: > "$T/gh-over"
# the class and the allow-lists (class 1 attested, class 2 imported)
echo "== (f7)-(f20) classes, allow-list and import list"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" zed 1.0.0 attested
mutant skip-allowlist verify-crate-attestations.sh 's/^        if name not in sources: die(.*/        sources.setdefault(name, "https:\/\/github.com\/FreeSynergy-Net\/" + name)/' verify-crate-attestations.sh '/is not bound to the repository %s of this statement/d'
refuse "(f7) a crate name that is not on the allow-list (attested)" 'crate name zed is not on the crate source allow-list' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" old-kernel 0.5.0 imported; : > "$T/gh.log"
c_attest "$T/c" > "$T/out" 2>&1 && grep -q '1 imported, not attested' "$T/out" && [[ $(wc -l < "$T/gh.log") == 3 ]] \
  && pass "(f8) an imported crate with its exact listed triple passes without an attestation (gh ran for the 3 attested only): $(tail -1 "$T/out" | cut -c1-150)" || fail "(f8) listed import refused: $(tail -2 "$T/out")"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" old-other 1.0.0 imported
mutant skip-triple verify-crate-attestations.sh '/not on the import list/d'
refuse "(f9) imported crate whose triple is not listed" 'old-other-1.0.0.crate: class imported, but its triple .* is not on the import list' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" old-bad 0.1.0 imported
refuse "(f10) imported crate listed with another sha256 (name and version alone are not enough)" 'old-bad-0.1.0.crate: class imported, but its triple' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" dualx 0.1.0 attested
mutant skip-one-class verify-crate-attestations.sh '/one version, one class, one hash/d' verify-crate-attestations.sh '/not higher than the imported/d'
refuse "(f11) an attested crate carries a (name, version) that class imported holds" 'class attested, but the import list holds dualx 0.1.0' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" dualx 0.2.0 imported
c_attest "$T/c" > "$T/out" 2>&1 && grep -q '1 imported, not attested' "$T/out" \
  && pass "(f12) a name imported at its old versions may stand on the allow-list: the imported dualx 0.2.0 with its exact triple passes ($(tail -1 "$T/out" | cut -c1-110))" || fail "(f12) imported crate of a listed name refused: $(tail -2 "$T/out")"
# the order rule: an attested version of a name with imported versions must be strictly HIGHER (semver) than every imported version of it. The fixture imports dualx 0.1.0, 0.2.0 and 0.9.0-rc.1.
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" dualx 0.10.0 attested
c_attest "$T/c" > "$T/out" 2>&1 && grep -q 'verified: 4 .crate file' "$T/out" && pass "(f12a) attested dualx 0.10.0 is higher than every imported dualx (0.10.0 > 0.9.0-rc.1 by number, not by text)" || fail "(f12a) 0.10.0 refused: $(tail -2 "$T/out")"
mutant txt-order verify-crate-attestations.sh 's/^    return (int(m.group(1)), int(m.group(2)), int(m.group(3)), tail)$/    return (v,)/'
S=$M c_attest "$T/c" > "$T/mout" 2>&1 && fail "(f12a) mutant comparing by text still green" || pass "(f12a) MUTANT comparing versions as text refuses 0.10.0 (the number order is needed): $(tail -1 "$T/mout" | cut -c1-110)"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" dualx 0.9.0 attested
c_attest "$T/c" > "$T/out" 2>&1 && grep -q 'verified: 4 .crate file' "$T/out" && pass "(f12b) attested dualx 0.9.0 is higher than the imported 0.9.0-rc.1 (pre-release aware)" || fail "(f12b) 0.9.0 refused: $(tail -2 "$T/out")"
mutant no-pre verify-crate-attestations.sh 's/^    pre = m.group(4)$/    pre = None/'
S=$M c_attest "$T/c" > "$T/mout" 2>&1 && fail "(f12b) mutant ignoring pre-release still green" || pass "(f12b) MUTANT ignoring the pre-release part sees 0.9.0 equal to 0.9.0-rc.1 and refuses: $(tail -1 "$T/mout" | cut -c1-110)"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" dualx 0.1.5 attested
mutant no-order verify-crate-attestations.sh '/not higher than the imported/d'
refuse "(f12c) an attested version BELOW an imported one (0.1.5 beside the imported 0.2.0)" 'attested dualx 0.1.5 is not higher than the imported dualx 0.2.0' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" dualx 0.9.0-alpha attested
echo "dualx-0.9.0-alpha.crate repo=https://github.com/FreeSynergy-Net/dualx ref=refs/tags/v0.9.0-alpha" >> "$T/gh-over"
refuse "(f12d) an attested pre-release below the imported pre-release (0.9.0-alpha < 0.9.0-rc.1)" 'attested dualx 0.9.0-alpha is not higher than the imported dualx 0.9.0-rc.1' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" dualx '0.2.0+b1' attested
refuse "(f12e) an attested version of equal precedence (0.2.0+b1 against the imported 0.2.0: build metadata is ignored)" 'attested dualx 0.2.0\+b1 is not higher than the imported dualx 0.2.0' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; addcrate "$T/c" dualx 99.0 attested
mutant no-semver verify-crate-attestations.sh 's/^            if mine is None or other is None: die(.*$/            if mine is None or other is None: break/' verify-crate-attestations.sh 's/if m is None: die(.*$/if m is None: continue/' verify-crate-attestations.sh '/is not bound to the repository %s of this statement/d'
refuse "(f12f) an attested version that is not a semantic version, of a name with imports, is refused" 'both versions must be semantic versions' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; rm "$T/c/crates-class.tsv"; mkmanifest "$T/c"
refuse "(f13) crates tree without crates-class.tsv (the class is never inferred from a missing attestation)" 'crates-class.tsv is missing' "" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; sed -i 's/^abc\t0.1.0\tattested\t[0-9a-f]*/abc\t0.1.0\tattested\t0000000000000000000000000000000000000000000000000000000000000000/' "$T/c/crates-class.tsv"; mkmanifest "$T/c"
mutant skip-class-sha verify-crate-attestations.sh '/if sha != ck: die/d'
refuse "(f14) crates-class.tsv sha256 differs from the index row" 'crates-class.tsv: sha256 of crates/abc/abc-0.1.0.crate differs from its index row' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; printf 'ghost\t1.0.0\tattested\t%s\thttps://github.com/FreeSynergy-Net/ghost#v1.0.0#%s\n' "$(printf x | sha256sum | cut -d' ' -f1)" "$SIGNER" >> "$T/c/crates-class.tsv"; mkmanifest "$T/c"
mutant skip-class-set verify-crate-attestations.sh 's/^if set(cls) != want: die(.*/pass/'
refuse "(f15) crates-class.tsv names a crate that is not in the index" 'crates-class.tsv and the index rows differ: extra' "$M" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; sed -i '/^abc\t/d' "$T/c/crates-class.tsv"; mkmanifest "$T/c"
refuse "(f16) crates-class.tsv lacks a crate of the index" 'crates-class.tsv and the index rows differ: extra \[\], missing .*abc' "" c_attest "$T/c"
rm -rf "$T/c"; cp -a "$C" "$T/c"; sed -i 's|^abc\t0.1.0\tattested\t\([0-9a-f]*\)\t.*|abc\t0.1.0\tattested\t\1\thttps://github.com/FreeSynergy-Net/fs-lib#v0.1.0#'$SIGNER'|' "$T/c/crates-class.tsv"; mkmanifest "$T/c"
mutant skip-prov-repo verify-crate-attestations.sh '/if p\[0\] != sources\[name\]: die/d' verify-crate-attestations.sh '/is not bound to the repository %s of this statement/d'
echo "abc-0.1.0.crate repo=https://github.com/FreeSynergy-Net/fs-lib" > "$T/gh-over" # the attestation agrees with the producer's wrong claim: only the allow-list can refuse it
refuse "(f17) the producer's provenance names another repository than the allow-list" 'provenance names repository .*fs-lib.*, the allow-list says .*abc' "$M" c_attest "$T/c"
: > "$T/gh-over"
rm -rf "$T/c"; cp -a "$C" "$T/c"; sed -i 's|#v0.1.0#|#v0.2.0#|' "$T/c/crates-class.tsv"; mkmanifest "$T/c"
mutant skip-prov-tag verify-crate-attestations.sh '/if p\[1\] != "v" + vers: die/d'
echo "abc-0.1.0.crate ref=refs/tags/v0.2.0" > "$T/gh-over"
refuse "(f18) the producer's provenance names another tag than v<version>" 'provenance tag .*v0.2.0.* is not v0.1.0' "$M" c_attest "$T/c"
: > "$T/gh-over"
rm -rf "$T/c"; cp -a "$C" "$T/c"; sed -i 's|^abc\t0.1.0\tattested|abc\t0.1.0\tmaybe|' "$T/c/crates-class.tsv"; mkmanifest "$T/c"
refuse "(f19) an unknown class" 'unknown class .maybe.' "" c_attest "$T/c"
# the shipped source list names only the crates a reviewed head listed (a fixture crate is not among them); the import list holds only old-index triples
S=$here c_attest "$C" > "$T/out" 2>&1 && fail "(f20) shipped allow-list accepted a crate" || { grep -q 'is not on the crate source allow-list' "$T/out" && pass "(f20) the shipped allow-list does not name the fixture crate: an attested crate is refused ($(tail -1 "$T/out" | cut -c1-110))" || fail "(f20) other reason: $(tail -1 "$T/out")"; }
names=$(grep '^name = ' "$here/../data/crate-sources.toml" | LC_ALL=C sort | tr '\n' ',')
want='name = "fs-connection-contract",name = "fs-connection-local",name = "fs-connection-local-contract",name = "fs-connection-local-serve",name = "fs-core-characters",name = "fs-core-code",name = "fs-core-command",name = "fs-core-connections",name = "fs-core-engine",name = "fs-core-engine-kit",name = "fs-core-engine-theme",name = "fs-core-format",name = "fs-core-object-text",name = "fs-core-object-text-icu",name = "fs-core-objects",name = "fs-core-objects-content-disk",name = "fs-core-objects-host",name = "fs-core-objects-kit",name = "fs-core-objects-store",name = "fs-core-objects-text",name = "fs-core-operators",name = "fs-core-os",name = "fs-core-registry",name = "fs-core-time",name = "fs-core-value",name = "fs-door-client",name = "fs-door-guard",name = "fs-door-keys",name = "fs-door-plan-key",name = "fs-door-service",name = "fs-door-session",name = "fs-door-signing",name = "fs-door-wiring",name = "fs-format-appstream",name = "fs-format-cargo-index",name = "fs-format-command-line",name = "fs-format-commonmark-links",name = "fs-format-commonmark-text",name = "fs-format-css",name = "fs-format-csv",name = "fs-format-fsf",name = "fs-format-fsp",name = "fs-format-fsr",name = "fs-format-html",name = "fs-format-mcp",name = "fs-format-mf2",name = "fs-format-package-catalog",name = "fs-format-synonyms",name = "fs-format-target",name = "fs-format-targz",name = "fs-format-toml",name = "fs-format-tuf",name = "fs-git-credential-helper",name = "fs-git-host-github",name = "fs-git-host-local",name = "fs-git-service",name = "fs-group",name = "fs-group-service",name = "fs-module-git",name = "fs-module-repository-kinds",name = "fs-module-repository-signed",name = "fs-object",name = "fs-object-amount",name = "fs-object-commit-id",name = "fs-object-language-tag",name = "fs-object-path",name = "fs-object-place",name = "fs-object-raster",name = "fs-object-shortcut",name = "fs-object-stylesheet",name = "fs-object-text",name = "fs-object-tile",name = "fs-objects",name = "fs-operator-guard",name = "fs-operator-signature-tuf",name = "fs-os-linux",name = "fs-os-unix-peer",name = "fs-packages-install-plan",name = "fs-workflow",name = "fs-workflow-act",name = "fs-workflow-act-client",name = "fs-workflow-act-handler",name = "fs-workflow-client",name = "fs-workflow-door",name = "fs-workflow-door-bridge",name = "fs-workflow-host",name = "fs-workflow-import-swf",name = "fs-workflow-maker",name = "fs-workflow-mcp",name = "fs-workflow-notation",name = "fs-workflow-plan",name = "fs-workflow-programs",name = "fs-workflow-programs-handler",name = "fs-workflow-run",name = "fs-workflow-runlog-host",name = "fs-workflow-runner",name = "fs-workflow-starter",'
imports=$(grep -c '^\[\[crate\]\]' "$here/../data/crate-import.toml" || true)
if [ "$names" = "$want" ] && [ "$imports" = 701 ]; then pass "(f21) data/crate-sources.toml lists exactly the registry crates, the object crates (fs-object, fs-objects, the two text crates, fs-object-stylesheet, fs-object-raster), fs-format-targz, fs-format-tuf, fs-format-appstream, fs-core-format (one crate in its own repository) and the format packages (toml, synonyms, cargo-index, target, command-line, mcp, commonmark-links, html, css, object-path, fsp), each released from its own repository, the two crates of the repositories module (fs-module-repository-kinds, fs-module-repository-signed), fs-os-linux, fs-core-os, fs-os-unix-peer, fs-core-connections, the three crates of the engine contract repository (fs-core-engine, -kit, -theme), the eight crates of the plural object repository, the characters crate of the registry workspace, the operators crate, fs-connection-contract (its released 0.1.0 keeps the old repository line) and fs-module-git, the local connection crates, the shortcut object, the language-tag, place, text and tile objects (each released from its own repository), the 13 crates of the workflow module the two crates of the groups module (fs-group, fs-group-service) the 8 crates of the door module, the install plan, TUF signature, package catalog, operator guard and workflow crates (the six published crates of fs-module-workflow: fs-workflow, -client, -door, -host, -import-swf, -run) (each the one repository that releases it; the rpm kind lives in the Linux package) and data/crate-import.toml ships the 701 imported triples of the old index"; else fail "(f21) a shipped data list is not as rowed: sources=[$names] imports=$imports"; fi

# the shipped accepted signer list holds exactly the release workflow commits the tool's list holds (d31aa75d and, since 30.12.2026, f40a552b)
if [ "$(grep '^sha = ' "$here/../data/accepted-signers.toml" | tr -d '\n')" = 'sha = "d31aa75d8cef5cf8a90b232835ea85e70825ac09"sha = "f40a552bbc3069c587d1866bb2b0dd122070e0cc"' ]; then pass "(f22) data/accepted-signers.toml lists exactly the two accepted release workflow commits"; else fail "(f22) the shipped accepted signer list is not as rowed"; fi

# --- (h) a path with .. in a listing --------------------------------------------------------------------------------
# h1: unsigned listing (crates MANIFEST.sha256); the server has the file at the top, curl would squash the .. and the file would land outside crates/
variant; echo evil > "$T/v/evil"; printf '%s  ../evil\n' "$(sha256sum "$T/v/evil" | cut -d' ' -f1)" >> "$T/v/crates/MANIFEST.sha256"; serve "$T/v"
c_crates_fetch() { newout; "$S/fetch-site.sh" "$URL" "$OUT" crates; }
refuse "(h1) MANIFEST.sha256 line with ../" 'bad manifest line \(unsafe path or form\): .*\.\./evil' "" c_crates_fetch
mutant no-safe-path verify-crates.sh 's/^    return PATH_RE.fullmatch(path) is not None and .*/    return True/' site-index-lib.sh 's/^safe_rel() {$/safe_rel() { return 0/'
S=$M c_crates_fetch > "$T/mout" 2>&1; [[ -f $OUT/evil ]] && pass "(h1) MUTANT without the path check writes a file OUTSIDE the tree ($OUT/evil)" || fail "(h1) mutant: no file outside the tree: $(tail -2 "$T/mout")"
# h2: SIGNED listing (Packages names pool/../evil.deb, Release made again and signed with the right key)
variant; pk=$T/v/apt/dists/stable/main/binary-amd64/Packages; cp "$(find "$T/v/apt/pool" -name 'foo_1.0_amd64.deb')" "$T/v/apt/evil.deb"
sed -i 's|^Filename: pool/stable/f/foo/foo_1.0_amd64.deb$|Filename: pool/../evil.deb|' "$pk"
gzip -9 -n -c "$pk" > "$pk.gz"; xz -c "$pk" > "$pk.xz"; rm -rf "$T/v/apt/dists/stable/main/binary-amd64/by-hash" "$T/v/apt/dists/stable/main/binary-arm64/by-hash" "$T/v/apt/dists/stable/"{Release,InRelease,Release.gpg}
(cd "$T/v/apt" && apt-ftparchive -o APT::FTPArchive::DoByHash=1 -o APT::FTPArchive::Release::Suite=stable -o "APT::FTPArchive::Release::Architectures=amd64 arm64" -o APT::FTPArchive::Release::Components=main release dists/stable > Release.tmp && mv Release.tmp dists/stable/Release)
"$here/sign-apt.sh" --key "$FPR" "$T/v/apt" stable > /dev/null; serve "$T/v"
refuse "(h2) signed Packages with Filename pool/../evil.deb" 'unsafe Filename in .*: pool/\.\./evil\.deb' "" c_fetch apt
S=$M c_fetch apt > "$T/mout" 2>&1 && [[ -f $OUT/apt/evil.deb ]] && pass "(h2) MUTANT without the path check fetches apt/evil.deb OUTSIDE the pool" || fail "(h2) mutant: $(tail -2 "$T/mout")"

# --- (i), (j), (k) static rows of the workflow: the real file passes, each mutant is refused -------------------------------
echo "== (i)-(k) workflow shape"
"$here/check-crates-workflow.sh" "$wfdir/crates.yml" > "$T/out" 2>&1 && pass "(i-k) crates.yml passes check-crates-workflow.sh" || fail "(i-k) crates.yml refused: $(cat "$T/out")"
wmut() { # NAME REGEX SED: a mutant of crates.yml must be refused with REGEX
  mkdir -p "$T/wf"; cp "$wfdir"/*.yml "$T/wf/"; sed -i -e "$3" "$T/wf/crates.yml"
  cmp -s "$T/wf/crates.yml" "$wfdir/crates.yml" && { fail "$1: mutant changed nothing"; return; }
  if "$here/check-crates-workflow.sh" "$T/wf/crates.yml" "$T/wf/publish.yml" > "$T/out" 2>&1; then fail "$1: mutant accepted"
  elif grep -qE -- "$2" "$T/out"; then pass "$1: mutant refused: $(grep -E -- "$2" "$T/out" | head -1 | cut -c1-140)"; else fail "$1: refused for another reason: $(head -2 "$T/out")"; fi
}
wmut "(i) deploy job without the dry-run guard" 'deploy must run only without dry_run' 's/ \&\& !inputs.dry_run }}/ }}/'
wmut "(i) pages upload with another guard" 'upload-pages-artifact.*must carry exactly' 's/^      - if: \${{ !inputs.dry_run }}$/      - if: ${{ always() }}/'
wmut "(i) dry_run default false" 'dry_run must be a boolean with default true' '/^      dry_run:$/,/default:/s/default: true/default: false/'
wmut "(j) environment on the deploy job" 'has an environment' 's/^    timeout-minutes: 10$/    environment: github-pages\n&/'
wmut "(j) a secret in a step" 'names secrets' 's/^          GH_TOKEN: \${{ github.token }}$/          GH_TOKEN: ${{ secrets.GH_PAT }}/'
wmut "(j) a test-only switch in the workflow" 'names a test-only switch' 's/^  PAGES_URL: "https:\/\/repository.freesynergy.net"$/&\n  FS_FETCH_SITE_TEST_HTTP: "1"/'
wmut "(k) an action pinned by a tag" 'not pinned by a full 40-hex sha' 's/deploy-pages@368f82528645a54fb793d4d04e342629a3f51346/deploy-pages@v5/'
wmut "(k) a foreign action" 'only actions/\* may be used' 's/actions\/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9/someone\/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9/'
wmut "(k) pages permission on a fetch job" 'job fetch-signed permissions' '/^  fetch-signed:$/,/^    outputs:$/s/^      contents: read$/      contents: read\n      pages: write/'
# the id-token job is minimal (must 1): id-token only in deploy, deploy = deploy-pages alone, the workflow holds the pages group
wmut "(k2) id-token on the assemble job" 'job assemble permissions must be|holds id-token' '/^  assemble:$/,/^  deploy:$/s/^      contents: read$/      contents: read\n      id-token: write/'
wmut "(k2) a run step in the deploy job" 'deploy must be exactly one deploy-pages step' 's/^      - id: deploy$/      - run: echo hello\n&/'
wmut "(k2) a checkout in the deploy job" 'deploy must be exactly one deploy-pages step' 's/^      - id: deploy$/      - uses: actions\/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1\n&/'
wmut "(k2) no pages concurrency group on the workflow" 'workflow must hold concurrency group pages' '/^concurrency:$/,/^  cancel-in-progress: false$/d'
wmut "(k2) a job-level group in the deploy job" 'own concurrency group' 's/^    timeout-minutes: 10$/&\n    concurrency:\n      group: pages/'
wmut "(k2) the unchanged check removed from assemble" 'assemble must run the unchanged check' 's/scripts\/fetch-site.sh --check-unchanged signed/echo skipped signed/'
wmut "(k) push trigger" 'trigger must be workflow_dispatch only' 's/^on:$/on:\n  push:/'

# --- more refusals: changed live roots, redirect, size bound, assemble and carry lists, top files ---------------------------
echo "== more refusals"
variant; "$here/sign-apt.sh" --key "$FPR" "$T/v/apt" testing > /dev/null; sleep 1; "$here/sign-apt.sh" --key "$FPR" "$T/v/apt" testing > /dev/null; serve "$T/v"
mutant skip-unchanged fetch-site.sh 's/|| fs_die "the live \$r changed since it was verified"/|| true/g'
refuse "(l) live InRelease changed between fetch and deploy" 'the live apt/dists/testing/InRelease changed since it was verified' "$M" c_unchanged "$GOOD"
variant; echo /index.html > "$T/v/.redirect"; serve "$T/v"
mutant accept-any-status fetch-site.sh 's/^  \[\[ \$code == 200 \]\] || .*$/  :/'
refuse "(m) redirect to another host" 'HTTP 302 for index.html' "$M" c_fetch top
serve "$T/live"; mutant small-bound fetch-site.sh 's/^MAX_FILES=20000 /MAX_FILES=5 /'
S=$M c_fetch apt > "$T/out" 2>&1 && fail "(n) more files than MAX_FILES (bound lowered to 5 in a copy): accepted" \
  || { grep -q 'too many files' "$T/out" && pass "(n) more files than MAX_FILES (bound lowered to 5 in a copy): refused: $(grep 'too many files' "$T/out")" || fail "(n) refused for another reason: $(tail -1 "$T/out")"; }
rm -rf "$T/d"; cp -a "$GOOD" "$T/d"; echo changed >> "$T/d/index.html"
mutant skip-list-compare assemble-site.sh '/is not the one that was verified (sha256 list differs)/d'
refuse "(p) assemble: signed tree changed after it was verified" 'the signed tree is not the one that was verified' "$M" c_assemble "$T/d" "$C" "$SSHA" "$CSHA"
rm -rf "$T/c"; cp -a "$C" "$T/c"; echo x > "$T/c/crates/abc/extra.txt"
mutant skip-carry-compare carry.sh '/is not the tree carry-crates verified/d'
refuse "(o) carry step of publish.yml: crates tree changed after it was verified" 'crates-live is not the tree carry-crates verified' "$M" c_carry "$T/c" "$CSHA"
variant; sed -i 's/Working version/Werbung/' "$T/v/index.html"; serve "$T/v"
mutant skip-top-compare verify-site.sh 's/.*differs from what make-site.sh makes from the verified tree.*/  :/'
refuse "(r) index.html changed on the live site (not what make-site.sh makes)" 'index.html differs from what make-site.sh makes' "$M" c_signed
variant; cp "$T/live/rpm/stable/fs-demo-1.0-1.noarch.rpm" "$T/v/rpm/freesynergy-release.noarch.rpm"; serve "$T/v"
refuse "(r2) rpm/freesynergy-release.noarch.rpm is another (signed) package" 'differs from the one in the signed channel' "" c_signed
variant; rm -rf "$T/v/crates"; serve "$T/v"
newout; "$S/fetch-site.sh" "$URL" "$OUT" crates > "$T/out" 2>&1 && grep -q 'crates/ is not on the live site' "$T/out" && [[ ! -e $OUT/crates ]] \
  && pass "(s) no crates/ on the live site: notice, nothing to carry" || fail "(s) absent crates/: $(tail -2 "$T/out")"
variant; rm "$T/v/crates/MANIFEST.sha256"; serve "$T/v"
refuse "(s2) live crates/ with config.json but without MANIFEST.sha256" 'has config.json but no MANIFEST.sha256' "" c_crates_fetch
newout; refuse "(t) https only: a plain http base outside test mode" 'BASE_URL must be https' "" env -u FS_FETCH_SITE_TEST_HTTP "$here/fetch-site.sh" "$URL" "$OUT" top
refuse "(t2) test mode never widens to another host" 'BASE_URL must be https' "" "$here/fetch-site.sh" http://127.0.0.2:1 "$T/o-t2" top
# --- the race of the full publish (must 2): the live crates/ must still be the tree carry-crates fetched -----------------------------
echo "== (u) race: crates-only deploy between carry-crates and deploy"
c_recheck() { "$S/recheck-live-crates.sh" "$URL" "$@"; }
serve "$T/live"; CSHA=$("$S/assemble-site.sh" --list-sha "$C")
c_recheck true "$CSHA" > "$T/out" 2>&1 && pass "(u) live crates/ still the carried one: accepted ($(tail -1 "$T/out"))" || fail "(u) unchanged live crates/ refused: $(tail -2 "$T/out")"
variant; rm -rf "$T/v/crates"; serve "$T/v"; c_recheck false "" > "$T/out" 2>&1 && pass "(u) no crates/ then and none now: accepted" || fail "(u) absent crates/ refused: $(tail -2 "$T/out")"
variant; addcrate "$T/v/crates" abc 0.2.0 attested; serve "$T/v"
mutant skip-recheck-compare recheck-live-crates.sh '/the live crates\/ is no longer the tree carry-crates fetched/d'
refuse "(u1) a crates-only deploy landed in between (new crate version live)" 'the live crates/ is no longer the tree carry-crates fetched' "$M" c_recheck true "$CSHA"
serve "$T/live"
mutant skip-recheck-new recheck-live-crates.sh '/that was not there when carry-crates looked/d' recheck-live-crates.sh '/the live crates\/ is no longer the tree carry-crates fetched/d'
refuse "(u2) crates/ appeared since carry-crates saw none" 'that was not there when carry-crates looked' "$M" c_recheck false ""
variant; rm -rf "$T/v/crates"; serve "$T/v"
mutant skip-recheck-gone recheck-live-crates.sh 's/^  \[\[ \$present == false \]\] || { echo "error: the live crates\/ tree is gone.*/  :/'
refuse "(u3) crates/ is gone since carry-crates fetched it" 'the live crates/ tree is gone since carry-crates fetched it' "$M" c_recheck true "$CSHA"
refuse "(u4) no recorded list sha for a carried tree" 'no recorded sha256 list' "" c_recheck true ""
# the publish.yml shape rows: the same rows as the crates workflow (deploy alone with id-token, the re-check job before it, the pages group)
pmut() { # NAME REGEX SED: a mutant of publish.yml must be refused by test_publish_assemble.sh (shape part)
  mkdir -p "$T/wf"; cp "$wfdir"/*.yml "$T/wf/"; sed -i -e "$3" "$T/wf/publish.yml"
  cmp -s "$T/wf/publish.yml" "$wfdir/publish.yml" && { fail "$1: mutant changed nothing"; return; }
  if (cd "$T" && "$here/test_publish_assemble.sh" "$T/wf/publish.yml") > "$T/out" 2>&1; then fail "$1: mutant accepted"
  elif grep -qE -- "$2" "$T/out"; then pass "$1: mutant refused: $(grep -E -- "$2" "$T/out" | head -1 | cut -c1-140)"; else fail "$1: refused for another reason: $(head -2 "$T/out")"; fi
}
(cd "$T" && "$here/test_publish_assemble.sh" "$wfdir/publish.yml") > "$T/out" 2>&1 && pass "(u5) publish.yml passes the shape test with the re-check job" || fail "(u5) publish.yml refused: $(tail -3 "$T/out")"
pmut "(u6) deploy without the re-check job in needs" 'deploy must need recheck-crates' 's/needs: \[sign, assemble, rpm-index-gate, recheck-crates\]/needs: [sign, assemble, rpm-index-gate]/'
pmut "(u7) a run step in the deploy job of publish.yml" 'deploy must be exactly one deploy-pages step' 's/^      - id: deploy$/      - run: echo hello\n&/'
pmut "(u8) id-token on the re-check job" 'recheck-crates permissions must be exactly contents: read|holds id-token' '/^  recheck-crates:$/,/^  deploy:$/s/^      contents: read$/      contents: read\n      id-token: write/'
pmut "(u9) no pages group on the publish workflow" 'workflow must hold the concurrency group pages' '/^concurrency:$/,/^  cancel-in-progress: false$/d'
pmut "(u10) a job-level group in the deploy job of publish.yml" 'deploy must not have its own concurrency group' 's/^    timeout-minutes: 10$/&\n    concurrency:\n      group: pages/'
# --- bound of one file by kind (curl --max-filesize) ----------------------------------------------------------------------------------
serve "$T/live"; mutant small-crate-bound fetch-site.sh 's/\[crate\]=\$((128 \* 1024 \* 1024))/[crate]=5/'
newout; S=$M c_fetch crates > "$T/out" 2>&1 && fail "(n2) a .crate above the bound of its kind (lowered to 5 bytes in a copy): accepted" \
  || { grep -q 'download failed: crates/crates/' "$T/out" && pass "(n2) a .crate above the bound of its kind (lowered to 5 bytes in a copy): refused: $(tail -1 "$T/out")" || fail "(n2) refused for another reason: $(tail -1 "$T/out")"; }
grep -l 'FS_TEST_MUTANT\|FS_FETCH_SITE_TEST_HTTP' "$here"/*.sh | grep -v -e test_crates_only.sh -e fetch-site.sh -e check-crates-workflow.sh | grep -q . \
  && fail "a shipped script reads a test switch" || pass "no shipped script except fetch-site.sh (its 127.0.0.1 test mode) names a test switch"

echo
[[ $fails == 0 ]] || { echo "$fails test(s) failed"; exit 1; }
echo "all crates-only tests passed"
