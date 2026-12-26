# Repository (English)

## Layout (GitHub Pages first, `https://repository.freesynergy.net/`)

```
index.html                                  fingerprint + links
apt/freesynergy.sources                     ready-made deb822 file
apt/freesynergy-archive-keyring.{pgp,asc}   public key (binary for Signed-By, armoured for people)
apt/dists/<suite>/{Release,InRelease,Release.gpg}
apt/dists/<suite>/main/binary-amd64/Packages{,.gz,.xz}
apt/pool/<suite>/<prefix>/<package>/<package>_<version>_<arch>.deb
rpm/RPM-GPG-KEY-freesynergy                 public key (same key as apt)
rpm/stable/{*.rpm,repodata/}                the ONE dnf channel = all version-tagged releases and pre-releases (never an untagged build); repodata/repomd.xml.asc = detached signature (repo_gpgcheck=1)
crates/{config.json,MANIFEST.sha256,<index files>,crates/<name>/<name>-<version>.crate}   the crate repository (only after crates.yml ran; see "Crates-only deploy")
```

`freesynergy-release` (built by `fs-blueprint package release --fingerprint <pinned FPR> --pages-url https://repository.freesynergy.net`) points dnf at `<pages>/rpm/stable` (ONE section `[freesynergy]`, `name=FreeSynergy`, enabled) with `gpgcheck=1` and `repo_gpgcheck=1`.

First install, always in this order: fetch `<pages>/rpm/RPM-GPG-KEY-freesynergy`, compare the fingerprint (`16A4 A3EE 563A EF51 FCF0 C55D ED7B 57C4 A190 4342`), `rpm --import`, then `dnf install --setopt=localpkg_gpgcheck=1 <pages>/rpm/freesynergy-release.noarch.rpm` (Fedora does not check the signature of local or URL packages by default, so without that option an unimported key is not noticed). The version of `freesynergy-release` follows the fs-blueprint version; when the key or the Pages URL changes, `--pkg-version` MUST be raised in the `release-pkg` job of `publish.yml`.

apt suites (rpm has ONE channel, see above; apt is not merged to one suite yet): `stable` (= releases), `testing` (= pre-releases). Architectures `amd64` and `arm64` indexed. Retention: 3 versions per package and architecture and suite.
A later mirror (Codeberg Pages, own domain) is the same tree; trust sits in the signature, not in the place (ADR 0062).

## How it is built

1. `fetch-releases.sh`: `.deb` files from the releases of the listed repos, only with a valid signature of the project key.
2. `build-apt.sh`: `apt-ftparchive` (stateless: the tree is the state; the site is rebuilt completely from the releases every time).
3. Signing only in the separate `sign` job (`GPG_PRIVATE_KEY`, `GPG_PASSPHRASE`, `scripts/sign-apt.sh`; temporary GNUPGHOME; the fs-release action `sign-apt` is not merged, so it is not used).
4. `verify-apt.sh` against the public key from fs-release, then `make-site.sh`, then (not yet run) the Pages deploy.

Indexes are also served by hash (`by-hash`, `Acquire-By-Hash: yes`), so a republish never mixes old and new files.

## Signing environment (owner, once; nothing of it exists yet)

1. Settings > Environments > New environment `apt-signing`: deployment branches = `main` only, no required reviewer (nobody approves a run; the branch rule, the one-key-job shape and the checks protect the signing job).
2. Secrets **only in that environment** (not in the repository or organisation): `GPG_PRIVATE_KEY` = export of the **signing subkey only**
   (`gpg --armor --export-secret-subkeys <subkey-fpr>!`; the primary key stays offline), `GPG_PASSPHRASE`. Fingerprints: primary `16A4 A3EE 563A EF51 FCF0 C55D ED7B 57C4 A190 4342`, signing subkey `372A 583D 05BF 8362 604C F25D E26A 2347 F2B1 C097`.
3. Settings > Actions > General: enable "Require actions to be pinned to a full-length commit SHA".
4. Settings > Pages: Source = GitHub Actions. Then run `publish` (inputs: `repos`, `key_ref` = reviewed fs-release commit, `deploy`).

## Re-signing and `Valid-Until`

By default `Release` has no `Valid-Until`, so the repository never expires for clients. `build-apt.sh --valid-days N` sets `Valid-Until = Date + N days`
(`APT::FTPArchive::Release::ValidTime`); then the repository MUST be rebuilt and re-signed on a schedule or clients refuse it. Open decision of the strategy.

## Limits (not proven)

- The Pages deploy and `publish.yml` have never run; all actions are pinned by full SHA (`upload-pages-artifact` v5.0.0, `deploy-pages` v5.0.1, checked against their tags 2026-11-23); `key_ref` is a reviewed fs-release commit.
- `fetch-releases.sh` and `make-site.sh` were not run against real releases (the dry run used local test builds of zentinel 26.11.2-1 and kanidmd 1.12.1-1).
- Signing key: the secret is assumed to hold only the subkey; it expires 2027-11-07 (renew and re-publish the keyring before that).
- Self-test and dry run (`scripts/test-container.sh`) ran in debian:13, debian:12 and ubuntu:24.04 containers: apt update/install, tampered index/InRelease refused.

## rpm channel

Order matters, because signing a package changes its checksum: `fetch-releases.sh` (`FETCH_EXT=rpm`) -> `sign-rpm.sh ... packages DIR` (rpmsign, key job) ->
`build-rpm.sh RPMDIR stable OUTDIR` (repodata by `createrepo_c` from the Ubuntu archive, in the key job) ->
`sign-rpm.sh ... repo rpm/<channel>` (`repomd.xml.asc`). `gate-createrepo.sh` (job `rpm-index-gate`, NO key): createrepo_rs 0.1.9 (GPL-2.0, CI only, never shipped) rebuilds the index from the signed packages and must equal the index of the key job; a difference makes the run red and nothing is deployed (no fallback).

One key job, no approval click: publish.yml has exactly ONE job with the key, `sign` (environment `apt-signing`: deployment branch rule `main` only, no required reviewer): rpm packages, index, repomd.xml and the apt suites are signed there. `scripts/check-key-jobs.sh` (check.yml, with 5 mutants in `test_check_key_jobs.sh`) keeps that shape: exactly one job with `secrets.GPG_`, in `apt-signing`, no `cargo install`, no foreign `uses:`, the gate in `deploy.needs`. Threat model (honest): it protects against MISTAKES, not against someone who can change the workflow, the toolchain or the scripts. Not yet shown live: the first real run (gate green; no approval is configured); `scripts/test_fetch.sh` (red test: tagged releases and pre-releases go in, the untagged `snapshot` never) uses a fake `gh`, no network.

Local gate (podman, throwaway Fedora container, throwaway key only inside it): `scripts/test-rpm-container.sh RPMDIR` — install works; tampered package, tampered repomd.xml and unsigned package are refused; then the unowned-directory check (per package: itself + Requires chain, `unowned-dirs.sh`) and rpmlint (any E = red, W allowed).


### Snapshot (test builds without a tag)

`snapshot.yml` (draft, started by a person with `workflow_dispatch`: `repo`, `ref` = `main` or a full commit SHA that is an ancestor of origin/main (branches and tags are refused in the first job, before build and sign; `scripts/snapshot-check-ref.sh`, test `scripts/test_snapshot_ref.sh`); job `sign` checks again, before it touches a secret, that the built commit (recorded by each build) equals the verified one (`scripts/snapshot-verify-built.sh`), `package`, `key_ref`) builds ONE repository in CI (no secrets), signs in the environment `apt-signing` (same secrets, nothing new) and uploads the rpm files plus `.rpm.asc` to the rolling pre-release `snapshot` of this repository (3 versions per package and architecture, `scripts/snapshot-retain.sh`). Version: `<next>~snapshot.<UTC stamp>.g<sha7>` (`scripts/snapshot-version.sh`; sorts after the last and before the next release). `publish.yml` does NOT take it (only version-tagged releases go into the one channel `rpm/stable`): it is a download for testers. Nothing built locally ever goes in.

Checks added in the same step as the signing (scripts, each with a counter-test in `test_verify.sh` / `test_snapshot_ref.sh`): `check-rpm-signed.sh` (plain `rpm -K` exits 0 for an UNSIGNED package; the text `digests signatures OK` is required), `check-release-pkg.sh` (own job `release-check` WITHOUT environment and secrets, before `freesynergy-release` is signed; the package is never unpacked: its payload is listed and must hold exactly the key file and the repo file as regular files, then each is read to stdout; both files exactly root:root, 0644 with the expected flags (repo file `%config(noreplace)`); no scriptlets, triggers, obsoletes or conflicts, as far as the checking rpm knows them: `release-check` runs in a Fedora 45 container pinned by digest (rpm 6.1, which also knows `%preuntrans`/`%postuntrans`) and the script refuses an rpm without those tags; no dependencies except `rpmlib()` and the package's own `config()`/name provides; the key is the pinned primary key; the repo file has a strict line form (no continuation lines, no spaces around `=`) and exactly the expected `baseurl`, `enabled`, `gpgcheck`, `repo_gpgcheck`, `gpgkey`. The key job `sign` only compares the sha256 of the package with the one `release-check` approved), and `pubkey.sh` for the published key in `snapshot.yml` as in `publish.yml`.

## Crates-only deploy (`crates.yml`; draft, never run)

What it does: it puts a new `crates/` tree (the sparse crate index, `config.json`, `MANIFEST.sha256`, the class file `crates-class.tsv` and the `.crate` files) into the Pages site WITHOUT the signing job: no environment, no secrets, no key. It signs nothing. A Pages deploy replaces the whole site, so it takes the signed `apt/`, `rpm/` and the top files of the LIVE site unchanged and only adds `crates/`.

Order:
1. A person runs the full `publish` once (with the signing job): this makes `apt/` and `rpm/` on the live site. This is the pre-condition; without it `crates.yml` fails.
2. Then `crates.yml` runs, the first time with `dry_run` on (the default), then without it.
3. Every later full `publish` carries the live `crates/` along (job `carry-crates`, see below); with `with_crates` it takes the new tree of the given run instead.

Inputs:
1. `crates_run_id`: the run id of the `index-nightly` run of `FreeSynergy-Net/fs-tool-release` that made the crates tree (digits only; the run must be a successful run of that workflow on `main`, the same check as in `publish.yml`).
2. `key_ref`: full commit SHA of fs-release from which `release-signing-key.asc` is read (as in `publish.yml`; the fingerprint is pinned in the workflow).
3. `crates_artifact`: the artifact name in that run, default `crates-site` (the name `index-nightly` uses today).
4. `dry_run`: on by default: the assembled site is uploaded as the ordinary artifact `crates-only-site` and NOT deployed.

What it verifies:
1. Job `fetch-signed` (no deploy rights): `scripts/fetch-site.sh` downloads only the files a SIGNED index names, never a directory listing: `InRelease`/`Release.gpg` -> `Release` -> `Packages` -> each `.deb`; `repomd.xml.asc` -> `repomd.xml` -> `primary` -> each `.rpm`; every signature is checked with the pinned key before a name in it is followed, every file is checked against its hash on arrival. Only https, no redirect, at most 2 GiB and 20000 files, no name with `..`, `.` or an absolute path. Then `scripts/verify-site.sh`: `verify-apt.sh` per suite, `verify-repomd.sh`, `check-rpm-signed.sh` for every `.rpm`, and the top files (`index.html`, the apt key and sources files, `rpm/freesynergy.repo`, `rpm/RPM-GPG-KEY-freesynergy`) must be byte for byte what `make-site.sh` and `pubkey.sh` make from the verified tree and the pinned key; `rpm/freesynergy-release.noarch.rpm` must be signed and equal to the one in the channel. The tree must hold EXACTLY the named files (no extra file, no missing file, no link).
2. Job `fetch-crates`: the run metadata, then `scripts/verify-crates.sh` (`MANIFEST.sha256` names exactly the non-`.crate` files with their sha256; each index row's `cksum` is the sha256 of the `.crate` it names; no extra and no missing `.crate`), then `scripts/verify-crate-attestations.sh`. Every `.crate` has ONE class, READ from the producer's file `crates-class.tsv` (never inferred from a missing attestation): `attested` or `imported` (see "Classes of crates" below).
3. Job `assemble` (only on `main`; `contents: read` only, NO `id-token`, no Pages right): `scripts/assemble-site.sh` builds ONE site; `apt/`, `rpm/` and the top files must be byte-identical to what was verified (recursive sha256 list before and after, and equal to the list the verifying job recorded); `crates/` is new. Then `fetch-site.sh --check-unchanged` checks that the live signed roots did not change since the fetch. With `dry_run` the site is uploaded as an ordinary artifact; without it, as the Pages artifact (`upload-pages-artifact`).
4. Job `deploy` (only on `main` and only without `dry_run`): `deploy-pages` ALONE, no checkout and no run step. It is the only job with `id-token: write` and `pages: write`, so no script of this repo runs with a token that can mint OIDC tokens. The whole workflow holds the concurrency group `pages` (no job-level group), so the unchanged check and the deploy are not split by another deploy. `scripts/check-crates-workflow.sh` keeps this shape.

Classes of crates (`scripts/verify-crate-attestations.sh`; the two lists are DATA in this repo, read at the reviewed revision of this repo and never from the downloaded tree):
1. `crates-class.tsv` (named in `MANIFEST.sha256` like the index files; required; written by the producer): one line per `.crate`, no other line, TAB separated: `name`, `version`, `class`, `sha256` (equal to the `cksum` of the index row), `provenance`. Provenance of `attested` is `<repository URL>#<tag>#<40-hex signer commit>`; provenance of `imported` is `import:<40-hex commit of the frozen reference>`. The file must cover exactly the `.crate` files of the index.
2. Class `attested`: the crate name must be on `data/crate-sources.toml` (crate name -> the ONE repository that may attest it); a name that is not listed is refused. `gh attestation verify` runs as before (owner, signer workflow of fs-tool-release, predicate type, OIDC issuer and host), and the printed JSON is checked again: subject name and digest equal the file, GitHub-hosted runner, `sourceRepositoryURI` EQUAL to the allow-listed repository (not just any repository of the organisation), `sourceRepositoryRef` equal to `refs/tags/v<version>`, and the signer commit equal to the one named in `crates-class.tsv`. A missing attestation is red.
3. Class `imported` (old-index crates that were built before attestation existed and are served unchanged; NOT attested, integrity only by the listed hash): the exact triple (name, version, sha256) must be on `data/crate-import.toml`; a file whose triple is not listed is refused. No attestation is claimed. One version has one class and one hash: an `attested` crate may never carry a (name, version) that the import list holds, and an imported name may not be on `data/crate-sources.toml`. After the old index is deleted, `data/crate-import.toml` is the ONLY integrity source of these bytes. Both data files ship empty; the real content comes from fs-tool-release.
4. Texts say "imported, not attested" for class `imported`, never "attested".

What it does NOT do: it signs nothing and changes nothing in `apt/` or `rpm/`; it does not look into a `.crate` beyond its hash and its attestation; it trusts the allow-lists of this repo (they come from the reviewed revision of this repo; the signed list of fs-tool-release that will replace the hand-edited file is not there yet); it does not protect against someone who can change the workflow or the scripts.

Carry-along in `publish.yml`: job `carry-crates` (no secrets, no key) runs `fetch-site.sh ... crates` (names from `MANIFEST.sha256` and the index rows), `verify-crates.sh` and `verify-crate-attestations.sh` on the live `crates/`; job `assemble` copies it into the site only when its sha256 list equals the one `carry-crates` recorded. The job `recheck-crates` (`contents: read`, no `id-token`) then fetches the live `crates/` again as the last step before `deploy` and compares its sha256 list with the recorded one (`scripts/recheck-live-crates.sh`); a crates-only deploy that landed in between makes the run red instead of being replaced by the older tree. `deploy` is `deploy-pages` alone. A run with `deploy` on holds the concurrency group `pages` for the whole run (like `crates.yml`), so while a deploy run waits for the signing approval a crates-only run waits too. A live `crates/` that fails is a red run. No `crates/` on the live site yet = a notice, nothing to carry.

Limits of a download: `fetch-site.sh` also bounds ONE file by its kind (`MAX_FILE_BYTES` at the top: `.crate`, `.deb`, `.rpm`, everything else), besides the bounds for a whole run.

Tests: `scripts/test_crates_only.sh` (a local fixture site made by the repo's own scripts, throwaway keys, a local server on 127.0.0.1; every refusal row has a mutant that turns it green) `scripts/check-crates-workflow.sh` (shape of `crates.yml`) and `scripts/test_publish_assemble.sh` (shape of `publish.yml`, including the re-check job). Open points: see CHECKLIST.md, section "Crates-only deploy".

## Switching on GitHub Pages (owner, once; not done by agents)

Repository `FreeSynergy-Net/Repository` > Settings > Pages > Build and deployment > Source: **GitHub Actions**. Then run the workflow `publish` (Actions > publish > Run workflow) with `deploy` ticked.
Address afterwards: `https://repository.freesynergy.net/` (repo setting may also be changed to an own domain later).
