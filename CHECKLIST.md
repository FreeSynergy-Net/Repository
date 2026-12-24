# Checklist: Repository

These are the open items for this repo. A publish run that needs the repos of `data/rpm-repos.txt` is described in `scripts/check-repos.sh`.

- [x] 14.12. the apt step of publish.yml has the same silent-drop shape as the rpm step had: give it the same list + check (`taken`), or write down why not (done 14.12., branch unreviewed/publish-guards-1214)
- [x] 14.12. the title of the rpm fetch step in publish.yml still says "packages may be missing": update it to the new rule (the repos of `data/rpm-repos.txt` always come, each must yield a package) (done 14.12., branch unreviewed/publish-guards-1214)
- [x] 14.12. `scripts/check-key-jobs.sh`: demand a full 40-hex `@sha` after `@` in the key job (a branch ref like `@main` passes today), with a red row in `scripts/test_check_key_jobs.sh` (done 14.12., branch unreviewed/publish-guards-1214)
- [ ] 23.12.2026 The German pages under docs/de still name the old address https://freesynergy-net.github.io/Repository/ (it redirects to the custom domain repository.freesynergy.net and keeps working); change them when the files are renamed to English names (one rename + update head).
- [ ] 23.12.2026 freesynergy-release 0.0.19 carries the custom domain in its repo file and apt sources; installed copies move with the next `dnf upgrade` (the repo file is a %config(noreplace) file: an unedited file is replaced, an edited one gets a .rpmnew). Check once in a clean container: install 0.0.18, upgrade to 0.0.19, read /etc/yum.repos.d/freesynergy.repo.
- [ ] 14.12. `scripts/test_check_key_jobs.sh`: red rows for the old name `fs-release/` and for a lookalike prefix such as `fs-tool-release-x/`
- [x] 14.12. snapshot.yml: move the fs-tool-release pins from 2a63db92 to the current main in the next pin round (2a63db92 is far behind) (done 14.12., branch unreviewed/publish-guards-1214)
- [ ] 14.12. publish.yml has never run: the first real run is the proof of the repo-list guard; check its log before calling a red a tool error

Prepared with the help of an AI assistant (Claude).
- [ ] 21.12. Channel line for installer and publish run · Publish runs must name fs-installer until the repository line lands
- [ ] 21.12. Apt suite: only testing, stable returns 404 · Intended, named in user step 8; decide when stable comes (proposal: first non-pre-release) (decision needed)
- [ ] 21.12. arm64 installation untested · Signatures of aarch64 rpm and arm64 deb proven; installation not
- [ ] 21.12. Channel start page without instructions · Add install hint or link to the guide
- [ ] 21.12. make-site.sh: base URL guard before writing apt, refused run publishes nothing for site4, step 2 with command gpg --show-keys
- [ ] 21.12. Snapshot workflow head 35f8e23 rejected because of publish.yml
- [ ] 21.12. Package channel: dnf5 asks for the key again without -y · Container fedora:45, run 45272124612; cause (gpgkey path or repo_gpgcheck in freesynergy-release package) open; until then -y in user step 8 and README
- [ ] 21.12. Publish review r8 (909c28d) recommendations: counter-tests with precondition and lua scriptlet counter-test · Approved; ticks wait for a green publish run
- [ ] 21.12. Publish workflow noise in sign job · GPG_TTY not set (use batch or pinentry loopback); identical signature message: check before signing, sign only new
- [ ] 21.12. Publish workflow: REPLACE_SHA placeholders removed, recommendations S-R1 to S-R7 implemented in publish-r6 · Delta review and first green run still open (started)
- [ ] 21.12. publish.yml concurrency · One run at a time; a double click must never sign twice; duplicate run 45272260653 waited at sign
- [ ] 21.12. Repository rpm guard rpm-gate-lib.sh (exit 64 outside container or CI) plus test in test_verify.sh · Lives in Repository scripts, not fs-release
- [ ] 21.12. Repository start page: dnf channel, example freesynergy.repo, work-in-progress note in English and German · Landed main 4525bcf7; tick after deploy run (started)
- [ ] 21.12. Repository test_verify.sh: counter-tests must stay satisfiable · Error of mkrpm is swallowed; feature must be checked after each build; lua scriptlet counter-test; report says hidden by rpmbuild, not equivalent
- [ ] 21.12. Rpm channel: stable live, snapshot, arm64 and Windows still open · Pages live, deploy green, rpm stable and createrepo_rs gate proven on 23.11.; snapshot channel, arm64 and Windows not ticked (started)
- [ ] 21.12. User steps 1 to 6 for publishing may now be done · Environment and rules, secrets, pin requirement, Pages source
- [ ] 21.12. Messages publish: one signing job and one approval per run · Run createrepo_c in the key job and createrepo_rs as a gate after it; add a check rule in check.yml, mutation tests and a security review. Proven so far: one sign job, one approval for apt signing, and an rpm index gate without the key; not yet proven: the check.yml rule, mutants, review. (started)
- [ ] 21.12. Snapshot workflow snapshot.yml (manual, source snapshot, never built locally) · Drafted but never run; stays open until the first green snapshot run. (started)
- [ ] 21.12. Rpm channel review: apt signing only on main · Building and signing the release package in CI is done; restricting apt signing to main is still open and needs CI evidence. (started)
- [ ] 23.12. Crates input of publish.yml needs C7's index-nightly generate run (artifact crates-site) · with_crates stays false until it exists; the first real run proves job assemble (branch unreviewed/assemble-crates)
- [ ] 23.12. GATE before the first with_crates=true run: require an EQUAL compare result from the index-nightly run, not just success (its job summary or an artifact flag; C7 defines where it is written), and let job assemble read it · publish.yml only checks workflow, path, event, branch, repositories and conclusion today
- [ ] 23.12. GATE before the first with_crates=true run: follow the real index-nightly workflow file when it exists (name, path, events, artifact name crates-site, layout CRATE_PATH, manifest format) and adjust the data block of job assemble
- [ ] 24.12. First-install doc and start page: never say gpgcheck=0 · Steps: download the freesynergy-release rpm over https from our site, check the fingerprint 16A4A3EE563AEF51FCF0C55DED7B57C4A1904342 against the one published on the site and in the release notes, `rpm --import` that key, run `rpm -K`, install only on OK; the proof harness already does this (c3 phase11.sh, not yet run); source A3 24.12.
- [ ] 24.12. Installer first-run path follows the same steps in code (pinned fingerprint, import, signature check, install only on OK), not by hand · Belongs to the installer program; link this line from its CHECKLIST when that program's plan starts; source A3 24.12.
