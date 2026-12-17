# Oja patches: prebuilt rules_rust helpers

rules_rust 0.75.0 compiles its own helpers from source in every build that uses it. These patches make it download them instead, pinned by sha256, from the releases that `.github/workflows/oja-prebuilt.yml` builds from the unmodified upstream tag. Oja keeps rules_rust and rules_rust_pyo3 0.75.0 from the BCR and applies the patches with `single_version_override`.

| Patch | Module | What it does |
|---|---|---|
| `rules_rust-0001-prebuilt-helpers.patch` | rules_rust | Adds `//rust:prebuilt_helpers.bzl`, a module extension that downloads each helper by URL and sha256 and selects it by platform in the hub repository `@rules_rust_prebuilt_helpers`. Makes every binary rules_rust compiles for its rules an alias to the hub (table below); their source targets are renamed `*_source`. |
| `rules_rust-0002-prebuilt-allocator-library.patch` | rules_rust | Makes `//ffi/cc/allocator_library` use the prebuilt shim for the target platform. Windows keeps upstream's empty library. Optional: drop it to keep the source build. |
| `rules_rust_pyo3-0001-prebuilt-stubgen.patch` | rules_rust_pyo3 | Makes `pyo3_extension` run the prebuilt stub generator, and makes `rust_pyo3_toolchain.pyo3_introspection` optional. |

## Helpers

Every Rust binary rules_rust 0.75.0 compiles for its rules is prebuilt. The asset name is `<helper>-<triple>` (`.exe` on Windows).

| Helper | Label | Reached through |
|---|---|---|
| `process_wrapper` | `//util/process_wrapper` | `_process_wrapper` (`cfg = "exec"`) of every Rust rule, `rust_doc`, `rust_doc_test`, clippy and rustfmt |
| `cargo_build_script_runner` | `//cargo/private/cargo_build_script_runner:runner` | `cargo_build_script._cargo_build_script_runner` (`cfg = "exec"`) |
| `no_binary` | `//cargo/private:no_binary` | `cargo_build_script._fallback_ar`/`_fallback_cc`/`_fallback_cxx` (`cfg = "exec"`), copies named `no_ar`, `no_cc`, `no_cxx` |
| `cargo_toml_variable_extractor` | `//cargo/private/cargo_toml_variable_extractor` | `cargo_toml_env_vars` (`cfg = "exec"`) |
| `cargo_toml_info` | `//cargo/private/cargo_toml_info` | `extract_cargo_lints` (`cfg = "exec"`) |
| `collect_rust_coverage` | `//rust/coverage:collect_rust_coverage` | `_collect_cc_coverage` (`config.exec("test")`) of `rust_binary` and `rust_test` |
| `rustdoc_compile_wrapper` | `//rust/private/rustdoc:rustdoc_compile_wrapper` | `rust_doc_test._rustdoc_compile_wrapper` (`cfg = "exec"`) |
| `rustdoc_test_writer` | `//rust/private/rustdoc:rustdoc_test_writer` | `rust_doc_test._test_writer` (`cfg = "exec"`) |
| `rustdoc_test_runner` | `//rust/private/rustdoc:rustdoc_test_runner` | `rust_doc_test._test_runner_bin` (`config.exec("test")`); it is the test's executable |
| `dir_zipper` | `//rust/private/rustdoc/dir_zipper` | `rust_doc._dir_zipper` (`cfg = "exec"`) |
| `lint_test_runner` | `//rust/private/lint_test_runner` | `rust_clippy_test`/`rustfmt_test` `_runner` (`config.exec("test")`) |
| `pyo3_stubgen` | rules_rust_pyo3 `//private:stubgen` | `pyo3_extension` |
| `allocator_library` | `//ffi/cc/allocator_library` | linked into the target (patch 0002) |

Libraries stay source builds. `//rust/runfiles` is a library that Rust code using runfiles links, compiled for whichever configuration that code is built in; it is not a helper. Before this patch the rustdoc test writer and runner also compiled it in the exec configuration; prebuilt, they no longer do. Developer-run binaries that no rule depends on (`//tools/rustfmt`, `//tools/rust_analyzer`, `//tools/upstream_wrapper`, `//cargo/private:copy_file`) are not patched.

Tools are reached through `cfg = "exec"` or `config.exec("test")` attributes, so the hub's `select` matches the exec platform. The allocator shim is linked into the target, so its `select` matches the target platform. Nothing falls back to a source build:

- A platform without an artefact fails analysis with `No prebuilt <helper> for this exec platform`.
- A helper with no artefact on any platform fails analysis when it is used.
- A root module that declares no `prebuilt_helpers.release` fails when the extension is evaluated.

## Consuming

The release publishes `SHA256SUMS`; the `sha256s` keys are its file names.

```python
bazel_dep(name = "rules_rust", version = "0.75.0")
bazel_dep(name = "rules_rust_pyo3", version = "0.75.0")

single_version_override(
    module_name = "rules_rust",
    patch_strip = 1,
    patches = [
        "//third_party/rules_rust:rules_rust-0001-prebuilt-helpers.patch",
        "//third_party/rules_rust:rules_rust-0002-prebuilt-allocator-library.patch",
    ],
)

single_version_override(
    module_name = "rules_rust_pyo3",
    patch_strip = 1,
    patches = ["//third_party/rules_rust:rules_rust_pyo3-0001-prebuilt-stubgen.patch"],
)

rust_prebuilt = use_extension("@rules_rust//rust:prebuilt_helpers.bzl", "prebuilt_helpers")
rust_prebuilt.release(
    urls = ["https://github.com/manneskjur/rules_rust/releases/download/0.75.0-oja.1/{artifact}"],
    sha256s = {
        "process_wrapper-x86_64-unknown-linux-gnu": "…",
        # … one entry per line of SHA256SUMS
    },
)
```

## Why upstream ships no prebuilt helpers

Searched bazelbuild/rules_rust issues and pull requests on 2026-12-17 for prebuilt, precompiled, `process_wrapper`, `cargo_toml_variable_extractor`, `cargo_toml_info`, allocator and `pyo3-introspection`.

| Helper | Stated reason |
|---|---|
| `process_wrapper` | None stated. Upstream builds it from source with a bootstrap wrapper. #3307 reports that bootstrap failing under remote execution on macOS. |
| `cargo_toml_variable_extractor` | None stated. #4437 (open) proposes a flag to turn the extractor off because of its build cost and #3433 (`ExtractCargoTomlEnvVars` flaking under remote execution). |
| `cargo_toml_info` | None stated. |
| allocator shim (`ffi/cc/allocator_library`) | None stated. Upstream treats it as a per-target `cc_library` that users may replace through `--@rules_rust//rust/settings:default_allocator_library`. |
| PyO3 `stubgen` / `pyo3-introspection` | None stated. #4423 (merged after 0.75.0) makes `pyo3_introspection` optional when stubs are off. |

cargo-bazel is the only upstream helper shipped prebuilt (`crate_universe/private/urls.bzl`). It runs on the host at fetch time, where no exec toolchain exists.

## Regenerating

The patches are the diff of branch `oja-prebuilt-0.75.0` against tag `0.75.0`: `oja-patches/regenerate.sh`.
