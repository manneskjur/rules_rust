#!/usr/bin/env bash
# Regenerates the Oja patches from this branch against the pinned upstream tag.
set -euo pipefail
cd "$(dirname "$0")/.."
base=0.75.0
git diff "$base" HEAD -- . ':!ffi' ':!extensions' ':!oja-patches' ':!.github' > oja-patches/rules_rust-0001-prebuilt-helpers.patch
git diff "$base" HEAD -- ffi > oja-patches/rules_rust-0002-prebuilt-allocator-library.patch
git diff --relative=extensions/pyo3 "$base" HEAD -- extensions/pyo3 > oja-patches/rules_rust_pyo3-0001-prebuilt-stubgen.patch
