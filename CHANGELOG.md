# Changelog: Repository

## Unreleased

- Crates-only deploy `.github/workflows/crates.yml` (draft, never run): puts a new `crates/` tree into the Pages site without the signing job (no environment, no secrets); takes the live signed `apt/`, `rpm/` and top files unchanged after verifying them against their own signed indexes and the pinned key; `dry_run` on by default.
- New scripts: `fetch-site.sh` (downloads by the signed index chain only), `verify-site.sh`, `verify-crates.sh`, `verify-crate-attestations.sh`, `assemble-site.sh`, `site-index-lib.sh`, `check-crates-workflow.sh`; test `test_crates_only.sh` (refusal rows each with a mutant).
- `publish.yml`: new job `carry-crates` carries the verified live `crates/` along (a Pages deploy replaces the whole site); job `assemble` needs it. Other behaviour unchanged.
- `check.yml`: runs `check-crates-workflow.sh` and `test_crates_only.sh`; installs `createrepo-c` and `zstd` for the test.

Prepared with the help of an AI assistant (Claude).
