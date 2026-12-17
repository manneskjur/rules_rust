"""Prebuilt rules_rust helpers, pinned by URL and sha256.

rules_rust compiles its own helpers (the process wrapper, the build script
runner, the Cargo.toml, rustdoc, coverage and lint test helpers, and the
allocator shim) from source in every build that uses it. This
extension provides them as prebuilt artefacts instead, built once from the
pinned rules_rust sources and downloaded by sha256, the way
`CARGO_BAZEL_URLS`/`CARGO_BAZEL_SHA256S` provide cargo-bazel.

Only the root module configures it:

```python
prebuilt = use_extension("@rules_rust//rust:prebuilt_helpers.bzl", "prebuilt_helpers")
prebuilt.release(
    urls = ["https://example.com/releases/0.75.0-x.1/{artifact}"],
    sha256s = {
        "process_wrapper-x86_64-unknown-linux-gnu": "<sha256>",
        ...
    },
)
```

Tools run on the exec platform, so they are selected by the constraints of the
configuration they are built in: the rules reach them through `cfg = "exec"`
attributes, where that is the exec platform. The allocator library is linked
into the target, so it is selected by the target platform. A platform without
an artefact fails analysis; nothing falls back to a source build.
"""

# Helpers that run on the exec platform (`cfg = "exec"` or
# `config.exec("test")`), by their name in the hub repository. This is every
# binary rules_rust and rules_rust_pyo3 compile for their rules; libraries that
# rules link into user code, such as `//rust/runfiles`, are not helpers.
_TOOLS = [
    "cargo_build_script_runner",
    "cargo_toml_info",
    "cargo_toml_variable_extractor",
    "collect_rust_coverage",
    "dir_zipper",
    "lint_test_runner",
    "no_binary",
    "process_wrapper",
    "pyo3_stubgen",
    "rustdoc_compile_wrapper",
    "rustdoc_test_runner",
    "rustdoc_test_writer",
]

# Static libraries linked into the target.
_LIBRARIES = [
    "allocator_library",
]

# Every triple an artefact may be published for, and the constraints that
# select it.
_TRIPLES = {
    "aarch64-apple-darwin": ["@platforms//os:macos", "@platforms//cpu:aarch64"],
    "aarch64-unknown-linux-gnu": ["@platforms//os:linux", "@platforms//cpu:aarch64"],
    "x86_64-pc-windows-msvc": ["@platforms//os:windows", "@platforms//cpu:x86_64"],
    "x86_64-unknown-linux-gnu": ["@platforms//os:linux", "@platforms//cpu:x86_64"],
}

HUB_REPOSITORY = "rules_rust_prebuilt_helpers"

def artifact_name(name, triple):
    """The release asset name of a helper built for a triple.

    Args:
        name (str): A helper in `_TOOLS` or `_LIBRARIES`.
        triple (str): A triple in `_TRIPLES`.

    Returns:
        str: The asset's file name.
    """
    windows = "windows" in triple
    if name in _LIBRARIES:
        return "{}-{}.{}".format(name, triple, "lib" if windows else "a")
    return "{}-{}{}".format(name, triple, ".exe" if windows else "")

def _artifact_impl(repository_ctx):
    repository_ctx.download(
        url = repository_ctx.attr.urls,
        output = repository_ctx.attr.artifact,
        sha256 = repository_ctx.attr.sha256,
        executable = repository_ctx.attr.executable,
    )
    repository_ctx.file("BUILD.bazel", 'exports_files(["{}"], visibility = ["//visibility:public"])\n'.format(
        repository_ctx.attr.artifact,
    ))

_artifact = repository_rule(
    implementation = _artifact_impl,
    doc = "Downloads one prebuilt helper by sha256.",
    attrs = {
        "artifact": attr.string(mandatory = True),
        "executable": attr.bool(mandatory = True),
        "sha256": attr.string(mandatory = True),
        "urls": attr.string_list(mandatory = True),
    },
)

_HUB_DEFS = '''\
def _tool_impl(ctx):
    # A rule rather than the bare file: some rules_rust attributes that take the
    # process wrapper accept executables but not files.
    src = ctx.file.src
    out = ctx.actions.declare_file(ctx.label.name + (".exe" if src.basename.endswith(".exe") else ""))
    ctx.actions.symlink(output = out, target_file = src, is_executable = True)
    return [DefaultInfo(files = depset([out]), executable = out)]

tool = rule(
    implementation = _tool_impl,
    attrs = {"src": attr.label(allow_single_file = True, mandatory = True)},
    executable = True,
)

def _missing_impl(ctx):
    fail("rules_rust is patched to use prebuilt helpers, and the root module's prebuilt_helpers.release declares no `{}` artefact for any platform".format(ctx.attr.helper))

missing = rule(implementation = _missing_impl, attrs = {"helper": attr.string()})
'''

def _hub_impl(repository_ctx):
    # artifacts: "<name>|<triple>" -> "@<repo>//:<file>"
    by_name = {}
    for key, label in repository_ctx.attr.artifacts.items():
        name, triple = key.split("|")
        by_name.setdefault(name, {})[triple] = label

    lines = [
        'load("@rules_cc//cc:cc_import.bzl", "cc_import")',
        'load(":defs.bzl", "missing", "tool")',
        "",
        'package(default_visibility = ["//visibility:public"])',
        "",
    ]
    for triple, constraints in sorted(_TRIPLES.items()):
        lines.append("config_setting(name = {}, constraint_values = {})".format(repr(triple), repr(constraints)))
    lines.append("")

    for name in _TOOLS + _LIBRARIES:
        triples = by_name.get(name, {})
        if not triples:
            lines.append("missing(name = {}, helper = {})".format(repr(name), repr(name)))
            continue
        branches = {}
        for triple, label in sorted(triples.items()):
            if name in _LIBRARIES:
                imported = "{}_{}".format(name, triple)
                lines.append("cc_import(name = {}, static_library = {})".format(repr(imported), repr(label)))
                branches[":" + triple] = ":" + imported
            else:
                wrapped = "{}_{}".format(name, triple)
                lines.append("tool(name = {}, src = {})".format(repr(wrapped), repr(label)))
                branches[":" + triple] = ":" + wrapped
        lines.append("alias(name = {}, actual = select({}, no_match_error = {}))".format(
            repr(name),
            repr(branches),
            repr("No prebuilt `{}` for this {} platform; the root module's prebuilt_helpers.release publishes it for: {}".format(
                name,
                "target" if name in _LIBRARIES else "exec",
                ", ".join(sorted(triples)),
            )),
        ))
    repository_ctx.file("BUILD.bazel", "\n".join(lines) + "\n")
    repository_ctx.file("defs.bzl", _HUB_DEFS)

_hub = repository_rule(
    implementation = _hub_impl,
    doc = "Selects each prebuilt helper by platform.",
    attrs = {
        "artifacts": attr.string_dict(mandatory = True),
    },
)

def _prebuilt_helpers_impl(module_ctx):
    releases = []
    for mod in module_ctx.modules:
        for release in mod.tags.release:
            if not mod.is_root:
                fail("prebuilt_helpers.release may only be declared by the root module, not by `{}`".format(mod.name))
            releases.append(release)
    if len(releases) != 1:
        fail("rules_rust is patched to use prebuilt helpers: the root module must declare exactly one prebuilt_helpers.release, found {}".format(len(releases)))
    release = releases[0]
    if not release.urls:
        fail("prebuilt_helpers.release needs at least one url template")
    for template in release.urls:
        if "{artifact}" not in template:
            fail("prebuilt_helpers.release url template `{}` has no `{{artifact}}` placeholder".format(template))

    known = {}
    for name in _TOOLS + _LIBRARIES:
        for triple in _TRIPLES:
            known[artifact_name(name, triple)] = (name, triple)
    unknown = [key for key in release.sha256s if key not in known]
    if unknown:
        fail("prebuilt_helpers.release names unknown artefacts {}; known: {}".format(sorted(unknown), sorted(known)))

    artifacts = {}
    for artifact, sha256 in release.sha256s.items():
        name, triple = known[artifact]
        repo = "rules_rust_prebuilt__{}__{}".format(name, triple.replace("-", "_"))
        _artifact(
            name = repo,
            artifact = artifact,
            executable = name in _TOOLS,
            sha256 = sha256,
            urls = [template.replace("{artifact}", artifact) for template in release.urls],
        )
        artifacts["{}|{}".format(name, triple)] = "@{}//:{}".format(repo, artifact)
    _hub(name = HUB_REPOSITORY, artifacts = artifacts)

    return module_ctx.extension_metadata(reproducible = True)

prebuilt_helpers = module_extension(
    implementation = _prebuilt_helpers_impl,
    doc = "Provides rules_rust's helpers as prebuilt, hashed artefacts.",
    tag_classes = {
        "release": tag_class(
            doc = "Where the prebuilt helpers are published, and their sha256s.",
            attrs = {
                "sha256s": attr.string_dict(
                    doc = "The sha256 of each artefact, keyed by its asset name, e.g. `process_wrapper-x86_64-unknown-linux-gnu`.",
                    mandatory = True,
                ),
                "urls": attr.string_list(
                    doc = "URL templates, tried in order; `{artifact}` is replaced by the asset name.",
                    mandatory = True,
                ),
            },
        ),
    },
)
