# The crate registry (Rust crates of FreeSynergy)

The registry `freesynergy` is a sparse registry that lives in the folder `crates/` of this repository (branch `main`). A crate is in it only
after its release workflow attested it (a build attestation, checked by `scripts/verify-crate-attestations.sh` against `data/crate-sources.toml`
and `data/accepted-signers.toml`) or when it is one of the imported old crates listed with their exact checksum in `data/crate-import.toml`.

## Use it from a Rust project

Put this in the `.cargo/config.toml` of the project (or of your Cargo home):

```toml
[registries.freesynergy]
index = "sparse+https://raw.githubusercontent.com/FreeSynergy-Net/Repository/main/crates/"
```

and name the registry on the dependency:

```toml
fs-core-value = { version = "0.4.0", registry = "freesynergy" }
```

Cargo reads `crates/config.json` (the download address) and the index files below `crates/`; a crate file lies at
`crates/crates/<name>/<name>-<version>.crate`. The registry needs no login: reading is public.

## Checked on 29.12.2026

A throw-away project with its own Cargo home resolved and built `fs-core-value 0.4.0` from the address above.

## What a release owner does

1. Give every crate of the release a line in `data/crate-sources.toml` (crate name and the one repository that releases it) BEFORE the tag: a release that
   bundles a crate without a line is refused whole.
2. A name that also has imported old versions needs every new version strictly higher than the imported ones.
3. Tag `v<version>` in the repository named in the line; crates of one repository release in lockstep with that one tag.
