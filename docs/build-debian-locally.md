# Building a Debian package locally

You can build Mina's Debian packages locally — useful when iterating on
packaging changes or when you want to feed a local `.deb` into a
[local Docker build](./build-docker-locally.md).

## Prerequisites

- A working OCaml dev environment — see
  [setup-linux.md](./setup-linux.md), [setup-macos.md](./setup-macos.md),
  or [setup-docker.md](./setup-docker.md).
- The native build dependencies installed (`make build` should succeed).
- `deb-toolkit`, `fakeroot` and `dpkg-deb`. `deb-toolkit` writes the control
  file and builds the package. It is in the `mina-release-toolkit` package
  ([releases](https://github.com/MinaProtocol/mina-release-toolkit/releases)),
  and the toolchain image has it. The build finds it on `PATH`, or you can set
  `DEB_TOOLKIT` to its path.

## Steps

1. Build the binaries:

    ```sh
    make build
    ```

2. Build the Debian package. For example, mina-devnet on Ubuntu/Debian:

    ```sh
    ./scripts/debian/build.sh daemon_devnet
    ```

The `scripts/debian/build.sh` orchestrator builds individual packages by
name; see
[`scripts/debian/builder-helpers.sh`](../scripts/debian/builder-helpers.sh)
for the full list of supported package targets and the
`MINA_DEB_CODENAME` / `MINA_DEB_VERSION` / `DUNE_PROFILE` /
`MINA_DEB_RELEASE` environment variables that customize the build.

The package landing place defaults to `_build/`. That's also where
[`build-docker-locally.md`](./build-docker-locally.md) expects to find
the `.deb` when wiring a local Docker build to a local apt repo.

## Build with the dune rules

`packaging/debian` has one directory for each package, with a dune rule that
builds the package. The rules are in the workspace `dune-workspace.packaging`,
so a usual `dune build` does not see them. With `MINA_DEB_BUILDER=dune`,
`build.sh` builds the packages through these rules:

```sh
make libp2p_helper
MINA_DEB_BUILDER=dune ./scripts/debian/build.sh daemon_generic logproc
```

- dune builds the binaries that a package needs, so `make build` is not
  necessary. `libp2p_helper` is a Go binary that dune does not build.
- A package is built for the system and the architecture the build runs on.
  The library dependencies come from `dpkg-shlibdeps`. If `MINA_DEB_CODENAME`
  or `ARCHITECTURE` is set to another value, the build stops.
- `DUNE_INSTRUMENT_WITH` selects the instrumented variant of the packages.
- `build.sh` runs `packaging/debian/ensure-deb-toolkit.sh` first. If
  `deb-toolkit` is not on `PATH`, that script downloads the
  `mina-release-toolkit` package and installs it with `apt-get` (through
  `sudo` when you are not root).
- The `.deb` files are copied to `_build/`, as with the default builder.

You can also run dune directly. The packages are then in
`_build/deb/packaging/debian/<package>/` (and in `_build/deb-instrumented/`
for the instrumented variant):

```sh
# One package
dune build --workspace dune-workspace.packaging @packaging/debian/mina-logproc/debs
# All packages
dune build --workspace dune-workspace.packaging @packaging/debs
```

The rules read these environment variables: `MINA_DEB_VERSION`,
`MINA_COMMIT_SHA1`, `BUILDKITE_BUILD_URL`, `GITHASH_CONFIG` and
`LEDGER_TARBALLS_DIR` (config packages), `GITTAG` (storage toolbox),
`PREFORK_LEGACY_VERSION` and `PREFORK_GITHASH_CONFIG` (automode packages),
`RUNTIME_CONFIG_JSON` and `LEDGER_TARBALLS` (hard fork config packages).
`build.sh` sets them.

### Check what a package holds

Each package directory has a file `expected`: the control fields of the
package, and the mode, owner and path of each of its files.
`packaging/debian/summary.expected` is an overview of all packages. The
instrumented variant has the files `expected-instrumented` and
`summary-instrumented.expected`. The alias `deb-check` builds the packages
and compares them with these files:

```sh
dune build --workspace dune-workspace.packaging @packaging/deb-check
```

When you change a package on purpose, `dune promote` copies the new output to
the `expected` files. The change then shows in the diff of your pull request.
