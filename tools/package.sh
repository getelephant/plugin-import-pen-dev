#!/usr/bin/env bash
# Reproducible package build of elephant.import-pen.
#
#   tools/package.sh [--container] [OUT_DIR]
#
# Writes OUT_DIR/elephant.import-pen/ (default OUT_DIR: dist) with
# elephant.plugin.json, elephant_import_pen.wasm and LUCIDE_LICENSE, plus
# OUT_DIR/elephant.import-pen.sha256 (SHA-256 of every package file). The
# same commit gives the same bytes on every machine:
#
# - the toolchain is pinned: rust-toolchain.toml natively (rustup), or the
#   pinned rust image with --container (podman or docker);
# - dependencies come from Cargo.lock only (`cargo vendor --locked`), and the
#   build runs offline against the vendored copy;
# - every machine-specific path (source, vendor and target folders) is
#   remapped to a fixed /build/... prefix, so no local path reaches the
#   module.
#
# Vendoring runs on the host because the Elephant crates come from a private
# repository: it needs the host's git credentials (net.git-fetch-with-cli).
# The package is unsigned; signing is a separate, local step by the key
# holder (`elephant plugin sign`, see the app repository's
# docs/engineering/DESIGN_IMPORT.md). Never sign in CI.
set -euo pipefail

# Keep in step with rust-toolchain.toml. The image is pinned by digest.
TOOLCHAIN=1.100.1
IMAGE=docker.io/library/rust:1.100.1-slim-bookworm@sha256:47145dcd375f5f2a29b245a79009b5a341c6001cf42e9bff5f5e5ab9f4abf16a
TARGET=wasm32-unknown-unknown
PKG=elephant.import-pen
WASM=elephant_import_pen.wasm

container=0
if [[ "${1:-}" == "--container" ]]; then
  container=1
  shift
fi
if [[ "${1:-}" == "--in-container" ]]; then
  # Internal: the build step, run inside the image by --container.
  shift
  exec_build=1
else
  exec_build=0
fi

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$root"

# Fixed paths the build is remapped to (and, in the container, runs at).
B_SRC=/build/src
B_VENDOR=/build/vendor
B_TARGET=/build/target

build() {
  # $1 source dir, $2 vendor dir, $3 target dir, $4 out dir
  local src=$1 vendor=$2 tdir=$3 out=$4
  local cfg="$tdir/vendor-config.toml"
  mkdir -p "$tdir"
  # `cargo vendor` printed the source replacement with the host's vendor
  # path; point it at this build's vendor folder.
  sed -e "s|^directory = .*|directory = \"$vendor\"|" "$vendor/.vendor-config.toml" >"$cfg"
  local flags=(
    --cfg 'getrandom_backend="unsupported"'
    "--remap-path-prefix=$src=$B_SRC"
    "--remap-path-prefix=$vendor=$B_VENDOR"
    "--remap-path-prefix=$tdir=$B_TARGET"
  )
  # RUSTFLAGS replaces target.<triple>.rustflags of .cargo/config.toml, so
  # the getrandom backend is repeated above. Applies to the wasm target
  # only (build scripts and proc macros run on the host).
  local IFS=$'\x1f'
  CARGO_ENCODED_RUSTFLAGS="${flags[*]}" \
    CARGO_TARGET_DIR="$tdir" \
    CARGO_INCREMENTAL=0 \
    SOURCE_DATE_EPOCH=0 \
    cargo build --manifest-path "$src/Cargo.toml" --release --locked --offline \
      --target "$TARGET" --config "$cfg"
  unset IFS
  rm -rf "${out:?}/$PKG"
  mkdir -p "$out/$PKG"
  cp "$src/elephant.plugin.json" "$src/data/LUCIDE_LICENSE" "$out/$PKG/"
  cp "$tdir/$TARGET/release/$WASM" "$out/$PKG/"
  (cd "$out" && sha256sum "$PKG/elephant.plugin.json" "$PKG/$WASM" "$PKG/LUCIDE_LICENSE" >"$PKG.sha256")
}

if [[ $exec_build == 1 ]]; then
  build "$B_SRC" "$B_VENDOR" "$B_TARGET" /build/out
  exit 0
fi

out=${1:-dist}
mkdir -p "$out"
out=$(cd "$out" && pwd)
work="$root/target/package"
vendor="$work/vendor"

# 1. Vendor exactly what Cargo.lock names (host: needs git credentials).
rm -rf "$vendor"
mkdir -p "$work"
cargo vendor --locked --versioned-dirs "$vendor" >"$work/vendor-config.toml" 2>"$work/vendor.log"
mv "$work/vendor-config.toml" "$vendor/.vendor-config.toml"

# 2. Build.
if [[ $container == 1 ]]; then
  engine=$(command -v podman || command -v docker || true)
  [[ -n "$engine" ]] || { echo "package.sh: --container needs podman or docker" >&2; exit 1; }
  tmp_target=$(mktemp -d)
  trap 'rm -rf "$tmp_target"' EXIT
  "$engine" run --rm \
    -v "$root:$B_SRC:ro,Z" \
    -v "$vendor:$B_VENDOR:ro,Z" \
    -v "$tmp_target:$B_TARGET:Z" \
    -v "$out:/build/out:Z" \
    -e CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-}" \
    -w "$B_SRC" \
    "$IMAGE" bash -c "rustup target add $TARGET >/dev/null && tools/package.sh --in-container"
else
  have=$(rustc -vV | sed -n 's/^release: //p')
  # Distribution builds (Fedora, Homebrew) of the same version use other
  # LLVM builds and give other bytes: only rustup's official toolchain.
  if [[ "$have" != "$TOOLCHAIN" || "$(rustc --print sysroot)" != *rustup* ]]; then
    echo "package.sh: needs the rustup toolchain $TOOLCHAIN (found rustc $have at $(rustc --print sysroot))." >&2
    echo "  Run it with --container, or install rustup (rust-toolchain.toml pins $TOOLCHAIN)." >&2
    exit 1
  fi
  build "$root" "$vendor" "$work/target" "$out"
fi

echo "Package: $out/$PKG"
cat "$out/$PKG.sha256"
