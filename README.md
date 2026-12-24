# elephant.import-pen

pen.dev importer plugin for [Elephant](https://github.com/rluders/elephant)
(ADR-058). Converts `.pen` documents (schema 2.14–2.25) into `.ele` design and
library files, assets and a loss report. Built to WebAssembly, signed locally
by the key holder, and bundled with the desktop app as a seed
(`apps/desktop/src-tauri/resources/plugins/elephant.import-pen/` there).

- `src/abi.rs` — the guest ABI (`elephant_alloc`, `elephant_import`).
- `src/lib.rs` — `import` / `import_json`, the same code natively and in WASM.
- IDs are derived from the source, so a re-import reuses the ID map.

## Develop

```sh
cargo test
cargo build --target wasm32-unknown-unknown --release
```

The Elephant crates (`domain`, `document`, `plugin-api`) are pinned by git
revision in `Cargo.toml`; bump the `rev` when the plugin API changes.
`ELEPHANT_DESIGN_PEN=<path to design.pen>` enables the test that imports the
Elephant UI file.

## Reproducible package

```sh
tools/package.sh --container   # podman or docker, pinned rust image
tools/package.sh               # rustup toolchain 1.100.1 (rust-toolchain.toml)
```

Writes `dist/elephant.import-pen/` (`elephant.plugin.json`,
`elephant_import_pen.wasm`, `LUCIDE_LICENSE`) and
`dist/elephant.import-pen.sha256`. The same commit gives the same bytes:
the toolchain is pinned, dependencies are vendored from `Cargo.lock` and
built offline, and local paths are remapped to `/build/...`. Vendoring runs
on the host and needs read access to the private app repository (the
Elephant crates). Distribution toolchains (Fedora, Homebrew) give other
bytes and are refused; use `--container` there.

The package is unsigned. The key holder signs it locally with
`elephant plugin sign` and commits the signed package to the app
repository; see `docs/engineering/DESIGN_IMPORT.md` there. Never sign in CI.

## Use in the app

Build the module, then run the app's WASM sandbox test with
`ELEPHANT_IMPORT_PEN_WASM=<path to elephant_import_pen.wasm>`
(`cargo test -p elephant-plugins --test import_pen_wasm`), or package it and
`elephant plugin install <dir>`.

Icon data under `data/` is derived from Lucide (see `data/LUCIDE_LICENSE`).
