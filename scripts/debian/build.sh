#!/bin/bash

# Script collects binaries and keys and builds deb archives.
# Supports parallel builds via MINA_DEB_JOBS (default: nproc, fallback 1).

set -eou pipefail

# Respect pre-existing SCRIPTPATH (allows test suites to source build.sh).
SCRIPTPATH="${SCRIPTPATH:-$( cd "$(dirname "$0")" ; pwd -P )}"
BUILD_DIR=${BUILD_DIR:-"${SCRIPTPATH}/../../_build"}

# Check if BUILD_DIR exists
if [[ ! -d "$BUILD_DIR" ]]; then
  echo "Error: BUILD_DIR '$BUILD_DIR' does not exist."
  echo "This means the build process has not been completed successfully or the directory is incorrect."
  echo "Please ensure you have built the applications first, or check if:"
  echo "  - You are running this script from the correct directory (if not using BUILD_DIR, run it from the root of the project)"
  echo "  - BUILD_DIR environment variable is set correctly (if using BUILD_DIR)"
  echo "  - The build process completed successfully"
  exit 1
fi

# The codename and architecture the caller asked for. The scripts sourced
# below give both a default value, so they are read before them.
MINA_DEB_CODENAME_GIVEN="${MINA_DEB_CODENAME:-}"
ARCHITECTURE_GIVEN="${ARCHITECTURE:-}"

source "${SCRIPTPATH}"/../export-git-env-vars.sh

# shellcheck disable=SC1090
BUILD_DIR="${BUILD_DIR}" source "${SCRIPTPATH}/builder-helpers.sh"

# ---------------------------------------------------------------------------
# Token → output mapping
# ---------------------------------------------------------------------------

# resolve_deb_output: maps a build token to the **debian package name**
# (without version/arch suffix) that it produces.
# Prints the package name to stdout. Exits non-zero for unknown tokens.
resolve_deb_output() {
  local token="$1"

  case "$token" in
    # Simple single-name packages
    logproc)               echo "mina-logproc" ;;
    tx_tools)              echo "mina-tx-tools" ;;
    test_executive)        echo "mina-test-executive" ;;
    functional_test_suite) echo "mina-test-suite" ;;
    delegation_verify)     echo "mina-delegation-verify" ;;
    daemon_storage_toolbox) echo "mina-daemon-storage-toolbox" ;;

    # Rosetta packages
    rosetta_generic) echo "mina-rosetta-generic${DEB_SUFFIX}" ;;
    rosetta_mainnet) echo "mina-rosetta-mainnet${DEB_SUFFIX}" ;;
    rosetta_devnet)  echo "mina-rosetta-devnet${DEB_SUFFIX}" ;;

    # Archive packages
    archive_generic) echo "mina-archive-generic${DEB_SUFFIX}" ;;
    archive_mainnet) echo "mina-archive-mainnet${DEB_SUFFIX}" ;;
    archive_devnet)  echo "${MINA_ARCHIVE_DEB_NAME}" ;;

    # Daemon tent metapackages
    daemon_mainnet) echo "mina-mainnet" ;;
    daemon_devnet)  echo "mina-devnet" ;;

    # Config packages (regular and hardfork produce the same name;
    # requesting both in one invocation is a user error detected below.)
    daemon_mainnet_config)          echo "mina-mainnet-config" ;;
    daemon_devnet_config)           echo "mina-devnet-config" ;;
    daemon_mainnet_hardfork_config) echo "mina-mainnet-config" ;;
    daemon_devnet_hardfork_config)  echo "mina-devnet-config" ;;

    # Generic daemon package — network-agnostic. `daemon_generic` is the
    # canonical token emitted by Dhall; the networked aliases are accepted for
    # compatibility, but requesting any pair in one invocation is a bug.
    daemon_generic|daemon_mainnet_generic|daemon_devnet_generic)
      local _sfx="${DEB_SUFFIX#-}"
      echo "mina-generic${_sfx:+-${_sfx}}" ;;

    # Prefork / postfork / automode
    daemon_mainnet_prefork)  echo "mina-mainnet-prefork-${POSTFORK_CODENAME:-mesa}" ;;
    daemon_devnet_prefork)   echo "mina-devnet-prefork-${POSTFORK_CODENAME:-mesa}" ;;
    daemon_mainnet_postfork) echo "mina-mainnet-postfork-${POSTFORK_CODENAME:-mesa}" ;;
    daemon_devnet_postfork)  echo "mina-devnet-postfork-${POSTFORK_CODENAME:-mesa}" ;;
    daemon_mainnet_automode) echo "mina-mainnet-automode" ;;
    daemon_devnet_automode)  echo "mina-devnet-automode" ;;

    # Profile packages
    profile_mainnet) echo "mina-mainnet-profile" ;;
    profile_devnet)  echo "mina-devnet-profile" ;;
    profile_lightnet) echo "mina-lightnet" ;;
    profile_dev)      echo "mina-dev" ;;

    # Profile-generic tent metapackages
    profile_mainnet_generic) echo "mina-mainnet-generic" ;;
    profile_devnet_generic)  echo "mina-devnet-generic" ;;

    # Prefork genesis ledger packages
    prefork_mainnet_genesis_ledger) echo "mina-create-mainnet-prefork-genesis-ledger" ;;
    prefork_devnet_genesis_ledger)  echo "mina-create-devnet-prefork-genesis-ledger" ;;

    *)
      echo "Unsupported token '${token}' — cannot resolve to a known .deb package name" >&2
      return 1 ;;
  esac
}

# ---------------------------------------------------------------------------
# Package dispatch (unchanged logic, extracted to function)
# ---------------------------------------------------------------------------

resolve_and_build_package() {
  local package="$1"

  # TODO: consider further refactor on dhall's side so we can remove the name
  # resolving logic
  if [[ $(type -t "build_${package}_deb") == function ]]; then
    "build_${package}_deb"
    return
  fi

  if [[ "$package" =~ ^(archive|rosetta)_(mainnet|devnet)$ ]]; then
    "build_${BASH_REMATCH[1]}_deb" "${BASH_REMATCH[2]}"
    return
  fi

  if [[ "$package" =~ ^daemon_(mainnet|devnet)$ ]]; then
    build_daemon_tent_deb "${BASH_REMATCH[1]}"
    return
  fi

  if [[ "$package" == "daemon_generic" ]]; then
    build_daemon_generic_deb
    return
  fi

  if [[ "$package" =~ ^daemon_(mainnet|devnet)_(config|generic|hardfork_config|prefork|postfork|automode)$ ]]; then
    "build_daemon_${BASH_REMATCH[2]}_deb" "${BASH_REMATCH[1]}"
    return
  fi

  if [[ "$package" =~ ^prefork_(mainnet|devnet)_genesis_ledger$ ]]; then
    build_prefork_genesis_ledger_deb "${BASH_REMATCH[1]}"
    return
  fi

  if [[ "$package" =~ ^profile_(mainnet|devnet|lightnet|dev)$ ]]; then
    "build_profile_deb" "${BASH_REMATCH[1]}"
    return
  fi

  if [[ "$package" =~ ^profile_(mainnet|devnet)_generic$ ]]; then
    build_profile_generic_tent_deb "${BASH_REMATCH[1]}"
    return
  fi

  echo "Invalid debian package name '$package'"
  exit 1
}

# ---------------------------------------------------------------------------
# Duplicate-output validation
# ---------------------------------------------------------------------------

# validate_unique_outputs: checks that every token in the given array resolves
# to a unique .deb package name.  Exits non-zero on the first collision.
#
# Usage:  validate_unique_outputs targets_array
validate_unique_outputs() {
  local -n _tokens=$1
  local -A seen
  local pkg

  for t in "${_tokens[@]}"; do
    if ! pkg=$(resolve_deb_output "$t"); then
      echo "ERROR: Cannot resolve token '${t}' to a .deb package. Aborting." >&2
      return 1
    fi
    if [[ -n "${seen[$pkg]:-}" ]]; then
      echo "ERROR: Duplicate .deb output detected!" >&2
      echo "  Token '${t}' and token '${seen[$pkg]}' both produce package '${pkg}'" >&2
      echo "  Each requested token must produce a unique .deb file." >&2
      echo "  Remove one of these tokens from the build invocation." >&2
      return 1
    fi
    seen[$pkg]="$t"
  done
}

# ---------------------------------------------------------------------------
# Build with the dune rules of packaging/debian
# ---------------------------------------------------------------------------

# MINA_DEB_BUILDER selects what builds the packages:
#
#   bash (default)  The functions of builder-helpers.sh. They take the
#                   binaries that are already in BUILD_DIR.
#   dune            The rules of packaging/debian, in the workspace
#                   dune-workspace.packaging. dune builds the binaries and the
#                   packages, and builds again only what has a changed input.
#
# With dune, a package is built for the system and the architecture the build
# runs on. DUNE_INSTRUMENT_WITH selects the instrumented variant, which is the
# dune context deb-instrumented.

# dune_alias_of_token: prints the directory of packaging/debian that has the
# rule for a build token, and the alias the rule is in.
dune_alias_of_token() {
  local token="$1" package

  case "$token" in
    daemon_mainnet_hardfork_config)
      echo "mina-mainnet-hardfork-config hardfork-debs"
      return ;;
    daemon_devnet_hardfork_config)
      echo "mina-devnet-hardfork-config hardfork-debs"
      return ;;
  esac

  package=$(resolve_deb_output "$token") || return 1
  # A directory has the name of its package without the variant suffix.
  echo "${package%"${DEB_SUFFIX}"} debs"
}

# check_dune_build_system: stops if the caller asked for a codename or an
# architecture that is not the one of this system.
check_dune_build_system() {
  local codename architecture

  # shellcheck disable=SC1091
  codename=$(. /etc/os-release && echo "${VERSION_CODENAME:-}")
  if [[ -n "$MINA_DEB_CODENAME_GIVEN" && "$MINA_DEB_CODENAME_GIVEN" != "$codename" ]]; then
    echo "ERROR: MINA_DEB_CODENAME is '${MINA_DEB_CODENAME_GIVEN}', but this system is '${codename}'." >&2
    echo "  The dune rules build packages for the system they run on." >&2
    return 1
  fi

  architecture=$(dpkg --print-architecture)
  if [[ -n "$ARCHITECTURE_GIVEN" && "$ARCHITECTURE_GIVEN" != "$architecture" ]]; then
    echo "ERROR: ARCHITECTURE is '${ARCHITECTURE_GIVEN}', but this system is '${architecture}'." >&2
    echo "  The dune rules build packages for the architecture they run on." >&2
    return 1
  fi
}

# build_with_dune: builds the packages of the given tokens with the dune
# rules, and copies each .deb to BUILD_DIR.
build_with_dune() {
  local -a tokens=("$@")
  local repo_root context token directory alias deb
  local -a directories=() aliases=() debs=()
  local found

  repo_root="$(cd "${SCRIPTPATH}/../.." && pwd -P)"

  if [[ "${DUNE_PROFILE}" == lightnet ]]; then
    echo "ERROR: MINA_DEB_BUILDER=dune has no lightnet variant of the packages." >&2
    return 1
  fi

  check_dune_build_system

  context=deb
  if [[ -v DUNE_INSTRUMENT_WITH ]]; then
    context="deb-instrumented"
  fi

  for token in "${tokens[@]}"; do
    read -r directory alias < <(dune_alias_of_token "$token")
    directories+=("$directory")
    aliases+=("@_build/${context}/packaging/debian/${directory}/${alias}")
    case "$token" in
      *_hardfork_config)
        # A rule runs in the build directory of dune, so it needs absolute
        # paths. A relative path here starts at BUILD_DIR, as it does for
        # builder-helpers.sh.
        local tarball
        local -a tarballs=()
        RUNTIME_CONFIG_JSON=$(realpath "${RUNTIME_CONFIG_JSON:?must be set to build ${token}}")
        for tarball in ${LEDGER_TARBALLS:?must be set to build ${token}}; do
          tarballs+=("$(realpath "$tarball")")
        done
        LEDGER_TARBALLS="${tarballs[*]}"
        export RUNTIME_CONFIG_JSON LEDGER_TARBALLS
        ;;
      *_postfork)
        if [[ -n "${PREFORK_LEGACY_VERSION:-}" ]]; then
          PREFORK_GITHASH_CONFIG=$(resolve_prefork_config_hash "${PREFORK_LEGACY_VERSION##*-}")
          export PREFORK_GITHASH_CONFIG
        fi
        ;;
    esac
  done

  # The values the rules read from the environment.
  export MINA_DEB_VERSION GITHASH_CONFIG GITTAG LEDGER_TARBALLS_DIR
  export MINA_COMMIT_SHA1="${MINA_COMMIT_SHA1:-$(git rev-parse --verify HEAD)}"
  export BUILDKITE_BUILD_URL="${BUILD_URL}"
  if [[ -n "${PREFORK_LEGACY_VERSION:-}" ]]; then
    export PREFORK_LEGACY_VERSION
  fi

  "${repo_root}/packaging/debian/ensure-deb-toolkit.sh"

  echo "--- Building ${#tokens[@]} debian package(s) with dune (context ${context})"
  # The context sets the instrumentation. With DUNE_INSTRUMENT_WITH in the
  # environment, dune also instruments the deb context.
  (cd "$repo_root" \
    && env -u DUNE_INSTRUMENT_WITH \
      dune build --workspace dune-workspace.packaging "${aliases[@]}")

  for directory in "${directories[@]}"; do
    found=0
    for deb in "${repo_root}/_build/${context}/packaging/debian/${directory}"/*.deb; do
      if [[ -f "$deb" ]]; then
        install -m 0644 "$deb" "${BUILD_DIR}/"
        debs+=("${BUILD_DIR}/$(basename "$deb")")
        found=1
      fi
    done
    if [[ "$found" -eq 0 ]]; then
      echo "ERROR: packaging/debian/${directory} has no rule that builds a .deb in the dune context ${context}." >&2
      return 1
    fi
  done

  echo "--- Built ${#debs[@]} debian package(s):"
  for deb in "${debs[@]}"; do
    printf '%s  %s  %s\n' "$(sha256sum "$deb" | cut -d' ' -f1)" \
      "$(du -h "$deb" | cut -f1)" "$(basename "$deb")"
  done
}

# ---------------------------------------------------------------------------
# Build execution
# ---------------------------------------------------------------------------

default_targets=(
  profile_devnet
  profile_devnet_generic
  profile_mainnet
  profile_mainnet_generic
  profile_lightnet
  logproc
  archive_generic
  archive_devnet
  archive_mainnet
  tx_tools
  daemon_mainnet
  daemon_mainnet_config
  daemon_generic
  daemon_devnet
  daemon_devnet_config
  rosetta_generic
  rosetta_mainnet
  rosetta_devnet
  test_executive
  functional_test_suite
  delegation_verify
)

_build_one() {
  local token="$1"
  echo "--- Building: ${token} ($(basename "$BUILDDIR"))"
  resolve_and_build_package "$token"
}

print_worker_log() {
  local token="$1"
  local log_file="$2"
  local status="$3"

  echo "--- [worker:${token}] output (exit ${status})"
  if [[ -f "$log_file" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      printf '%s\n' "$line"
    done < "$log_file"
  else
    echo "ERROR: Missing worker log file: ${log_file}" >&2
  fi
  echo "--- [worker:${token}] output end"
}

main() {
  local -a targets
  targets=("$@")
  if [ $# -eq 0 ]; then
    echo "No arguments supplied. Building all known debian packages"
    targets=("${default_targets[@]}")
  fi

  # Phase 1: Validate unique outputs.
  validate_unique_outputs targets

  case "${MINA_DEB_BUILDER:-bash}" in
    bash) ;;
    dune)
      build_with_dune "${targets[@]}"
      return
      ;;
    *)
      echo "ERROR: MINA_DEB_BUILDER='${MINA_DEB_BUILDER}' is not 'bash' or 'dune'." >&2
      exit 1
      ;;
  esac

  # Phase 2: Build.
  local mina_deb_jobs
  mina_deb_jobs="${MINA_DEB_JOBS:-$(nproc 2>/dev/null || echo 1)}"

  if [[ "$mina_deb_jobs" -le 1 ]]; then
    echo "--- Building ${#targets[@]} debian package(s) serially (MINA_DEB_JOBS=${mina_deb_jobs})"
    local safe_token
    for t in "${targets[@]}"; do
      safe_token="${t//[^a-zA-Z0-9_-]/_}"
      BUILDDIR="${BUILD_DIR}/deb-build/${safe_token}"
      export BUILDDIR
      mkdir -p "$BUILDDIR"
      # No "|| exit 1" here: in such a list bash ignores "set -e" in all of
      # _build_one, and a failed command (for example a cp of a missing
      # binary) does not stop the build. "set -e" stops it.
      _build_one "$t"
    done
  else
    echo "--- Building ${#targets[@]} debian package(s) with up to ${mina_deb_jobs} parallel jobs"
    local safe_token worker_dir pid token log_dir log_file finished_pid status
    local -a pids=()
    local -A worker_tokens=()
    local -A worker_logs=()
    local failed=0

    log_dir="${BUILD_DIR}/deb-build/logs"
    mkdir -p "$log_dir"

    # Wait until one worker has finished, then report it in finished_pid and
    # its exit code in status.
    #
    # "wait -n -p finished_pid" gives both in one step, but the -p option needs
    # bash 5.1 and the CI agents have bash 5.0. So do it in two steps:
    #
    #   1. "wait -n" (bash 4.3) blocks until any worker ends. It gives the exit
    #      code but not the PID.
    #   2. Find which worker ended. bash takes a background child out of the
    #      process table as soon as it ends, so "kill -0" fails for that one
    #      only. "wait" on it then still gives its exit code, also after step 1
    #      has already collected it.
    #
    # This holds no delay and does not poll, so a worker is reported at the
    # moment it ends. A worker that an external signal stops, for example the
    # out-of-memory killer, is found in the same way.
    reap_finished_worker() {
      local candidate
      finished_pid=""
      while [[ -z "$finished_pid" ]]; do
        # "|| true" because this script runs under "set -e" and a worker that
        # fails makes "wait -n" give its non-zero exit code. The code is read
        # again below, for the worker that is known.
        wait -n || true
        for candidate in "${pids[@]}"; do
          if ! kill -0 "$candidate" 2>/dev/null; then
            finished_pid="$candidate"
            break
          fi
        done
      done

      if wait "$finished_pid"; then
        status=0
      else
        status=$?
      fi

      token="${worker_tokens[$finished_pid]}"
      log_file="${worker_logs[$finished_pid]}"
      print_worker_log "$token" "$log_file" "$status"

      if [[ "$status" -ne 0 ]]; then
        echo "ERROR: Worker for token '${token}' (PID ${finished_pid}) failed" >&2
        failed=1
      fi

      local -a remaining=()
      for pid in "${pids[@]}"; do
        if [[ "$pid" != "$finished_pid" ]]; then
          remaining+=("$pid")
        fi
      done
      pids=("${remaining[@]}")
      unset 'worker_tokens[$finished_pid]'
      unset 'worker_logs[$finished_pid]'
    }

    for t in "${targets[@]}"; do
      while [[ "${#pids[@]}" -ge "$mina_deb_jobs" ]]; do
        reap_finished_worker
      done

      safe_token="${t//[^a-zA-Z0-9_-]/_}"
      worker_dir="${BUILD_DIR}/deb-build/${safe_token}"
      log_file="${log_dir}/${safe_token}.log"
      mkdir -p "$worker_dir"
      (
        export BUILDDIR="$worker_dir"
        echo "--- [worker] Building: ${t} ($(basename "$BUILDDIR"))"
        resolve_and_build_package "$t"
      ) > "$log_file" 2>&1 &
      pid=$!
      pids+=("$pid")
      worker_tokens[$pid]="$t"
      worker_logs[$pid]="$log_file"
    done

    while [[ "${#pids[@]}" -gt 0 ]]; do
      reap_finished_worker
    done

    if [[ $failed -ne 0 ]]; then
      echo "ERROR: One or more debian package builds failed. See above for details." >&2
      exit 1
    fi
    echo "--- All ${#targets[@]} debian packages built successfully."
  fi
}

# Only run main when executed directly (not sourced, e.g., in tests).
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
