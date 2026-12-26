# Changelog: Repository

## Unreleased

- Text only, no behaviour change: the draft no longer claims "one approval per run" or a required reviewer; the environments `apt-signing` and `github-pages` have only the deployment branch rule `main` (the owner decided on 26.12.2026: no approval per run). Comments in `publish.yml` and `snapshot.yml`, `docs/en` and `docs/de` README, CHECKLIST cards 8 and 9 corrected.
- Crates-only deploy `.github/workflows/crates.yml` (draft, never run): puts a new `crates/` tree into the Pages site without the signing job (no environment, no secrets); takes the live signed `apt/`, `rpm/` and top files unchanged after verifying them against their own signed indexes and the pinned key; `dry_run` on by default.
- New scripts: `fetch-site.sh` (downloads by the signed index chain only), `verify-site.sh`, `verify-crates.sh`, `verify-crate-attestations.sh`, `assemble-site.sh`, `site-index-lib.sh`, `check-crates-workflow.sh`; test `test_crates_only.sh` (refusal rows each with a mutant).
- `publish.yml`: new job `carry-crates` carries the verified live `crates/` along (a Pages deploy replaces the whole site); job `assemble` needs it. Other behaviour unchanged.
- `check.yml`: runs `check-crates-workflow.sh` and `test_crates_only.sh`; installs `createrepo-c` and `zstd` for the test.

- Crates-only deploy hardened (before the first deploy): `crates.yml` is now fetch-signed, fetch-crates, `assemble` (no `id-token`; runs the scripts, the unchanged check and the Pages upload) and `deploy` (`deploy-pages` alone, the only job with `id-token: write`); the workflow holds the concurrency group `pages`. `check-crates-workflow.sh` enforces this shape.
- `publish.yml`: new job `recheck-crates` (no `id-token`) fetches the live `crates/` again right before `deploy` and must find the tree `carry-crates` carried (`scripts/recheck-live-crates.sh`); `deploy` is `deploy-pages` alone; a run with `deploy` holds the group `pages` for the whole run. Changed (behaviour): a deploy run and a crates-only run now wait for each other.
- Each crate is bound to its source: `data/crate-sources.toml` (crate name -> the one repository) and the tag `v<version>`; `verify-crate-attestations.sh` refuses another repository, another tag, another signer commit and a name that is not listed. Class `imported` (old-index crates, not attested): exact triples (name, version, sha256) of `data/crate-import.toml`; the class is read from the producer's `crates-class.tsv` (named in `MANIFEST.sha256`), never inferred. Both data files ship empty. Changed (behaviour): a crates tree without `crates-class.tsv` is refused.
- `fetch-site.sh`: bound of one file by its kind (`--max-filesize`, table `MAX_FILE_BYTES`).

Prepared with the help of an AI assistant (Claude).
