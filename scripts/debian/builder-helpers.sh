#!/bin/bash
set -euo pipefail

SCRIPTPATH="${SCRIPTPATH:-"$( cd "$(dirname "$0")" ; pwd -P )"}"
BUILD_DIR=${BUILD_DIR:-"${SCRIPTPATH}/../../_build"}
BUILD_URL=${BUILD_URL:-${BUILDKITE_BUILD_URL:-"local build from '$(hostname)' \
  host"}}
MINA_DEB_CODENAME=${MINA_DEB_CODENAME:-"bullseye"}
MINA_DEB_VERSION=${MINA_DEB_VERSION:-"0.0.0-experimental"}
MINA_DEB_RELEASE=${MINA_DEB_RELEASE:-"unstable"}
ARCHITECTURE=${ARCHITECTURE:-"amd64"}

# MINA_DEB_RELEASE is the channel: the apt component the packages built here
# are published into. It can now be set by a release pipeline rather than only
# by the job definition, so it is checked against the channels that actually
# exist.
#
# The check lives here, in bash, because Dhall cannot do it: it has no Text
# equality, so the value travels from the pipeline as an unvalidated string.
# Without this a typo does not fail -- deb-s3 would create a component named
# after it and publish there, and nothing downstream would notice.
#
# Keep in step with Channel in buildkite/src/Constants/DebianChannel.dhall.
MINA_DEB_KNOWN_RELEASES=(
  unstable develop compatible master itn umt umt-mainnet
  devnet alpha beta experimental stable
)
if [[ ! " ${MINA_DEB_KNOWN_RELEASES[*]} " == *" ${MINA_DEB_RELEASE} "* ]]; then
  echo "❌ MINA_DEB_RELEASE='${MINA_DEB_RELEASE}' is not a known channel." >&2
  echo "   Known: ${MINA_DEB_KNOWN_RELEASES[*]}" >&2
  echo "   This becomes the apt component, so a name that is not a real" >&2
  echo "   channel would publish somewhere nobody reads." >&2
  exit 1
fi

# Helper script to include when building deb archives.

echo "--- Setting up the environment to build debian packages..."
cd "${BUILD_DIR}" || exit 1


source "${SCRIPTPATH}/../export-git-env-vars.sh"


# SUGGESTED_DEPS should only be used for Suggests, not Depends.
SUGGESTED_DEPS="jq, wget"

TEST_EXECUTIVE_DEPS=", mina-logproc, python3, docker-ce, libpq5 "

case "${MINA_DEB_CODENAME}" in
  noble)
    SHARED_DEPS="libssl3t64, libgmp10, libgomp1, tzdata, liblmdb0"
    DAEMON_DEPS=", libffi8, libjemalloc2, libpq-dev, libproc2-0, mina-logproc, curl"
    ARCHIVE_DEPS="libssl3t64, libgomp1, libpq-dev, libjemalloc2, curl"
    ;;
  jammy)
    SHARED_DEPS="libssl3, libgmp10, libgomp1, tzdata, liblmdb0"
    DAEMON_DEPS=", libffi8, libjemalloc2, libpq-dev, libprocps8, mina-logproc, curl"
    ARCHIVE_DEPS="libssl3, libgomp1, libpq-dev, libjemalloc2, curl"
  ;;
  bookworm)
    SHARED_DEPS="libssl3, libgmp10, libgomp1, tzdata, liblmdb0"
    DAEMON_DEPS=", libffi8, libjemalloc2, libpq-dev, libproc2-0, mina-logproc, curl"
    ARCHIVE_DEPS="libssl3, libgomp1, libpq-dev, libjemalloc2, curl"
    ;;
  bullseye|focal)
    SHARED_DEPS="libssl1.1, libgmp10, libgomp1, tzdata, liblmdb0"
    DAEMON_DEPS=", libffi7, libjemalloc2, libpq-dev, libprocps8, mina-logproc, curl"
    ARCHIVE_DEPS="libssl1.1, libgomp1, libpq-dev, libjemalloc2, curl"
    ;;
  *)
    echo "Unknown Debian codename provided: ${MINA_DEB_CODENAME}"; exit 1
    ;;
esac

MINA_DEB_NAME="mina-devnet"
MINA_ARCHIVE_DEB_NAME="mina-archive-devnet"
DUNE_PROFILE="${DUNE_PROFILE:-dev}"
DEB_SUFFIX=""


# Add suffix to debian to distinguish different profiles
# (mainnet/devnet/lightnet)
case "${DUNE_PROFILE}" in
  lightnet)
    # use dune profile as suffix but replace underscore to dashes so deb
    # builder won't complain
    _SUFFIX=${DUNE_PROFILE//_/-}
    DEB_SUFFIX="${_SUFFIX}"
    MINA_DEB_NAME="${MINA_DEB_NAME}-${DEB_SUFFIX}"
    MINA_ARCHIVE_DEB_NAME="${MINA_ARCHIVE_DEB_NAME}-${DEB_SUFFIX}"
    ;;
esac


#Add suffix to debian to distinguish instrumented packages
if [[ -v DUNE_INSTRUMENT_WITH ]]; then
    INSTRUMENTED_SUFFIX=instrumented
    MINA_DEB_NAME="${MINA_DEB_NAME}-${INSTRUMENTED_SUFFIX}"
    MINA_ARCHIVE_DEB_NAME="${MINA_ARCHIVE_DEB_NAME}-${INSTRUMENTED_SUFFIX}"
    DEB_SUFFIX="${DEB_SUFFIX}-${INSTRUMENTED_SUFFIX}"
fi

# Allow override via environment (set by build.sh for isolated parallel workers).
BUILDDIR="${BUILDDIR:-deb_build}"

# Ledger tarballs of the genesis configs, as <s3_data_hash>/<file name in S3>.
LEDGER_TARBALLS_DIR="${LEDGER_TARBALLS_DIR:-/var/storagebox/ledger-tarballs}"

# deb-toolkit (MinaProtocol/deb-toolkit) writes the control file and builds
# the package. It comes from PATH (the toolchain image has it), or from
# $DEB_TOOLKIT.
DEB_TOOLKIT="${DEB_TOOLKIT:-deb-toolkit}"

# Control fields of the next package, as `deb-toolkit build` arguments.
# create_control_file sets them and build_deb uses them.
DEB_CONTROL_ARGS=()

# Function to ease creation of Debian package control files
#   $1 - package name
#   $2 - Depends
#   $3 - description
#   $4 - Suggests (optional)
#   $5 - Replaces and Breaks (optional)
#   $6 - Provides (optional)
#   $7 - Conflicts (optional)
create_control_file() {

  echo "create_control_file inputs:"
  echo "Package Name: ${1}"
  echo "Dependencies: ${2}"
  echo "Description: ${3}"
  if [ -n "${4:-}" ]; then
    echo "Suggests: ${4}"
  fi
  if [ -n "${5:-}" ]; then
    echo "Replaces/Breaks: ${5}"
  fi
  if [ -n "${6:-}" ]; then
    echo "Provides: ${6}"
  fi
  if [ -n "${7:-}" ]; then
    echo "Conflicts: ${7}"
  fi
  # Make sure the directory exists
  mkdir -p "${BUILDDIR}"

  # Also clean the binary directory that all packages need
  rm -rf "${BUILDDIR}/usr/local/bin"

  DEB_CONTROL_ARGS=(
    --package-name "${1}"
    --version "${MINA_DEB_VERSION}"
    --codename "${MINA_DEB_CODENAME}"
    --architecture "${ARCHITECTURE}"
    --license "Apache-2.0"
    --origin "MinaProtocol"
    --label "MinaProtocol"
    --vendor "O(1)Labs"
    --maintainer "O(1)Labs <build@o1labs.org>"
    --section "base"
    --priority "optional"
    --homepage "https://minaprotocol.com/"
    --description "${3}"
    --githash "${GITHASH}"
    --buildurl "${BUILD_URL}"
  )
  if [ -n "${2:-}" ]; then
    DEB_CONTROL_ARGS+=(--depends "${2}")
  fi
  if [ -n "${4:-}" ]; then
    DEB_CONTROL_ARGS+=(--suggested-depends "${4}")
  fi
  if [ -n "${5:-}" ]; then
    DEB_CONTROL_ARGS+=(--replaces "${5}" --breaks "${5}")
  fi
  if [ -n "${6:-}" ]; then
    DEB_CONTROL_ARGS+=(--provides "${6}")
  fi
  if [ -n "${7:-}" ]; then
    DEB_CONTROL_ARGS+=(--conflicts "${7}")
  fi
}

# Stops the package build with an error.
#
# It uses "exit", not "return". If a caller runs a build function in a
# list ("build_x || ..."), or in an "if", bash ignores "set -e" in it. Some
# build functions also run more commands after build_deb (for example, they
# restore ARCHITECTURE), so a "return 1" from build_deb can be lost. "exit"
# stops build.sh (serial build) or the worker subshell (parallel build) in
# all cases.
#   $1 - error message
fail_build_deb() {
  echo "ERROR: $1" >&2
  rm -rf "${BUILDDIR}"
  DEB_CONTROL_ARGS=()
  exit 1
}

# Function to ease package build
build_deb() {
  local package_name="$1"
  local deb_file="${package_name}_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb"

  # The .deb file must NOT already exist.  build.sh validates that every
  # requested token produces a unique output, so this should never trigger
  # in normal use.  If it does, it is a bug in the upstream duplicate-
  # detection logic or this invocation has stale output from a previous run.
  if [[ -z "${BUILD_DEB_CAPTURE_DIR:-}" ]] && [[ -f "$deb_file" ]]; then
    echo "build.sh validates that every requested token produces a unique" >&2
    echo ".deb output.  If you see the error below:" >&2
    echo " - two tokens mapped to the same .deb (duplicate-output bug), or" >&2
    echo " - stale .deb files from a previous run are present." >&2
    fail_build_deb "${deb_file} already exists. Clean _build/*.deb and retry."
  fi

  # create_control_file sets the control fields. Without them, the package
  # would get no fields, or the fields of the package built before it.
  if [[ ${#DEB_CONTROL_ARGS[@]} -eq 0 ]]; then
    fail_build_deb "build_deb ${package_name}: no control fields. Call create_control_file first."
  fi

  echo "Building ${deb_file}"
  echo "Package Name: ${package_name}"

  # echo contents of deb
  echo "Deb Contents:"
  find "${BUILDDIR}"

  # If BUILD_DEB_CAPTURE_DIR is set (used by tests), the package is built into
  # <BUILD_DEB_CAPTURE_DIR>/debs, and its name goes into
  # <BUILD_DEB_CAPTURE_DIR>/deb_name. The tests read the built package.
  local output_dir="."
  if [[ -n "${BUILD_DEB_CAPTURE_DIR:-}" ]]; then
    output_dir="${BUILD_DEB_CAPTURE_DIR}/debs"
    rm -rf "${output_dir}"
  fi

  # deb-toolkit runs `fakeroot dpkg-deb -Zgzip --build`. The packages are
  # gzip, not the zstd default of newer distributions (e.g. Noble), because
  # the Docker image builds examine them on buildkite agents where zstd might
  # not be available.
  if ! "${DEB_TOOLKIT}" build \
    --build-dir "${BUILDDIR}" \
    --output-dir "${output_dir}" \
    "${DEB_CONTROL_ARGS[@]}"; then
    fail_build_deb "'${DEB_TOOLKIT} build' failed for ${deb_file}. deb-toolkit comes from PATH (the toolchain image has it) or from \$DEB_TOOLKIT."
  fi
  DEB_CONTROL_ARGS=()

  # deb-toolkit names the file after the --package-name of create_control_file.
  # If that name is not the name given to build_deb, the file is not here.
  if [[ ! -f "${output_dir}/${deb_file}" ]]; then
    fail_build_deb "deb-toolkit did not write ${output_dir}/${deb_file}. The package name in create_control_file and build_deb must be the same."
  fi

  echo "Control File:"
  cat "${BUILDDIR}/DEBIAN/control"

  if [[ -n "${BUILD_DEB_CAPTURE_DIR:-}" ]]; then
    echo "${package_name}" > "${BUILD_DEB_CAPTURE_DIR}/deb_name"
    rm -rf "${BUILDDIR}"
    echo "Captured ${deb_file} in ${output_dir}"
    return 0
  fi

  echo "build_deb outputs:"
  ls -lh "${deb_file}"
  echo "deleting BUILDDIR ${BUILDDIR}"
  rm -rf "${BUILDDIR}"
}

copy_hf_related_scripts() {

  cp ../scripts/hardfork/create_runtime_config.sh \
    "${BUILDDIR}/usr/local/bin/mina-hf-create-runtime-config"
  cp ../scripts/hardfork/mina-verify-packaged-fork-config \
    "${BUILDDIR}/usr/local/bin/mina-verify-packaged-fork-config"

}

# Installs the mina.service systemd unit with the network-specific seed peer URL.
install_mina_service() {
  local network="$1"

  case "${network}" in
    mainnet)
      local seed_list_url='mina-seed-lists/mainnet_seeds.txt'
      ;;
    devnet)
      local seed_list_url='seed-lists/devnet_seeds.txt'
      ;;
    *)
      echo "Unknown network name provided: ${network}"; exit 1
      ;;
  esac

  mkdir -p "${BUILDDIR}/usr/lib/systemd/user/"
  sed "s%PEERS_LIST_URL_PLACEHOLDER%https://storage.googleapis.com/${seed_list_url}%" \
    ../scripts/mina.service > "${BUILDDIR}/usr/lib/systemd/user/mina.service"
}

# Copies common daemon binaries only to debian package
copy_common_daemon_apps() {

  echo "copy_common_daemon_apps inputs:"

  local TARGET_ROOT_DIR="${1:-${BUILDDIR}/usr/local/bin}"

  echo "Target Root Dir: ${TARGET_ROOT_DIR}"

  mkdir -p "${TARGET_ROOT_DIR}"

  cp ../src/app/libp2p_helper/result/bin/libp2p_helper \
    "${TARGET_ROOT_DIR}/coda-libp2p_helper"
  cp ./default/src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe \
    "${TARGET_ROOT_DIR}/mina-create-genesis"
  cp ./default/src/app/generate_keypair/generate_keypair.exe \
    "${TARGET_ROOT_DIR}/mina-generate-keypair"
  cp ./default/src/app/validate_keypair/validate_keypair.exe \
    "${TARGET_ROOT_DIR}/mina-validate-keypair"
  cp ./default/src/lib/snark_worker/standalone/run_snark_worker.exe \
    "${TARGET_ROOT_DIR}/mina-standalone-snark-worker"
  cp ./default/src/app/rocksdb-scanner/rocksdb_scanner.exe \
    "${TARGET_ROOT_DIR}/mina-rocksdb-scanner"
  cp ./default/src/app/mina_healthcheck/mina_healthcheck.exe \
    "${TARGET_ROOT_DIR}/mina-healthcheck"

  cp ./default/src/app/cli/src/mina.exe \
    "${TARGET_ROOT_DIR}/mina"

  # GraphQL client utility (used by CI scripts; replaces ad-hoc curl invocations)
  cp ./default/src/app/mina_graphql_client/mina_graphql_client_app.exe \
    "${TARGET_ROOT_DIR}/mina-graphql-client"

}

# Function to DRY copying config files into daemon packages
copy_common_daemon_configs() {

  echo "copy_common_daemon_configs inputs:"
  echo "Network Name: ${1} (like mainnet, devnet)"

  local NETWORK_NAME="${1}"

  mkdir -p "${BUILDDIR}/var/lib/coda"

  # Include genesis ledgers for the network.
  # We want to copy the genesis ledger for the network ($1) and in case of
  # devnet/mainnet also copy the magic config (config_$GITHASH_CONFIG.json).
  # This config is automatically picked up by the daemon on startup.
  local LEDGER_SOURCE="${NETWORK_NAME}"

  case "${NETWORK_NAME}" in
    devnet|mainnet)
      cp ../genesis_ledgers/"${LEDGER_SOURCE}".json \
        "${BUILDDIR}/var/lib/coda/config_${GITHASH_CONFIG}.json"
      cp ../genesis_ledgers/"${LEDGER_SOURCE}".json "${BUILDDIR}/var/lib/coda/${NETWORK_NAME}.json"
      ;;
    *)
      echo "Unknown network name provided: ${NETWORK_NAME}"; exit 1
      ;;
  esac
}

## LOGPROC PACKAGE ##

#
# Builds mina-logproc package for log processing utility
#
# Output: mina-logproc_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS} (basic system libraries)
#
# Simple utility package containing only the logproc binary.
#
build_logproc_deb() {
  create_control_file mina-logproc "${SHARED_DEPS}" \
    'Utility for processing mina-daemon log output'

  mkdir -p "${BUILDDIR}/usr/local/bin"

  # Binaries
  cp ./default/src/app/logproc/logproc.exe \
    "${BUILDDIR}/usr/local/bin/mina-logproc"

  build_deb mina-logproc
}
## END LOGPROC PACKAGE ##

## GENERATE TEST_EXECUTIVE PACKAGE ##

#
# Builds mina-test-executive package for automated testing
#
# Output: mina-test-executive_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}${TEST_EXECUTIVE_DEPS} (includes docker, python3)
#
# Package for running automated tests against full mina testnets.
#
build_test_executive_deb () {
  create_control_file mina-test-executive \
    "${SHARED_DEPS}${TEST_EXECUTIVE_DEPS}" \
    'Tool to run automated tests against a full mina testnet with multiple \
    nodes.'

  mkdir -p "${BUILDDIR}/usr/local/bin"

  # Binaries
  cp ./default/src/app/test_executive/test_executive.exe \
    "${BUILDDIR}/usr/local/bin/mina-test-executive"

  build_deb mina-test-executive
}
## END TEST_EXECUTIVE PACKAGE ##

## GENERATE TX TOOLS PACKAGE ##

#
# Builds mina-tx-tools package containing both transaction-testing binaries
#
# Output: mina-tx-tools_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}${DAEMON_DEPS} (zkapp tool needs daemon deps)
#
# Ships both binaries that previously lived in the standalone mina-batch-txn
# and mina-zkapp-test-transaction packages, which no longer exist.
#
build_tx_tools_deb() {
  echo "--- Building mina-tx-tools (batch-txn + zkapp-test-transaction):"

  # Replaces/Breaks lets apt cleanly take over /usr/local/bin/mina-batch-txn
  # and /usr/local/bin/mina-zkapp-test-transaction from the older standalone
  # packages of those names (removed in favour of this consolidated package).
  create_control_file mina-tx-tools "${SHARED_DEPS}${DAEMON_DEPS}" \
    'Mina transaction testing tools: load-test (batch-txn) and zkApp transaction generator.' \
    "" \
    "mina-batch-txn (<< ${MINA_DEB_VERSION}), mina-zkapp-test-transaction (<< ${MINA_DEB_VERSION})"

  mkdir -p "${BUILDDIR}/usr/local/bin"

  # Binaries
  cp ./default/src/app/batch_txn_tool/batch_txn_tool.exe \
    "${BUILDDIR}/usr/local/bin/mina-batch-txn"
  cp ./default/src/app/zkapp_test_transaction/zkapp_test_transaction.exe \
    "${BUILDDIR}/usr/local/bin/mina-zkapp-test-transaction"

  build_deb mina-tx-tools
}
## END TX TOOLS PACKAGE ##

## GENERATE TEST SUITE PACKAGE ##

#
# Builds mina-test-suite package containing various testing utilities
#
# Output: mina-test-suite_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}
#
# Comprehensive package with command line tests, benchmarks, archive tests,
# and performance analysis tools. Includes sample database for archive testing.
#
build_functional_test_suite_deb() {
  create_control_file mina-test-suite "${SHARED_DEPS}" \
    'Test suite apps for mina.'

  mkdir -p "${BUILDDIR}/etc/mina/test/archive"

  mkdir -p "${BUILDDIR}/usr/local/bin"

  cp -r ../src/test/archive/* "${BUILDDIR}"/etc/mina/test/archive/

  # Binaries
  cp ./default/src/test/command_line_tests/command_line_tests.exe \
    "${BUILDDIR}/usr/local/bin/mina-command-line-tests"
  cp ./default/src/app/benchmarks/benchmarks.exe \
    "${BUILDDIR}/usr/local/bin/mina-benchmarks"
  cp ./default/src/app/ledger_export_bench/ledger_export_benchmark.exe \
    "${BUILDDIR}/usr/local/bin/mina-ledger-export-benchmark"
  cp ./default/src/app/disk_caching_stats/disk_caching_stats.exe \
    "${BUILDDIR}/usr/local/bin/mina-disk-caching-stats"
  cp ./default/src/app/heap_usage/heap_usage.exe \
    "${BUILDDIR}/usr/local/bin/mina-heap-usage"
  cp ./default/src/app/zkapp_limits/zkapp_limits.exe \
    "${BUILDDIR}/usr/local/bin/mina-zkapp-limits"
  cp ./default/src/test/archive/patch_archive_test/patch_archive_test.exe \
    "${BUILDDIR}/usr/local/bin/mina-patch-archive-test"
  cp ./default/src/test/archive/archive_node_tests/archive_node_tests.exe \
    "${BUILDDIR}/usr/local/bin/mina-archive-node-test"
  cp ./default/src/test/node_status_mock_server/node_status_mock_server.exe \
    "${BUILDDIR}/usr/local/bin/mina-node-status-mock-server"

  mkdir -p ${BUILDDIR}/etc/mina/test/archive/sample_db
  rsync -Huav ../src/test/archive/sample_db* "${BUILDDIR}/etc/mina/test/archive"

  build_deb mina-test-suite

}
## END TEST SUITE PACKAGE ##

## ROSETTA GENERIC PACKAGE ##

#
# Builds mina-rosetta-generic package for Rosetta API without network awareness
#
# Output: mina-rosetta-generic_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}
#
# Rosetta API implementation
#
build_rosetta_generic_deb() {

  echo "--- Building rosetta generic deb"

  local package_name="mina-rosetta-generic${DEB_SUFFIX}"

  create_control_file "${package_name}" "${SHARED_DEPS}" \
    'Mina Protocol Rosetta Generic' "${SUGGESTED_DEPS}"

  mkdir -p "${BUILDDIR}/usr/local/bin"


  # Copy rosetta-based Binaries
  cp "./default/src/app/rosetta/rosetta.exe" \
    "${BUILDDIR}/usr/local/bin/mina-rosetta"
  cp "./default/src/app/rosetta/ocaml-signer/signer.exe" \
    "${BUILDDIR}/usr/local/bin/mina-ocaml-signer"
  cp ./default/src/app/rosetta/healthcheck/rosetta_healthcheck.exe \
    "${BUILDDIR}/usr/local/bin/rosetta-healthcheck"
  cp ./default/src/app/rosetta/client/rosetta_client_cli.exe \
    "${BUILDDIR}/usr/local/bin/rosetta-client"

  mkdir -p "${BUILDDIR}/etc/mina/rosetta/"{rosetta-cli-config,scripts}

  # --- Copy artifacts
  cp ../src/app/rosetta/scripts/* "${BUILDDIR}/etc/mina/rosetta/scripts"
  cp ../src/app/rosetta/rosetta-cli-config/*.json \
    "${BUILDDIR}/etc/mina/rosetta/rosetta-cli-config"
  cp ../src/app/rosetta/rosetta-cli-config/*.ros \
    "${BUILDDIR}/etc/mina/rosetta/rosetta-cli-config"
  cp ./default/src/app/rosetta/indexer_test/indexer_test.exe \
    "${BUILDDIR}/usr/local/bin/mina-rosetta-indexer-test"
  cp ./default/src/app/rosetta/search_test/rosetta_search_test.exe \
    "${BUILDDIR}/usr/local/bin/mina-rosetta-search-test"

  build_deb "${package_name}"
}
## END ROSETTA GENERIC PACKAGE ##

## ROSETTA PACKAGE ##

#
# Builds mina-rosetta-NETWORK package for Rosetta API on specified network
#
# Output: mina-rosetta-${NETWORK}_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}
#
# Rosetta API implementation for specified network
#
build_rosetta_deb() {

  local network="$1"

  local profile
  case "${network}" in
    mainnet) profile="mainnet" ;;
    devnet) profile="devnet" ;;
    *) echo "Unknown network: ${network}" >&2; exit 1 ;;
  esac

  echo "--- Building ${network} rosetta tent metapackage"

  local package_name="mina-rosetta-${network}${DEB_SUFFIX}"

  local depends="mina-rosetta-generic${DEB_SUFFIX} (=${MINA_DEB_VERSION}), mina-${profile}-profile (=${MINA_DEB_VERSION})"

  create_control_file "${package_name}" "${depends}" \
    "Mina Protocol Rosetta Client for ${network}"

  build_deb "${package_name}"
}
## END ROSETTA PACKAGE ##

## PROFILE PACKAGE ##
build_profile_deb() {

  local profile="${1}"

  # The per-profile daemon layer that sits between the network-free
  # mina-generic package and the per-network mina-${network} config package:
  #   mina-generic  ->  mina-${profile}-profile  ->  mina-${network}
  # Devnet/Mainnet carry the "-profile" suffix; Lightnet and Dev do not
  # (mina-lightnet, mina-dev). breaks_pkgs supersedes the legacy monolithic
  # mina-${profile} package, but only where that name differs from the package
  # we are building (avoids a self-conflict for the lightnet/dev names).
  local package_name
  local breaks_pkgs
  case "${profile}" in
    devnet|mainnet)
      package_name="mina-${profile}-profile"
      breaks_pkgs="mina-${profile} (<< ${MINA_DEB_VERSION})"
      ;;
    lightnet|dev)
      package_name="mina-${profile}"
      breaks_pkgs=""
      ;;
    *)
      printf "Unknown profile %s provided for profile deb\n" "${profile}" >&2
      exit 1
      ;;
  esac

  echo "--- Building package ${package_name}"
  echo "build_profile_deb inputs:"
  echo "Profile Name: ${1} (like mainnet, devnet, lightnet, dev)"

  # The profile package ships only the PROFILE hint file; the actual daemon
  # binaries live in the network-free mina-generic package. The profile
  # package has no apt dependency on generic — the tent metapackage
  # (mina-${network}) is responsible for pulling all three layers together.
  create_control_file "${package_name}" "" \
    "Mina profile for network ${profile}" "" "${breaks_pkgs}"

  # Store node config hint (based on DUNE_PROFILE)
  mkdir -p "${BUILDDIR}/etc/coda/build_config"
  printf '%s' "${profile}" > "${BUILDDIR}/etc/coda/build_config/PROFILE"

  build_deb "${package_name}"
}
## END PACKAGE ##

## PROFILE-GENERIC TENT PACKAGE ##

#
# Builds mina-${PROFILE}-generic convenience tent for Devnet/Mainnet profiles.
# Lightnet and Dev don't use this — they ship directly as mina-${profile}.
#
# This is an empty metapackage that depends on mina-generic (the daemon
# binaries) and mina-${PROFILE}-profile (the PROFILE hint file), so that
# `apt-get install mina-devnet-generic` pulls in a working daemon with the
# correct profile baked in. It Replaces the old mina-${PROFILE} monolithic
# package.
#
build_profile_generic_tent_deb() {

  local profile="$1"

  echo "--- Building ${profile}-generic tent metapackage:"

  local package_name="mina-${profile}-generic"

  local depends="mina-generic (=${MINA_DEB_VERSION}), mina-${profile}-profile (=${MINA_DEB_VERSION})"

  create_control_file "${package_name}" "${depends}" \
    "Mina Protocol metapackage for ${profile} (installs generic and profile packages)" \
    "" "mina-${profile} (<< ${MINA_DEB_VERSION})"

  build_deb "${package_name}"
}
## END PROFILE-GENERIC TENT PACKAGE ##

## CONFIG PACKAGE ##
# Puts the ledger tarballs of the network's genesis config into
# /var/lib/coda, where the daemon finds them before it downloads them from
# S3. Each one is copied from LEDGER_TARBALLS_DIR and checked against the
# config's s3_data_hash.
copy_ledger_tarballs() {
  local network="$1"
  local config="../genesis_ledgers/${network}.json"
  local hashes s3_data_hash files dest actual_hash

  hashes=$(jq -r '[.ledger, .epoch_data.staking, .epoch_data.next]
    | map(.s3_data_hash? // empty) | unique[]' "${config}")
  if [[ -z "${hashes}" ]]; then
    echo "No s3_data_hash in ${config}" >&2
    exit 1
  fi

  for s3_data_hash in ${hashes}; do
    files=("${LEDGER_TARBALLS_DIR}/${s3_data_hash}"/*.tar.gz)
    if [[ ${#files[@]} -ne 1 || ! -f "${files[0]}" ]]; then
      echo "Expected one ledger tarball in ${LEDGER_TARBALLS_DIR}/${s3_data_hash}" >&2
      exit 1
    fi

    dest="${BUILDDIR}/var/lib/coda/${files[0]##*/}"
    echo "Ledger tarball ${files[0]}"
    cp "${files[0]}" "${dest}"

    actual_hash=$(openssl dgst -sha3-256 -r "${dest}" | cut -d' ' -f1)
    if [[ "${actual_hash}" != "${s3_data_hash}" ]]; then
      echo "${files[0]}: SHA3-256 is ${actual_hash}, not ${s3_data_hash}" >&2
      exit 1
    fi
  done
}

build_daemon_config_deb() {

  local network="$1"

  echo "--- Building ${network} config deb without keys:"

  local package_name="mina-${network}-config"

  # Config package contains only architecture-independent configuration data
  # (no binaries), so we build it with Architecture: all to make it usable on
  # all supported architectures.

  # Save and override architecture to "all" for the config package; restore
  # the original architecture after building the package.
  local saved_arch="${ARCHITECTURE}"
  ARCHITECTURE=all

  create_control_file "${package_name}" "" \
     "Mina Protocol Config for daemons running under ${network}" "" "mina-${network} (<< ${MINA_DEB_VERSION})"

  copy_common_daemon_configs "${network}"
  copy_ledger_tarballs "${network}"

  # The config package owns mina.service so that exactly one co-installed
  # package ships it, with the correct per-network seed peer URL.
  install_mina_service "${network}"

  build_deb "${package_name}"
  ARCHITECTURE="${saved_arch}"
}
## END CONFIG PACKAGE ##

## PREFORK PACKAGE ##

# For automode purpose. We need to control location for both runtimes
CURRENT_CODENAME=berkeley
POSTFORK_CODENAME=mesa
# AUTOMODE_CURRENT_DIR and AUTOMODE_POSTFORK_DIR are no longer computed at source
# time.  They depend on BUILDDIR, which is overridden per worker in parallel
# builds.  Each function that needs these paths computes them locally so they
# always pick up the current BUILDDIR value.

#
# Builds mina-NETWORK-prefork-POSTFORK_CODENAME tailored package for automode package
#
# Output: mina-${NETWORK}-prefork-${POSTFORK_CODENAME}_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}${DAEMON_DEPS}
#
# Contains only the legacy binaries placed in the berkeley runtime directory without
# configuration files or genesis ledgers.
#

build_daemon_prefork_deb() {

  local network="$1"
  local automode_current_dir="${BUILDDIR}/usr/lib/mina/${CURRENT_CODENAME}"

  echo "--- Building mainnet berkeley deb for prefork automode :"

  local package_name="mina-${network}-prefork-${POSTFORK_CODENAME}"


  create_control_file "${package_name}" "${SHARED_DEPS}${DAEMON_DEPS}" \
    "Mina Protocol Client and Daemon for prefork under network ${network}" "${SUGGESTED_DEPS}"

  copy_common_daemon_apps "$automode_current_dir"

  build_deb "${package_name}"
}
## END PREFORK PACKAGE ##

# Deployment profile of an automode network (devnet/mainnet), not the build-time
# DUNE_PROFILE. The mesa hardfork deploys with the devnet signature/profile (see
# Profiles.fromNetwork in buildkite Dhall and dispatcher-tests.sh).
automode_profile() {
  case "${1}" in
    mainnet) echo "mainnet" ;;
    devnet) echo "devnet" ;;
    *)
      echo "Not supported network name provided for post fork deb: ${1}" >&2; exit 1
      ;;
  esac
}

# Function to DRY creating symlinks for shared apps in deb packages
# for automode runtimes that share the same dispatcher but different runtimes
create_symlinks_for_shared_apps() {
  local NETWORK_NAME=${1}
  local automode_current_dir="${BUILDDIR}/usr/lib/mina/${CURRENT_CODENAME}"
  local automode_postfork_dir="${BUILDDIR}/usr/lib/mina/${POSTFORK_CODENAME}"

  # The dispatcher resolves the hardfork activation marker from
  # auto-fork-${MINA_NETWORK}-${MINA_PROFILE}, so MINA_PROFILE must be the
  # deployment profile of this network (devnet/mainnet), NOT the build-time
  # DUNE_PROFILE (which is "dev" for the regular build and would never match the
  # devnet/mainnet activation markers).
  local dispatch_profile
  dispatch_profile="$(automode_profile "${NETWORK_NAME}")" || exit 1

  mkdir -p "${BUILDDIR}/usr/local/bin"

  cp ../scripts/hardfork/dispatcher.sh \
    "${BUILDDIR}/usr/local/bin/mina-dispatch"

  mkdir -p "${BUILDDIR}/etc/default"

  #Create env vars for the dispatcher
  # MINA_NETWORK is hardcoded as ocaml generation code in mina_run.ml
    cat << EOF > "${BUILDDIR}/etc/default/mina-dispatch"
MINA_NETWORK=mesa
MINA_PROFILE=${dispatch_profile}
RUNTIMES_BASE_PATH="/usr/lib/mina"
MINA_LIBP2P_ENVVAR_NAME="MINA_LIBP2P_HELPER_PATH"
EOF


  # Create actual symlinks in the package (not using DEBIAN/links which is not standard)
  ln -sf mina-dispatch "${BUILDDIR}/usr/local/bin/coda-libp2p_helper"
  ln -sf mina-dispatch "${BUILDDIR}/usr/local/bin/mina-create-genesis"
  ln -sf mina-dispatch "${BUILDDIR}/usr/local/bin/mina-generate-keypair"
  ln -sf mina-dispatch "${BUILDDIR}/usr/local/bin/mina-validate-keypair"
  ln -sf mina-dispatch "${BUILDDIR}/usr/local/bin/mina-standalone-snark-worker"
  ln -sf mina-dispatch "${BUILDDIR}/usr/local/bin/mina-rocksdb-scanner"
  ln -sf mina-dispatch "${BUILDDIR}/usr/local/bin/mina"

  ln -sf "${automode_current_dir}/mina" mina-berkeley
  ln -sf "${automode_postfork_dir}/mina" mina-mesa

  # Create directory for legacy binaries symlink if needed
  mkdir -p "${BUILDDIR}/usr/lib/mina/berkeley"
  ln -sf ../../lib/mina/berkeley/mina-create-genesis "${BUILDDIR}/usr/local/bin/mina-create-legacy-genesis"

  echo "Created symlinks in ${BUILDDIR}/usr/local/bin:"
  find "${BUILDDIR}/usr/local/bin/" -type l -exec ls -la {} \;

}

# Resolves the hash for the prefork daemon's auto-loaded config_<hash>.json.
#
# The prefork daemon auto-loads config_<GITHASH_CONFIG>.json where
# GITHASH_CONFIG is the full 8-char short hash of the prefork commit.  The hash
# embedded in PREFORK_LEGACY_VERSION is only the 7-char GITHASH (see
# scripts/export-git-env-vars.sh), so we must recover the missing 8th char.  We
# do that by resolving the short hash against this repo with
# `git rev-parse --short=8`.  When the prefork commit is NOT present in this
# checkout git cannot resolve it, so the pipeline can supply the full 8-char
# hash directly via the PREFORK_GITHASH_CONFIG override.
#
# PREFORK_GITHASH_CONFIG is injected into the build container from the Dhall
# pipeline (buildkite/src/Command/MinaArtifact.dhall and
# buildkite/src/Entrypoints/GenerateHardforkPackage.dhall, field
# deb_legacy_githash_config); leave it empty to fall back to git resolution.
#
# Echoes the 8-char config hash to ship on stdout, or nothing when no prefork
# config should be shipped (unresolvable hash, or identical to postfork).
# Diagnostics go to stderr so they never contaminate the returned value.
resolve_prefork_config_hash() {
  local prefork_short_hash="$1"
  local config_hash

  if [[ -n "${PREFORK_GITHASH_CONFIG:-}" ]]; then
    echo "Using PREFORK_GITHASH_CONFIG override (${PREFORK_GITHASH_CONFIG}) for prefork config filename." >&2
    config_hash="$PREFORK_GITHASH_CONFIG"
  else
    config_hash=$(git rev-parse --short=8 "$prefork_short_hash" 2>/dev/null || true)
  fi

  if [[ -z "$config_hash" ]]; then
    echo "WARNING: Could not resolve prefork commit hash from '${prefork_short_hash}' in mina repo, and PREFORK_GITHASH_CONFIG override is not set; prefork config not shipped." >&2
    return 0
  fi

  if [[ "$config_hash" == "$GITHASH_CONFIG" ]]; then
    echo "Prefork githash (${config_hash}) is the same as postfork; skipping config copy." >&2
    return 0
  fi

  echo "$config_hash"
}

# Writes the network config ($1) for the prefork daemon to $2, with the fork
# point under proof.fork.
#
# A prefork daemon that does not know the genesis.fork key drops it without an
# error, and then starts from a genesis block at height 1 and not from the fork
# block. proof.fork is the key that every prefork daemon reads, so the fork
# point of a config that carries genesis.fork is moved there.
write_prefork_config() {
  local network_config="$1"
  local prefork_config="$2"

  jq '(.genesis.fork? // null) as $fork
    | if $fork == null then . else .proof.fork = $fork | del(.genesis.fork) end' \
    "${network_config}" > "${prefork_config}"
}

# Copies common binaries and configuration for postfork automode packages
# Includes only binaries without configuration files or genesisledgers
# Places binaries in /usr/lib/mina/<network_name> directory
copy_common_daemon_post_automode_apps_and_configs() {

  local prefork_network="${1}"
  local automode_postfork_dir="${BUILDDIR}/usr/lib/mina/${POSTFORK_CODENAME}"

  echo "copy_common_daemon_post_automode_configs inputs:"
  echo "Network Name: ${prefork_network} (like mainnet, devnet, berkeley)"

  # Copy binaries to separate directory as we need both berkeley and mesa binaries for automode packages
  # and they share the same dispatcher and some common apps,
  mkdir -p "${automode_postfork_dir}"
  copy_common_daemon_apps "${automode_postfork_dir}"

  # Create symlinks for shared apps in the main bin directory that
  # dispatch to the correct runtime based on env var set in /etc/default/mina-dispatch
  create_symlinks_for_shared_apps "${prefork_network}"

  # Config files (config_<hash>.json, <network>.json) are provided by the
  # mina-<network>-config package, so we do NOT ship them here to avoid
  # dpkg file conflicts.  Only ship the prefork config when it differs from
  # the postfork hash, since the config package won't contain it.  See
  # resolve_prefork_config_hash for how the config hash is derived.
  if [[ -n "${PREFORK_LEGACY_VERSION:-}" ]]; then
    local prefork_short_hash="${PREFORK_LEGACY_VERSION##*-}"
    local config_hash
    config_hash=$(resolve_prefork_config_hash "$prefork_short_hash")

    if [[ -n "$config_hash" ]]; then
      echo "Copying config for prefork daemon as config_${config_hash}.json"
      mkdir -p "${BUILDDIR}/var/lib/coda"
      write_prefork_config "../genesis_ledgers/${prefork_network}.json" \
         "${BUILDDIR}/var/lib/coda/config_${config_hash}.json"
    fi
  fi

  # mina.service is shipped by the mina-<network>-config package, not here, to
  # avoid dpkg conflicts.
  copy_hf_related_scripts

}


## POSTFORK PACKAGE ##

build_daemon_postfork_deb() {
  local network="$1"
  local package_name="mina-${network}-postfork-${POSTFORK_CODENAME}"
  local profile
  profile="$(automode_profile "${network}")" || exit 1

  echo "--- Building ${network} postfork deb for hardfork automode:"

  # The postfork runtime shares the /usr/local/bin/mina dispatcher, which also
  # lives in the network-free mina-generic package. Declare Replaces/Breaks on
  # mina-generic so the two are mutually exclusive and the automode<->generic
  # transition resolves cleanly instead of failing with a dpkg "trying to
  # overwrite" file conflict.
  #
  # The node has no default profile, and mina-dispatch does not pass the
  # MINA_PROFILE it reads from /etc/default/mina-dispatch to the runtime, so
  # the runtimes take it from the profile package's PROFILE file.
  create_control_file "$package_name" "${SHARED_DEPS}${DAEMON_DEPS}, mina-${profile}-profile (=${MINA_DEB_VERSION})" \
    'Mina Protocol Client and Daemon' "${SUGGESTED_DEPS}" "mina-generic"

  copy_common_daemon_post_automode_apps_and_configs "${network}"

  build_deb "$package_name"

}

## AUTOMODE METAPACKAGE ##

#
# Builds mina-NETWORK-automode transitional metapackage
#
# Output: mina-${NETWORK}-automode_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
#
# This is an empty metapackage that depends on both prefork and postfork
# automode packages. It Conflicts/Replaces mina-${NETWORK} (the legacy
# monolithic package) AND mina-generic (the daemon-binary package in
# the split layout, which owns /usr/local/bin/mina) so that running
# `apt-get install mina-${NETWORK}-automode` removes whichever normal daemon is
# present and pulls in both automode runtimes — and, symmetrically, so that
# reinstalling mina-generic later removes the automode metapackage.
# Provides mina-${NETWORK} for anything still depending on the legacy name.
#
# It also depends on mina-${NETWORK}-config: in the split layout that package
# owns mina.service (and the genesis config), which the prefork/postfork runtime
# packages no longer ship, so the dependency keeps a standalone
# `apt-get install mina-${NETWORK}-automode` self-sufficient — matching the old
# monolithic mina-${NETWORK}, which depended on the config package too.
#

build_daemon_automode_deb() {

  local network="$1"

  echo "--- Building ${network} automode transitional metapackage:"

  local package_name="mina-${network}-automode"

  local prefork_pkg="mina-${network}-prefork-${POSTFORK_CODENAME}"
  local postfork_pkg="mina-${network}-postfork-${POSTFORK_CODENAME}"
  local prefork_version="${PREFORK_LEGACY_VERSION:-${MINA_DEB_VERSION}}"
  local depends="${postfork_pkg} (=${MINA_DEB_VERSION}), ${prefork_pkg} (=${prefork_version}), mina-${network}-config (=${MINA_DEB_VERSION})"

  create_control_file "${package_name}" "${depends}" \
    "Transitional metapackage for Mina ${network} automode (installs both prefork and postfork runtimes)" \
    "" "mina-${network}, mina-generic" "mina-${network}" \
    "mina-${network}, mina-generic"

  build_deb "${package_name}"
}
## END AUTOMODE METAPACKAGE ##

## TENT METAPACKAGE ##

#
# Builds mina-NETWORK transitional metapackage (tent package)
#
# Output: mina-${NETWORK}_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
#
# The old monolithic mina-${NETWORK} is now split into three layers:
#   mina-generic (binaries) + mina-${NETWORK}-profile (profile) + mina-${NETWORK}-config
# This empty tent metapackage carries the legacy name and depends on all three,
# so `apt-get install mina-${NETWORK}` still pulls in a working daemon.
# It Conflicts with mina-${NETWORK}-automode (hardfork) since they are mutually
# exclusive, and Replaces mina-${NETWORK} (<< V) to cleanly take over from
# the old monolithic package.
#
build_daemon_tent_deb() {

  local network="$1"

  echo "--- Building ${network} tent metapackage:"

  local package_name="mina-${network}"

  # network-to-profile is 1:1 for the main networks (devnet, mainnet)
  local profile="${network}"

  local depends="mina-${profile}-generic (=${MINA_DEB_VERSION}), mina-${network}-config (=${MINA_DEB_VERSION})"

  create_control_file "${package_name}" "${depends}" \
    "Mina Protocol metapackage for ${network} (installs generic, profile and config packages)" \
    "" "" "" \
    "mina-${network}-automode"

  build_deb "${package_name}"
}
## END TENT METAPACKAGE ##

## GENERIC PACKAGE ##

#
# Builds Generic daemon package with no profile nor network awareness.
#
# Output: ${MINA_GENERIC_DEB_NAME}_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Where MINA_GENERIC_DEB_NAME can be:
#   - "mina-generic" (default)
#
# Dependencies: ${SHARED_DEPS}${DAEMON_DEPS}
#
# Generic daemon without specified signatures or configs (like ledgers etc.).
#
build_daemon_generic_deb() {

  echo "--- Building Mina Generic package"

  local _suffix="${DEB_SUFFIX#-}"
  MINA_GENERIC_DEB_NAME="mina-generic${_suffix:+-${_suffix}}"

  # A flavored generic (mina-generic-instrumented, mina-generic-lightnet) must
  # satisfy the flavor-neutral "mina-generic" dependency declared by the profile
  # packages, so it provides that virtual name at the same version. The plain
  # "mina-generic" build needs no Provides (it already carries that name).
  local provides=""
  if [ "${MINA_GENERIC_DEB_NAME}" != "mina-generic" ]; then
    provides="mina-generic (= ${MINA_DEB_VERSION})"
  fi

  create_control_file "${MINA_GENERIC_DEB_NAME}" "${SHARED_DEPS}${DAEMON_DEPS}" \
    "Mina Protocol Client and Daemon for the Generic usage" \
    "${SUGGESTED_DEPS}" "" "${provides}"

  copy_common_daemon_apps

  copy_hf_related_scripts

  build_deb "${MINA_GENERIC_DEB_NAME}"

}

## END MAINNET GENERIC PACKAGE ##

copy_common_daemon_hardfork_configs() {
  local NETWORK_NAME="${1}"

  # Copy build config and ledgers
  copy_common_daemon_configs "${NETWORK_NAME}"

  { [ -z ${RUNTIME_CONFIG_JSON+x} ] || [ -z ${LEDGER_TARBALLS+x} ]; }  \
    && echo "required env vars were not provided" && exit 1

  # Replace ledgers
  cp -r "${RUNTIME_CONFIG_JSON}" "${BUILDDIR}/var/lib/coda/config_${GITHASH_CONFIG}.json"
  for ledger_tarball in $LEDGER_TARBALLS; do
    cp "${ledger_tarball}" "${BUILDDIR}/var/lib/coda/"
  done

  # Copy older genesis ledger as .old.json for backwards compatibility
  cp "../genesis_ledgers/${NETWORK_NAME}.json" "${BUILDDIR}/var/lib/coda/${NETWORK_NAME}.old.json"

  cp "${RUNTIME_CONFIG_JSON}" "${BUILDDIR}/var/lib/coda/${NETWORK_NAME}.json"
}


## HARDFORK PACKAGE ##

#
# Builds mina-${NETWORK}-config package for specified network with hardfork configuration
#
# Output: mina-${NETWORK}-config_${MINA_DEB_VERSION}_all.deb
#
# Config only package with hardfork-specific runtime config and ledgers.
# Requires RUNTIME_CONFIG_JSON and LEDGER_TARBALLS environment variables.
#
build_daemon_hardfork_config_deb() {

  local network="$1"
  local package_name="mina-${network}-config"

  echo "--- Building hardfork config for ${network} network deb without keys:"

  # Config package contains only architecture-independent configuration data
  # (no binaries), so we build it with Architecture: all to make it usable on
  # all supported architectures.

  # Save and override architecture to "all" for the hardfork config package; restore
  # the original architecture after building the package.
  local saved_arch="${ARCHITECTURE}"
  ARCHITECTURE=all

  create_control_file "${package_name}" "" \
    "Mina Protocol hardfork config for the ${network} Network" "" "mina-${network} (<< ${MINA_DEB_VERSION})"

  copy_common_daemon_hardfork_configs "${network}"

  # The hardfork config package owns mina.service, consistent with the regular
  # config package, with the correct per-network seed peer URL.
  install_mina_service "${network}"

  build_deb "${package_name}"
  ARCHITECTURE="${saved_arch}"
}

## END HARDFORK PACKAGE ##

#
# Copies common binaries and configuration for archive packages
#
# Parameters:
#   $1 - Archive package name (used for build_deb call)
#
# Sets up archive daemon, archive blocks tool, extract blocks tool,
# missing blocks utilities, replayer, and SQL migration scripts.
#
copy_common_archive_configs() {
  local ARCHIVE_DEB="${1}"

  mkdir -p "${BUILDDIR}/usr/local/bin"

  cp ./default/src/app/archive/archive.exe \
    "${BUILDDIR}/usr/local/bin/mina-archive"
  cp ./default/src/app/archive_blocks/archive_blocks.exe \
    "${BUILDDIR}/usr/local/bin/mina-archive-blocks"
  cp ./default/src/app/extract_blocks/extract_blocks.exe \
    "${BUILDDIR}/usr/local/bin/mina-extract-blocks"
  cp ./default/src/app/archive_hardfork_toolbox/archive_hardfork_toolbox.exe \
    "${BUILDDIR}/usr/local/bin/mina-archive-hardfork-toolbox"

  mkdir -p "${BUILDDIR}/etc/mina/archive"
  cp ./default/src/app/missing_blocks_guardian/missing_blocks_guardian.exe \
    "${BUILDDIR}/usr/local/bin/mina-missing-blocks-guardian"

  cp ./default/src/app/missing_blocks_auditor/missing_blocks_auditor.exe \
    "${BUILDDIR}/usr/local/bin/mina-missing-blocks-auditor"
  cp ./default/src/app/replayer/replayer.exe \
    "${BUILDDIR}/usr/local/bin/mina-replayer"
  cp ./default/src/app/dump_slot_ledger/dump_slot_ledger.exe \
    "${BUILDDIR}/usr/local/bin/mina-dump-slot-ledger"
  cp ./default/src/app/mina_archive_healthcheck/mina_archive_healthcheck.exe \
    "${BUILDDIR}/usr/local/bin/mina-archive-healthcheck"

  rsync -Huav ../src/app/archive/*.sql "${BUILDDIR}/etc/mina/archive"

  build_deb "$ARCHIVE_DEB"
}

## ARCHIVE PACKAGE ##

#
# Builds mina-archive-devnet package for devnet archive node
#
# Output:
# - If network is one of mainnet: mina-archive-${NETWORK}_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# - O.w. if network is devnet: mina-archive-devnet-generic${DEB_SUFFIX}_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
#   Where DEB_SUFFIX can be:
#     - "" (empty, default)
#     - "-lightnet" (if DUNE_PROFILE=lightnet)
#     - "-instrumented" (if DUNE_INSTRUMENT_WITH is set)
#     - "-lightnet-instrumented" (both conditions)
# Dependencies: ${ARCHIVE_DEPS} (libssl, libgomp, libpq-dev, libjemalloc)
# Archive node package for devnet with all archive utilities and SQL scripts.
build_archive_deb () {

  local network="$1"

  local profile
  case "${network}" in
    mainnet) profile="mainnet" ;;
    devnet) profile="devnet" ;;
    *) echo "Unknown network: ${network}" >&2; exit 1 ;;
  esac

  local package_name
  case "${network}" in
    mainnet)
      package_name="mina-archive-mainnet${DEB_SUFFIX}"
      ;;
    devnet)
      package_name="$MINA_ARCHIVE_DEB_NAME"
      ;;
  esac

  echo "--- Building archive ${network} tent metapackage"

  local depends="mina-archive-generic${DEB_SUFFIX} (=${MINA_DEB_VERSION}), mina-${profile}-profile (=${MINA_DEB_VERSION})"

  create_control_file "${package_name}" "${depends}" "Mina Archive Node for network ${network}"

  build_deb "${package_name}"

}
## END ARCHIVE PACKAGE ##


#
# Builds mina-archive-generic package for archive node. No profile nor network awareness, relies on
# generic configuration from config package and profile package.
#
# Output:
# - mina-archive-generic${DEB_SUFFIX}_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
#   Where DEB_SUFFIX can be:
#     - "" (empty, default)
#     - "-instrumented" (if DUNE_INSTRUMENT_WITH is set)
# Dependencies: ${ARCHIVE_DEPS} (libssl, libgomp, libpq-dev, libjemalloc)
# Archive node package for devnet with all archive utilities and SQL scripts.
build_archive_generic_deb () {

  local package_name="mina-archive-generic${DEB_SUFFIX}"

  echo "--- Building archive generic deb"

  create_control_file "${package_name}" "${ARCHIVE_DEPS}" "Mina Archive Node for generic usage"

  copy_common_archive_configs "${package_name}"

}
## END ARCHIVE PACKAGE ##

#
# Builds mina-delegation-verify package for delegation verification
#
# Output: mina-delegation-verify_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}${DAEMON_DEPS}
#
# Utility for verifying delegation in Mina GraphQL format.
#
build_delegation_verify_deb () {
  echo "--- Building Mina Berkeley delegation verify tool:"

  create_control_file mina-delegation-verify \
    "${SHARED_DEPS}${DAEMON_DEPS}" \
    'Utility to verify delegation in Mina GraphQL format'

  mkdir -p "${BUILDDIR}/usr/local/bin"

  # Binaries
  cp ./default/src/app/delegation_verify/delegation_verify.exe \
    "${BUILDDIR}/usr/local/bin/mina-delegation-verify"

  mkdir -p "${BUILDDIR}/etc/mina/aws"

  cp ./../src/app/delegation_verify/scripts/authenticate.sh \
    "${BUILDDIR}/etc/mina/aws/authenticate.sh"

  build_deb mina-delegation-verify
}
## END DELEGATION VERIFY PACKAGE ##


## CREATE PREFORK GENESIS PACKAGE ##

#
# Builds mina-create-devnet-prefork-genesis package for prefork genesis creation
#
# Output: mina-create-devnet-prefork-genesis_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}${DAEMON_DEPS}
#
# Utility for creating prefork genesis ledgers for post-hardfork verification.
# Contains the runtime_genesis_ledger tool for Mina protocol.
#
build_prefork_devnet_genesis_ledger_deb() {
  echo "--- Building Mina Generic devnet create prefork genesis tool:"

  DEB_NAME="mina-create-devnet-prefork-genesis-ledger"

  create_control_file "$DEB_NAME" \
    "${SHARED_DEPS}${DAEMON_DEPS}" \
    'Utility to verify post hardfork ledger for Mina'

  mkdir -p "${BUILDDIR}/usr/local/bin"

  # Binaries
  cp ./default/src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe \
    "${BUILDDIR}/usr/local/bin/mina-create-prefork-genesis"

  build_deb "$DEB_NAME"
}

#
# Builds mina-create-mainnet-prefork-genesis package for prefork genesis creation
#
# Output: mina-create-mainnet-prefork-genesis_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}${DAEMON_DEPS}
#
# Output: mina-create-${NETWORK}-prefork-genesis_${MINA_DEB_VERSION}_${ARCHITECTURE}.deb
# Dependencies: ${SHARED_DEPS}${DAEMON_DEPS}
#
# Utility for creating prefork genesis ledgers for postfork verification.
# Contains the runtime_genesis_ledger tool for Mina protocol.
#

build_prefork_genesis_ledger_deb() {

  local network="$1"

  echo "--- Building Mina Generic ${network} create prefork genesis tool:"

  local package_name="mina-create-${network}-prefork-genesis-ledger"

  create_control_file "$package_name" \
    "${SHARED_DEPS}${DAEMON_DEPS}" \
    'Utility to verify post hardfork ledger for Mina'

  mkdir -p "${BUILDDIR}/usr/local/bin"

  # Binaries
  cp ./default/src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe \
    "${BUILDDIR}/usr/local/bin/mina-create-prefork-genesis"

  build_deb "$package_name"
}

## END CREATE PREFORK GENESIS PACKAGE ##


build_daemon_storage_toolbox_deb() {
  echo "--- Building Mina Berkeley daemon storage toolbox:"

  ROCKSDB_VERSION="10.5.2"
  MINA_VERSION="${GITTAG}"

  create_control_file mina-daemon-storage-toolbox \
    "${SHARED_DEPS}${DAEMON_DEPS}" \
    "Toolbox for Mina Daemon storage compatible with rocksdb in version $ROCKSDB_VERSION and mina in $MINA_VERSION"

  mkdir -p "${BUILDDIR}/usr/lib/mina/storage/$ROCKSDB_VERSION/$MINA_VERSION"
  mkdir -p "${BUILDDIR}/usr/local/bin"

  # Binaries
  cp ./default/src/app/rocksdb-scanner/rocksdb_scanner.exe \
    "${BUILDDIR}/usr/lib/mina/storage/$ROCKSDB_VERSION/$MINA_VERSION/mina-rocksdb-scanner"

  cp ../scripts/rocksdb/convert-to-legacy.sh \
    "${BUILDDIR}/usr/local/bin/mina-storage-converter"

  build_deb mina-daemon-storage-toolbox
}
