# Checklist: Repository

These are the open items for this repo. A publish run that needs the repos of `data/rpm-repos.txt` is described in `scripts/check-repos.sh`.

- [x] 14.12. the apt step of publish.yml has the same silent-drop shape as the rpm step had: give it the same list + check (`taken`), or write down why not (done 14.12., branch unreviewed/publish-guards-1214)
- [x] 14.12. the title of the rpm fetch step in publish.yml still says "packages may be missing": update it to the new rule (the repos of `data/rpm-repos.txt` always come, each must yield a package) (done 14.12., branch unreviewed/publish-guards-1214)
- [x] 14.12. `scripts/check-key-jobs.sh`: demand a full 40-hex `@sha` after `@` in the key job (a branch ref like `@main` passes today), with a red row in `scripts/test_check_key_jobs.sh` (done 14.12., branch unreviewed/publish-guards-1214)
- [ ] 14.12. `scripts/test_check_key_jobs.sh`: red rows for the old name `fs-release/` and for a lookalike prefix such as `fs-tool-release-x/`
- [x] 14.12. nightly.yml: move the fs-tool-release pins from 2a63db92 to the current main in the next pin round (2a63db92 is far behind) (done 14.12., branch unreviewed/publish-guards-1214)
- [ ] 14.12. publish.yml has never run: the first real run is the proof of the repo-list guard; check its log before calling a red a tool error

Prepared with the help of an AI assistant (Claude).
