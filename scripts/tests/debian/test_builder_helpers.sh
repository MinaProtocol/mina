#!/bin/bash
set -euo pipefail

################################################################################
# Test suite for build_*_deb functions in builder-helpers.sh
#
# Usage:
#   bash scripts/tests/debian/test_builder_helpers.sh
#
# This test suite:
# - Creates a temporary directory with mock source files (executables, configs)
# - Mocks git
# - Builds the real packages with deb-toolkit (from PATH, or $DEB_TOOLKIT),
#   fakeroot and dpkg-deb, as in CI. Thus it runs in the toolchain image.
# - Reads the control fields and the files from each built .deb
# - Sources builder-helpers.sh in the mocked environment
# - Runs each test in a subshell (to survive exit 1 from build functions)
# - Verifies each build_*_deb function produces correct package layout
################################################################################

################################################################################
# Test Framework
################################################################################

TESTS_RUN=0
TESTS_PASSED=0
TESTS_FAILED=0

FAILURES=()
CURRENT_TEST=""

log_pass() {
    TESTS_PASSED=$((TESTS_PASSED + 1))
}

log_fail() {
    local msg="$1"
    TESTS_FAILED=$((TESTS_FAILED + 1))
    FAILURES+=("${CURRENT_TEST}: ${msg}")
    echo "  FAIL: ${msg}" >&2
}

assert_eq() {
    local label="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        log_pass
    else
        log_fail "${label}: expected '${expected}', got '${actual}'"
    fi
}

# The asserts give the text to grep as a here-string, not with
# 'echo "$text" | grep -q'. "grep -q" stops at the first match, then echo can
# get SIGPIPE, and with "set -o pipefail" the pipeline fails: a match is then
# reported as no match (and "! ..." as a pass).
assert_contains() {
    local label="$1" haystack="$2" needle="$3"
    if grep -qF "$needle" <<< "$haystack"; then
        log_pass
    else
        log_fail "${label}: expected to contain '${needle}'"
    fi
}

assert_not_contains() {
    local label="$1" haystack="$2" needle="$3"
    if ! grep -qF "$needle" <<< "$haystack"; then
        log_pass
    else
        log_fail "${label}: should NOT contain '${needle}'"
    fi
}

assert_file_captured() {
    local captured_files="$1" path="$2"
    if grep -qxF "./${path}" <<< "$captured_files"; then
        log_pass
    else
        log_fail "Expected file '${path}' in package"
    fi
}

assert_file_not_captured() {
    local captured_files="$1" path="$2"
    if ! grep -qxF "./${path}" <<< "$captured_files"; then
        log_pass
    else
        log_fail "Unexpected file '${path}' in package"
    fi
}

assert_control_field() {
    local captured_control="$1" field="$2" expected="$3"
    local actual
    actual=$(grep -m1 "^${field}:" <<< "$captured_control" | sed "s/^${field}: *//")
    if [[ "$actual" == "$expected" ]]; then
        log_pass
    else
        log_fail "Control '${field}': expected '${expected}', got '${actual}'"
    fi
}

assert_control_contains() {
    local captured_control="$1" field="$2" needle="$3"
    local line
    line=$(grep -m1 "^${field}:" <<< "$captured_control" || true)
    if grep -qF "$needle" <<< "$line"; then
        log_pass
    else
        log_fail "Control '${field}' should contain '${needle}', got '${line}'"
    fi
}

assert_control_has_field() {
    local captured_control="$1" field="$2"
    if grep -q "^${field}:" <<< "$captured_control"; then
        log_pass
    else
        log_fail "Control file missing field '${field}'"
    fi
}

assert_control_no_field() {
    local captured_control="$1" field="$2"
    if ! grep -q "^${field}:" <<< "$captured_control"; then
        log_pass
    else
        log_fail "Control file should NOT have field '${field}'"
    fi
}

assert_captured_file_contains() {
    local last_build_dir="$1" path="$2" pattern="$3"
    local file="${last_build_dir}/${path}"
    if [[ -f "$file" ]] && grep -qF "$pattern" "$file"; then
        log_pass
    else
        local file_content
        file_content=`cat ${file}`
        log_fail "File '${path}'(content: ${file_content}) does not contain '${pattern}'"
    fi
}

# Passes if the jq filter gives true for the captured JSON file.
assert_captured_json() {
    local last_build_dir="$1" path="$2" filter="$3"
    local file="${last_build_dir}/${path}"
    if [[ -f "$file" ]] && jq -e "$filter" "$file" > /dev/null; then
        log_pass
    else
        log_fail "File '${path}'(content: $(cat "${file}" 2>&1)) does not satisfy '${filter}'"
    fi
}

# Shared assertions for common file sets

assert_common_daemon_binaries() {
    local captured_files="$1" root="${2:-usr/local/bin}"
    assert_file_captured "$captured_files" "${root}/coda-libp2p_helper"
    assert_file_captured "$captured_files" "${root}/mina-create-genesis"
    assert_file_captured "$captured_files" "${root}/mina-generate-keypair"
    assert_file_captured "$captured_files" "${root}/mina-validate-keypair"
    assert_file_captured "$captured_files" "${root}/mina-standalone-snark-worker"
    assert_file_captured "$captured_files" "${root}/mina-rocksdb-scanner"
    assert_file_captured "$captured_files" "${root}/mina-healthcheck"
    assert_file_captured "$captured_files" "${root}/mina"
}

assert_daemon_utils() {
    local captured_files="$1"
    assert_file_captured "$captured_files" "usr/local/bin/mina-hf-create-runtime-config"
    assert_file_captured "$captured_files" "usr/local/bin/mina-verify-packaged-fork-config"
}

assert_archive_binaries() {
    local captured_files="$1"
    assert_file_captured "$captured_files" "usr/local/bin/mina-archive"
    assert_file_captured "$captured_files" "usr/local/bin/mina-archive-blocks"
    assert_file_captured "$captured_files" "usr/local/bin/mina-extract-blocks"
    assert_file_captured "$captured_files" "usr/local/bin/mina-archive-hardfork-toolbox"
    assert_file_captured "$captured_files" "usr/local/bin/mina-missing-blocks-guardian"
    assert_file_captured "$captured_files" "usr/local/bin/mina-missing-blocks-auditor"
    assert_file_captured "$captured_files" "usr/local/bin/mina-replayer"
}

assert_rosetta_binaries() {
    local captured_files="$1"
    assert_file_captured "$captured_files" "usr/local/bin/mina-rosetta"
    assert_file_captured "$captured_files" "usr/local/bin/rosetta-healthcheck"
    assert_file_captured "$captured_files" "usr/local/bin/rosetta-client"
    assert_file_captured "$captured_files" "usr/local/bin/mina-ocaml-signer"
    assert_file_captured "$captured_files" "usr/local/bin/mina-rosetta-indexer-test"
    assert_file_captured "$captured_files" "usr/local/bin/mina-rosetta-search-test"
}

assert_rosetta_configs() {
    local captured_files="$1"
    assert_file_captured "$captured_files" "etc/mina/rosetta/scripts/run.sh"
    assert_file_captured "$captured_files" "etc/mina/rosetta/rosetta-cli-config/config.json"
    assert_file_captured "$captured_files" "etc/mina/rosetta/rosetta-cli-config/check.ros"
}

# Load the state of the last build: the package name that build_deb wrote,
# and the control file and files of the .deb that deb-toolkit built (in
# BUILD_DEB_CAPTURE_DIR/debs). The .deb is extracted, with its DEBIAN
# directory, into CAPTURE_DIR/extracted.
load_captured_state() {
    CAPTURED_DEB_NAME=""
    CAPTURED_CONTROL=""
    CAPTURED_FILES=""
    CAPTURED_LAST_BUILD_DIR=""
    [[ -d "${CAPTURE_DIR}" ]] || return 0
    if [[ -f "${CAPTURE_DIR}/deb_name" ]]; then
        CAPTURED_DEB_NAME=$(cat "${CAPTURE_DIR}/deb_name")
    fi

    local debs=()
    if [[ -d "${CAPTURE_DIR}/debs" ]]; then
        debs=("${CAPTURE_DIR}"/debs/*.deb)
    fi
    if [[ ${#debs[@]} -ne 1 || ! -f "${debs[0]}" ]]; then
        log_fail "expected one .deb in ${CAPTURE_DIR}/debs, found: ${debs[*]:-none}"
        return 0
    fi

    local extracted="${CAPTURE_DIR}/extracted"
    rm -rf "$extracted"
    dpkg-deb -R "${debs[0]}" "$extracted"
    CAPTURED_CONTROL=$(cat "${extracted}/DEBIAN/control")
    # Files and symlinks: some binaries are symlinks (for example
    # usr/local/bin/mina -> mina-dispatch).
    CAPTURED_FILES=$(cd "$extracted" && find . \( -type f -o -type l \) | sort)
    CAPTURED_LAST_BUILD_DIR="$extracted"
}

# Run a build function in a subshell with "set -e", as build.sh does, so a
# failed command (for example a cp of a missing file) stops the build.
# Sets SAFE_BUILD_RC and returns the exit code of the build function.
#
# "set -e" works only if no caller runs the build in a list or an "if"
# ("safe_build ... || ...", "if test_x", "test_x || true"): there, bash ignores
# "set -e" in all of it, also in subshells. Thus:
#   - the test shell runs with "set +e" (setup_test_environment), so a
#     non-zero status does not stop the suite,
#   - run_test and run_test_expect_fail call the tests as plain commands,
#   - a test calls "safe_build ..." as a plain command, then
#     "build_succeeded || return".
SAFE_BUILD_RC=0
safe_build() {
    rm -rf "${CAPTURE_DIR}"/{deb_name,debs,extracted} "${BUILDDIR}"

    (
        set -e
        "$@"
    )
    SAFE_BUILD_RC=$?
    if [[ $SAFE_BUILD_RC -ne 0 ]]; then
        echo "  [safe_build] '$*' exited with code ${SAFE_BUILD_RC}" >&2
    fi
    return $SAFE_BUILD_RC
}

# Records a failure if the last safe_build failed.
build_succeeded() {
    if [[ $SAFE_BUILD_RC -ne 0 ]]; then
        log_fail "build exited non-zero (${SAFE_BUILD_RC})"
        return 1
    fi
}

# Run a test function directly (NOT in a subshell, and not in a list: see
# safe_build). Test functions use safe_build() for build calls, then run
# assertions.
run_test() {
    local test_name="$1"
    CURRENT_TEST="$test_name"
    TESTS_RUN=$((TESTS_RUN + 1))
    local failures_before=${TESTS_FAILED}

    echo -n "TEST: ${test_name} ... "

    "$test_name"

    if [[ ${TESTS_FAILED} -eq ${failures_before} ]]; then
        echo "OK"
    else
        echo "FAILED"
    fi
}

# Run a test that is expected to fail (exit non-zero from build).
# Only checks the exit code, does not check captured state.
run_test_expect_fail() {
    local test_name="$1"
    CURRENT_TEST="$test_name"
    TESTS_RUN=$((TESTS_RUN + 1))

    echo -n "TEST: ${test_name} (expect fail) ... "

    local build_rc
    "$test_name"
    build_rc=$?

    if [[ $build_rc -ne 0 ]]; then
        log_pass  # Expected failure
        echo "OK (expected failure)"
    else
        log_fail "Expected failure but test succeeded"
        echo "FAILED"
    fi
}

################################################################################
# Setup
################################################################################

# Puts a ledger tarball with content "tarball:<name>" into
# LEDGER_TARBALLS_DIR/<its SHA3-256>/<name> and prints the hash.
add_ledger_tarball() {
    local name="$1"
    local content="tarball:${name}"
    local hash
    hash=$(printf '%s' "$content" | openssl dgst -sha3-256 -r | cut -d' ' -f1)
    mkdir -p "${LEDGER_TARBALLS_DIR}/${hash}"
    printf '%s' "$content" > "${LEDGER_TARBALLS_DIR}/${hash}/${name}"
    echo "$hash"
}

# Writes genesis_ledgers/<network>.json with a genesis ledger and one epoch
# ledger (staking == next), both in LEDGER_TARBALLS_DIR.
write_genesis_config() {
    local network="$1"
    local genesis_hash epoch_hash
    genesis_hash=$(add_ledger_tarball "genesis_ledger_${network}.tar.gz")
    epoch_hash=$(add_ledger_tarball "epoch_ledger_${network}.tar.gz")
    jq -n --arg network "$network" --arg genesis "$genesis_hash" --arg epoch "$epoch_hash" '{
        genesis: $network,
        ledger: {s3_data_hash: $genesis},
        epoch_data: {staking: {s3_data_hash: $epoch}, next: {s3_data_hash: $epoch}}
    }' > "${PROJECT_ROOT}/genesis_ledgers/${network}.json"
}

setup_test_environment() {
    TEST_TMPDIR=$(mktemp -d)
    export PROJECT_ROOT="${TEST_TMPDIR}/project"

    # Determine real repo paths
    TEST_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    REAL_REPO_ROOT="$(git -C "${TEST_SCRIPT_DIR}" rev-parse --show-toplevel)"
    REAL_SCRIPTS_DIR="${REAL_REPO_ROOT}/scripts/debian"

    #---------------------------------------------------------------------------
    # Create mock git binary
    #---------------------------------------------------------------------------
    MOCK_BIN_DIR="${TEST_TMPDIR}/mock_bin"
    mkdir -p "$MOCK_BIN_DIR"

    cat > "${MOCK_BIN_DIR}/git" << 'MOCKGIT'
#!/bin/bash
case "$*" in
    "fetch --tags --force"|"fetch --tags --prune --prune-tags --force")
        exit 0 ;;
    describe\ --always\ --abbrev=0*)
        echo "1.0.0" ;;
    "rev-parse --short=8 --verify HEAD")
        echo "abcd1234" ;;
    "rev-parse --short=8 ef01abc")
        echo "ef01abcd" ;;
    rev-parse\ --short=8\ *)
        echo "fatal: ambiguous argument" >&2; exit 128 ;;
    name-rev\ --name-only*)
        echo "test-branch" ;;
    "tag --points-at HEAD")
        echo "" ;;
    "rev-parse --show-toplevel")
        echo "${PROJECT_ROOT}" ;;
    *)
        exit 0 ;;
esac
MOCKGIT
    chmod +x "${MOCK_BIN_DIR}/git"

    export PATH="${MOCK_BIN_DIR}:${PATH}"

    #---------------------------------------------------------------------------
    # Create project directory structure with mock source files
    #---------------------------------------------------------------------------
    export BUILD_DIR="${PROJECT_ROOT}/_build"
    mkdir -p "$BUILD_DIR"

    # Helper: create a mock executable.
    # Usage: create_mock_exe <relative-path> [base-dir]
    # base-dir defaults to BUILD_DIR.
    create_mock_exe() {
        local path="$1"
        local base="${2:-${BUILD_DIR}}"
        mkdir -p "$(dirname "${base}/${path}")"
        cat > "${base}/${path}" << 'MOCKEXE'
#!/bin/bash
echo "mock binary"
MOCKEXE
        chmod +x "${base}/${path}"
    }

    # All .exe files referenced by builder-helpers.sh (relative to BUILD_DIR)
    create_mock_exe "default/src/app/logproc/logproc.exe"
    create_mock_exe "default/src/app/test_executive/test_executive.exe"
    create_mock_exe "default/src/app/batch_txn_tool/batch_txn_tool.exe"
    create_mock_exe "default/src/test/command_line_tests/command_line_tests.exe"
    create_mock_exe "default/src/app/benchmarks/benchmarks.exe"
    create_mock_exe "default/src/app/ledger_export_bench/ledger_export_benchmark.exe"
    create_mock_exe "default/src/app/disk_caching_stats/disk_caching_stats.exe"
    create_mock_exe "default/src/app/heap_usage/heap_usage.exe"
    create_mock_exe "default/src/app/zkapp_limits/zkapp_limits.exe"
    create_mock_exe "default/src/test/archive/patch_archive_test/patch_archive_test.exe"
    create_mock_exe "default/src/test/archive/archive_node_tests/archive_node_tests.exe"
    create_mock_exe "default/src/app/rosetta/rosetta_mainnet_signatures.exe"
    create_mock_exe "default/src/app/rosetta/rosetta_testnet_signatures.exe"
    create_mock_exe "default/src/app/rosetta/ocaml-signer/signer_mainnet_signatures.exe"
    create_mock_exe "default/src/app/rosetta/ocaml-signer/signer_testnet_signatures.exe"
    # Unified (profile-dispatched-at-runtime) rosetta binaries used by the
    # build_rosetta_deb / build_rosetta_generic_deb functions.
    create_mock_exe "default/src/app/rosetta/rosetta.exe"
    create_mock_exe "default/src/app/rosetta/ocaml-signer/signer.exe"
    create_mock_exe "default/src/app/rosetta/indexer_test/indexer_test.exe"
    create_mock_exe "default/src/app/rosetta/search_test/rosetta_search_test.exe"
    create_mock_exe "default/src/app/rosetta/healthcheck/rosetta_healthcheck.exe"
    create_mock_exe "default/src/app/rosetta/client/rosetta_client_cli.exe"
    create_mock_exe "default/src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe"
    create_mock_exe "default/src/app/generate_keypair/generate_keypair.exe"
    create_mock_exe "default/src/app/validate_keypair/validate_keypair.exe"
    create_mock_exe "default/src/lib/snark_worker/standalone/run_snark_worker.exe"
    create_mock_exe "default/src/app/rocksdb-scanner/rocksdb_scanner.exe"
    create_mock_exe "default/src/app/mina_healthcheck/mina_healthcheck.exe"
    create_mock_exe "default/src/app/cli/src/mina_mainnet_signatures.exe"
    create_mock_exe "default/src/app/cli/src/mina_testnet_signatures.exe"
    # Unified (profile-dispatched-at-runtime) mina binary, used by
    # copy_common_daemon_apps.
    create_mock_exe "default/src/app/cli/src/mina.exe"
    create_mock_exe "default/src/test/node_status_mock_server/node_status_mock_server.exe"
    create_mock_exe "default/src/app/mina_archive_healthcheck/mina_archive_healthcheck.exe"
    create_mock_exe "default/src/app/archive/archive.exe"
    create_mock_exe "default/src/app/archive_blocks/archive_blocks.exe"
    create_mock_exe "default/src/app/extract_blocks/extract_blocks.exe"
    create_mock_exe "default/src/app/archive_hardfork_toolbox/archive_hardfork_toolbox.exe"
    create_mock_exe "default/src/app/missing_blocks_auditor/missing_blocks_auditor.exe"
    create_mock_exe "default/src/app/missing_blocks_guardian/missing_blocks_guardian.exe"
    create_mock_exe "default/src/app/replayer/replayer.exe"
    create_mock_exe "default/src/app/zkapp_test_transaction/zkapp_test_transaction.exe"
    create_mock_exe "default/src/app/delegation_verify/delegation_verify.exe"
    create_mock_exe "default/src/app/dump_slot_ledger/dump_slot_ledger.exe"
    create_mock_exe "default/src/app/mina_graphql_client/mina_graphql_client_app.exe"

    #---------------------------------------------------------------------------
    # Source files under PROJECT_ROOT (referenced via ../ from BUILD_DIR)
    #---------------------------------------------------------------------------

    # libp2p_helper
    create_mock_exe "src/app/libp2p_helper/result/bin/libp2p_helper" "$PROJECT_ROOT"

    # hardfork scripts
    create_mock_exe "scripts/hardfork/create_runtime_config.sh" "$PROJECT_ROOT"
    create_mock_exe "scripts/hardfork/mina-verify-packaged-fork-config" "$PROJECT_ROOT"
    create_mock_exe "scripts/hardfork/dispatcher.sh" "$PROJECT_ROOT"

    # rocksdb storage converter (packaged by the storage toolbox deb)
    create_mock_exe "scripts/rocksdb/convert-to-legacy.sh" "$PROJECT_ROOT"

    # systemd service template
    mkdir -p "${PROJECT_ROOT}/scripts"
    cat > "${PROJECT_ROOT}/scripts/mina.service" << 'SVCEOF'
[Unit]
Description=Mina Daemon Service
After=network.target

[Service]
Environment="PEERS_LIST_URL=PEERS_LIST_URL_PLACEHOLDER"
Environment="LOG_LEVEL=Info"
Type=simple
ExecStart=/usr/local/bin/mina daemon

[Install]
WantedBy=default.target
SVCEOF

    # genesis ledgers
    mkdir -p "${PROJECT_ROOT}/genesis_ledgers"
    export LEDGER_TARBALLS_DIR="${TEST_TMPDIR}/ledger-tarballs"
    write_genesis_config mainnet
    write_genesis_config devnet

    # rosetta scripts and configs
    create_mock_exe "src/app/rosetta/scripts/run.sh" "$PROJECT_ROOT"

    mkdir -p "${PROJECT_ROOT}/src/app/rosetta/rosetta-cli-config"
    echo '{}' > "${PROJECT_ROOT}/src/app/rosetta/rosetta-cli-config/config.json"
    echo 'ros-data' > "${PROJECT_ROOT}/src/app/rosetta/rosetta-cli-config/check.ros"

    # archive SQL files
    mkdir -p "${PROJECT_ROOT}/src/app/archive"
    echo "CREATE TABLE test;" > "${PROJECT_ROOT}/src/app/archive/create_schema.sql"
    echo "ALTER TABLE test;" > "${PROJECT_ROOT}/src/app/archive/migrations.sql"

    # test archive files
    mkdir -p "${PROJECT_ROOT}/src/test/archive/sample_db"
    echo "test-data" > "${PROJECT_ROOT}/src/test/archive/sample_db/data.txt"
    echo "archive-test-file" > "${PROJECT_ROOT}/src/test/archive/test_config.txt"

    # delegation verify scripts
    create_mock_exe "src/app/delegation_verify/scripts/authenticate.sh" "$PROJECT_ROOT"

    # hardfork runtime config and ledger tarballs (for hardfork tests)
    echo '{"fork": true}' > "${TEST_TMPDIR}/fork_config.json"
    echo "ledger-data-1" > "${TEST_TMPDIR}/ledger1.tar.gz"
    echo "ledger-data-2" > "${TEST_TMPDIR}/ledger2.tar.gz"

    #---------------------------------------------------------------------------
    # Create capture directory
    #---------------------------------------------------------------------------
    CAPTURE_DIR="${TEST_TMPDIR}/captures"
    mkdir -p "$CAPTURE_DIR"
    export CAPTURE_DIR
    export BUILD_DEB_CAPTURE_DIR="${CAPTURE_DIR}"

    #---------------------------------------------------------------------------
    # Set environment variables
    #---------------------------------------------------------------------------
    export MINA_DEB_CODENAME="bullseye"
    export MINA_DEB_RELEASE="unstable"
    export ARCHITECTURE="amd64"
    export DUNE_PROFILE="devnet"
    export KEEP_MY_TAGS_INTACT=1
    export BRANCH_NAME="test-branch"
    unset DUNE_INSTRUMENT_WITH 2>/dev/null || true

    #---------------------------------------------------------------------------
    # Source builder-helpers.sh (changes CWD to BUILD_DIR, sets up variables)
    # SCRIPTPATH is exported so builder-helpers.sh uses our real scripts dir.
    #---------------------------------------------------------------------------
    export SCRIPTPATH="${REAL_SCRIPTS_DIR}"
    source "${REAL_SCRIPTS_DIR}/builder-helpers.sh"

    # builder-helpers.sh sets "set -e". The test shell runs without it, so
    # that a failed build or test does not stop the suite (see safe_build).
    set +e

    # Store expected values set by export-git-env-vars.sh via our mock git
    export EXPECTED_VERSION="${MINA_DEB_VERSION}"       # 1.0.0-test-branch-abcd123
    export EXPECTED_GITHASH_CONFIG="${GITHASH_CONFIG}"   # abcd1234

    echo "Environment ready. MINA_DEB_VERSION=${MINA_DEB_VERSION}"
    echo ""
}

teardown_test_environment() {
    rm -rf "$TEST_TMPDIR"
}

################################################################################
# Tests: Simple single-binary packages
################################################################################

test_build_logproc_deb() {
    safe_build build_logproc_deb
    build_succeeded || return
    load_captured_state
    assert_eq "deb name" "mina-logproc" "$CAPTURED_DEB_NAME"

    # Control file
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-logproc"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libgmp10"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libgomp1"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "tzdata"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "liblmdb0"
    assert_control_no_field "$CAPTURED_CONTROL" "Suggests"
    assert_control_no_field "$CAPTURED_CONTROL" "Replaces"

    # Files
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-logproc"
    assert_file_captured "$CAPTURED_FILES" "DEBIAN/control"
}

test_build_daemon_storage_toolbox_deb() {
    safe_build build_daemon_storage_toolbox_deb
    build_succeeded || return
    load_captured_state
    assert_eq "deb name" "mina-daemon-storage-toolbox" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-daemon-storage-toolbox"

    # Downgrade-safety. The connect test downgrades to a stable release and back,
    # which requires the storage toolbox debs to be installable over/alongside a
    # different version. That works because:
    #   1. the scanner lives at a version-namespaced path
    #      (/usr/lib/mina/storage/<rocksdb>/<mina>/), so an older toolbox installs
    #      to a *different* path and never file-conflicts with a newer one; and
    #   2. there is no Breaks / Conflicts / Replaces constraint that dpkg would
    #      use to refuse installing an older storage toolbox.
    # (ROCKSDB_VERSION 10.5.2 is hardcoded in build_daemon_storage_toolbox_deb.)
    assert_file_captured "$CAPTURED_FILES" "usr/lib/mina/storage/10.5.2/${GITTAG}/mina-rocksdb-scanner"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-storage-converter"
    assert_control_no_field "$CAPTURED_CONTROL" "Breaks"
    assert_control_no_field "$CAPTURED_CONTROL" "Conflicts"
    assert_control_no_field "$CAPTURED_CONTROL" "Replaces"
}

test_build_test_executive_deb() {
    safe_build build_test_executive_deb
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-test-executive" "$CAPTURED_DEB_NAME"

    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-test-executive"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-logproc"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "python3"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "docker-ce"
    # test_executive reaches libpq through mina_graphql -> archive_lib ->
    # caqti-driver-postgresql, so it needs libpq5 at run time.
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libpq5"

    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-test-executive"
}

test_build_tx_tools_deb() {
    # Real package containing both tx-tooling binaries.
    safe_build build_tx_tools_deb
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-tx-tools" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-tx-tools"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"

    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-batch-txn"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-zkapp-test-transaction"

    # Must Replaces/Breaks the older standalone mina-batch-txn and
    # mina-zkapp-test-transaction so apt can take over their binaries on upgrade.
    assert_control_contains "$CAPTURED_CONTROL" "Replaces" "mina-batch-txn"
    assert_control_contains "$CAPTURED_CONTROL" "Replaces" "mina-zkapp-test-transaction"
    assert_control_contains "$CAPTURED_CONTROL" "Breaks" "mina-batch-txn"
    assert_control_contains "$CAPTURED_CONTROL" "Breaks" "mina-zkapp-test-transaction"
}

################################################################################
# Tests: Multi-binary packages
################################################################################

test_build_functional_test_suite_deb() {
    safe_build build_functional_test_suite_deb
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-test-suite" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-test-suite"

    # Test binaries
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-command-line-tests"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-benchmarks"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-ledger-export-benchmark"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-disk-caching-stats"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-heap-usage"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-zkapp-limits"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-patch-archive-test"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-archive-node-test"

    # Archive test data (copied via cp -r and rsync)
    assert_file_captured "$CAPTURED_FILES" "etc/mina/test/archive/test_config.txt"
    assert_file_captured "$CAPTURED_FILES" "etc/mina/test/archive/sample_db/data.txt"
}

################################################################################
# Tests: Rosetta packages
################################################################################

test_build_rosetta_mainnet_deb() {
    safe_build build_rosetta_deb mainnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-rosetta-mainnet" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-rosetta-mainnet"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-rosetta-generic"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-mainnet-profile"
}

test_build_rosetta_devnet_deb() {
    safe_build build_rosetta_deb devnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-rosetta-devnet" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-rosetta-devnet"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-rosetta-generic"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-devnet-profile"
}

################################################################################
# Tests: Daemon packages
################################################################################

test_build_daemon_mainnet_config_deb() {
    safe_build build_daemon_config_deb mainnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-mainnet-config" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-mainnet-config"
    assert_control_field "$CAPTURED_CONTROL" "Architecture" "all"

    # Config-only package: no Depends on libraries
    assert_control_no_field "$CAPTURED_CONTROL" "Depends"
    assert_control_field "$CAPTURED_CONTROL" "Suggests" ""
    assert_control_has_field "$CAPTURED_CONTROL" "Replaces"
    assert_control_has_field "$CAPTURED_CONTROL" "Breaks"

    # Genesis ledger files
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/mainnet.json"

    # Should NOT have binaries
    assert_file_not_captured "$CAPTURED_FILES" "usr/local/bin/mina"

    # Ledger tarballs of the genesis config, under their S3 names
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/genesis_ledger_mainnet.tar.gz"
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/epoch_ledger_mainnet.tar.gz"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "var/lib/coda/genesis_ledger_mainnet.tar.gz" "tarball:genesis_ledger_mainnet.tar.gz"

    # Verify genesis content
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" "var/lib/coda/mainnet.json" "mainnet"

    # Config package owns mina.service with the correct mainnet seed URL
    assert_file_captured "$CAPTURED_FILES" "usr/lib/systemd/user/mina.service"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "usr/lib/systemd/user/mina.service" \
        "https://storage.googleapis.com/mina-seed-lists/mainnet_seeds.txt"
}

test_build_daemon_devnet_config_deb() {
    safe_build build_daemon_config_deb devnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-devnet-config" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-devnet-config"
    assert_control_field "$CAPTURED_CONTROL" "Architecture" "all"
    assert_control_no_field "$CAPTURED_CONTROL" "Depends"

    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/devnet.json"
    assert_file_not_captured "$CAPTURED_FILES" "usr/local/bin/mina"

    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" "var/lib/coda/devnet.json" "devnet"

    # Config package owns mina.service with the correct devnet seed URL
    assert_file_captured "$CAPTURED_FILES" "usr/lib/systemd/user/mina.service"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "usr/lib/systemd/user/mina.service" \
        "https://storage.googleapis.com/seed-lists/devnet_seeds.txt"
}

################################################################################
# Tests: Prefork packages
################################################################################

# A tarball whose SHA3-256 is not the config's s3_data_hash fails the build.
test_config_deb_rejects_bad_ledger_tarball() {
    local dir="${TEST_TMPDIR}/bad-ledger-tarballs"
    rm -rf "$dir"
    cp -r "$LEDGER_TARBALLS_DIR" "$dir"
    local f
    for f in "$dir"/*/genesis_ledger_devnet.tar.gz; do printf 'corrupt' > "$f"; done
    LEDGER_TARBALLS_DIR="$dir" safe_build build_daemon_config_deb devnet
}

# A tarball missing from LEDGER_TARBALLS_DIR fails the build.
test_config_deb_rejects_missing_ledger_tarball() {
    local dir="${TEST_TMPDIR}/missing-ledger-tarballs"
    rm -rf "$dir"
    cp -r "$LEDGER_TARBALLS_DIR" "$dir"
    rm -f "$dir"/*/epoch_ledger_devnet.tar.gz
    LEDGER_TARBALLS_DIR="$dir" safe_build build_daemon_config_deb devnet
}

test_build_daemon_mainnet_prefork_deb() {
    safe_build build_daemon_prefork_deb mainnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-mainnet-prefork-mesa" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-mainnet-prefork-mesa"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"
    assert_control_contains "$CAPTURED_CONTROL" "Suggests" "jq"

    # Binaries in alternate directory (for automode)
    assert_common_daemon_binaries "$CAPTURED_FILES" "usr/lib/mina/berkeley"

    # Should NOT have binaries in default location
    assert_file_not_captured "$CAPTURED_FILES" "usr/local/bin/mina"
    # Should NOT have config files
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/mainnet.json"
    # Should NOT have service file
    assert_file_not_captured "$CAPTURED_FILES" "usr/lib/systemd/user/mina.service"
}

test_build_daemon_devnet_prefork_deb() {
    safe_build build_daemon_prefork_deb devnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-devnet-prefork-mesa" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-devnet-prefork-mesa"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"

    # Binaries in alternate directory
    assert_common_daemon_binaries "$CAPTURED_FILES" "usr/lib/mina/berkeley"
    assert_file_not_captured "$CAPTURED_FILES" "usr/local/bin/mina"
}

################################################################################
# Tests: Postfork packages
################################################################################

test_build_daemon_devnet_postfork_deb() {
    export PREFORK_LEGACY_VERSION="3.3.0-compatible-ef01abc"

    safe_build build_daemon_postfork_deb devnet

    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-devnet-postfork-mesa" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-devnet-postfork-mesa"
    # The node has no default profile, and the runtimes mina-dispatch execs read
    # none from /etc/default/mina-dispatch, so the profile package must come along.
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-devnet-profile (=${EXPECTED_VERSION})"
    assert_file_not_captured "$CAPTURED_FILES" "etc/coda/build_config/PROFILE"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"
    assert_control_contains "$CAPTURED_CONTROL" "Suggests" "jq"

    # Postfork binaries in mesa directory
    assert_common_daemon_binaries "$CAPTURED_FILES" "usr/lib/mina/mesa"

    # Dispatcher and symlinks in default location
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-dispatch"
    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina"

    # Config files (config_<hash>.json, <network>.json) are provided by
    # the mina-<network>-config package, not the postfork package
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/devnet.json"

    # Config for prefork daemon (resolved 8-char hash from legacy version)
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/config_ef01abcd.json"

    # Prefork config should have correct content
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "var/lib/coda/config_ef01abcd.json" "devnet"

    unset PREFORK_LEGACY_VERSION
}

test_build_daemon_mainnet_postfork_deb() {
    export PREFORK_LEGACY_VERSION="3.3.0-compatible-ef01abc"

    safe_build build_daemon_postfork_deb mainnet

    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-mainnet-postfork-mesa" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-mainnet-postfork-mesa"
    # The node has no default profile, and the runtimes mina-dispatch execs read
    # none from /etc/default/mina-dispatch, so the profile package must come along.
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-mainnet-profile (=${EXPECTED_VERSION})"
    assert_file_not_captured "$CAPTURED_FILES" "etc/coda/build_config/PROFILE"

    # Postfork config comes from the config package, not this one
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"

    # Prefork config shipped here (different hash)
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/config_ef01abcd.json"

    unset PREFORK_LEGACY_VERSION
}

# Writes genesis_ledgers/devnet.json with the fork point under the key $1
# ("genesis" or "proof"), as the shipped network configs carry it.
write_devnet_config_with_fork_under() {
    local section="$1"
    jq -n --arg section "$section" '{
        genesis: {genesis_state_timestamp: "2026-09-03T18:00:00Z"},
        ledger: {hash: "jwLedgerHash", add_genesis_winner: false}
      }
      | .[$section].fork = {
          state_hash: "3NKForkStateHash",
          blockchain_length: 548146,
          global_slot_since_genesis: 958440
        }' > "${PROJECT_ROOT}/genesis_ledgers/devnet.json"
}

# The fork point and the other fields that the prefork daemon must find in its
# config, for the configs of write_devnet_config_with_fork_under.
PREFORK_CONFIG_IS_COMPLETE='
    .proof.fork == {
        state_hash: "3NKForkStateHash",
        blockchain_length: 548146,
        global_slot_since_genesis: 958440
    }
    and .genesis == {genesis_state_timestamp: "2026-09-03T18:00:00Z"}
    and .ledger == {hash: "jwLedgerHash", add_genesis_winner: false}'

test_prefork_config_moves_genesis_fork_to_proof_fork() {
    # A prefork daemon that does not know genesis.fork drops it, so its config
    # must carry the fork point under proof.fork.
    export PREFORK_LEGACY_VERSION="3.3.0-compatible-ef01abc"
    write_devnet_config_with_fork_under genesis

    safe_build build_daemon_postfork_deb devnet
    write_genesis_config devnet

    build_succeeded || return

    load_captured_state
    assert_captured_json "$CAPTURED_LAST_BUILD_DIR" \
        "var/lib/coda/config_ef01abcd.json" "$PREFORK_CONFIG_IS_COMPLETE"

    unset PREFORK_LEGACY_VERSION
}

test_prefork_config_keeps_proof_fork() {
    export PREFORK_LEGACY_VERSION="3.3.0-compatible-ef01abc"
    write_devnet_config_with_fork_under proof

    safe_build build_daemon_postfork_deb devnet
    write_genesis_config devnet

    build_succeeded || return

    load_captured_state
    assert_captured_json "$CAPTURED_LAST_BUILD_DIR" \
        "var/lib/coda/config_ef01abcd.json" "$PREFORK_CONFIG_IS_COMPLETE"

    unset PREFORK_LEGACY_VERSION
}

test_build_daemon_postfork_deb_without_prefork_version() {
    # When PREFORK_LEGACY_VERSION is not set, no config files should be shipped
    # (config comes from the mina-<network>-config package)
    unset PREFORK_LEGACY_VERSION 2>/dev/null || true

    safe_build build_daemon_postfork_deb devnet

    build_succeeded || return

    load_captured_state

    # No config files at all — neither postfork nor prefork
    local config_count
    config_count=$(echo "$CAPTURED_FILES" | grep -c "config_" || true)
    if [[ "$config_count" -eq 0 ]]; then
        log_pass
    else
        log_fail "Expected 0 config_*.json files, got ${config_count}"
    fi
}

test_build_daemon_postfork_deb_unresolvable_prefork_hash() {
    # When the prefork commit does not exist in this repo, git cannot resolve
    # the 7-char version hash back to the 8-char config hash, and no
    # PREFORK_GITHASH_CONFIG override is set. We must warn but not fail, and
    # ship no config (we can't guess the missing 8th char of the hash).
    export PREFORK_LEGACY_VERSION="3.3.0-compatible-badhash"
    unset PREFORK_GITHASH_CONFIG 2>/dev/null || true

    safe_build build_daemon_postfork_deb devnet

    build_succeeded || return

    load_captured_state

    # No config files — postfork config comes from config package,
    # and prefork config can't be shipped because the hash is unresolvable
    local config_count
    config_count=$(echo "$CAPTURED_FILES" | grep -c "config_" || true)
    if [[ "$config_count" -eq 0 ]]; then
        log_pass
    else
        log_fail "Expected 0 config_*.json (unresolvable prefork hash, no override), got ${config_count}"
    fi

    unset PREFORK_LEGACY_VERSION
}

test_build_daemon_postfork_deb_prefork_githash_override() {
    # When the prefork commit is not in this repo (git can't resolve the short
    # hash), the pipeline supplies the full 8-char config hash directly via the
    # PREFORK_GITHASH_CONFIG override. The prefork config must then ship under
    # that exact filename, bypassing git resolution entirely.
    export PREFORK_LEGACY_VERSION="3.3.0-compatible-badhash"
    export PREFORK_GITHASH_CONFIG="abadcafe"

    safe_build build_daemon_postfork_deb devnet

    build_succeeded || return

    load_captured_state

    # Postfork config still comes from the config package, not here
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"

    # Prefork config shipped under the override hash (full 8-char), and no
    # attempt made to ship the unresolvable version hash
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/config_abadcafe.json"
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/config_badhash.json"

    # Exactly one config file (the prefork override), nothing else
    local config_count
    config_count=$(echo "$CAPTURED_FILES" | grep -c "config_" || true)
    if [[ "$config_count" -eq 1 ]]; then
        log_pass
    else
        log_fail "Expected 1 config_*.json (prefork githash override), got ${config_count}"
    fi

    # Prefork config should have the correct network content
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "var/lib/coda/config_abadcafe.json" "devnet"

    unset PREFORK_GITHASH_CONFIG
    unset PREFORK_LEGACY_VERSION
}

################################################################################
# Tests: Automode metapackages
################################################################################

test_build_daemon_devnet_automode_deb() {
    safe_build build_daemon_automode_deb devnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-devnet-automode" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-devnet-automode"
    assert_control_field "$CAPTURED_CONTROL" "Architecture" "amd64"
    # Prefork/postfork runtimes and config are pinned to the exact build version
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-devnet-postfork-mesa (=${EXPECTED_VERSION})"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-devnet-prefork-mesa (=${EXPECTED_VERSION})"
    # Pulls the config package so a standalone automode install gets mina.service
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-devnet-config (=${EXPECTED_VERSION})"
    assert_control_contains "$CAPTURED_CONTROL" "Replaces" "mina-devnet"
    assert_control_contains "$CAPTURED_CONTROL" "Breaks" "mina-devnet"
    assert_control_contains "$CAPTURED_CONTROL" "Provides" "mina-devnet"
    assert_control_contains "$CAPTURED_CONTROL" "Conflicts" "mina-devnet"

    # Metapackage should have NO binaries
    assert_file_not_captured "$CAPTURED_FILES" "usr/local/bin/mina"
}

test_build_daemon_mainnet_automode_deb() {
    safe_build build_daemon_automode_deb mainnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-mainnet-automode" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-mainnet-automode"
    assert_control_field "$CAPTURED_CONTROL" "Architecture" "amd64"
    # Prefork/postfork runtimes and config are pinned to the exact build version
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-mainnet-postfork-mesa (=${EXPECTED_VERSION})"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-mainnet-prefork-mesa (=${EXPECTED_VERSION})"
    # Pulls the config package so a standalone automode install gets mina.service
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-mainnet-config (=${EXPECTED_VERSION})"
    assert_control_contains "$CAPTURED_CONTROL" "Replaces" "mina-mainnet"
    assert_control_contains "$CAPTURED_CONTROL" "Breaks" "mina-mainnet"
    assert_control_contains "$CAPTURED_CONTROL" "Provides" "mina-mainnet"
    assert_control_contains "$CAPTURED_CONTROL" "Conflicts" "mina-mainnet"

    assert_file_not_captured "$CAPTURED_FILES" "usr/local/bin/mina"
}

################################################################################
# Tests: Generic packages
################################################################################

test_build_daemon_devnet_generic_deb() {
    safe_build build_daemon_generic_deb devnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-generic" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-generic"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-logproc"
    # The daemon downloads ledger tarballs with curl.
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "curl"
    assert_control_contains "$CAPTURED_CONTROL" "Suggests" "jq"
    # The plain generic already carries the mina-generic name, so it needs no
    # Provides (only the flavored variants provide the virtual name).
    assert_control_no_field "$CAPTURED_CONTROL" "Provides"
    # The generic package is network-agnostic: it carries no network-specific
    # Replaces/Breaks (it neither replaces nor conflicts with mina-<network> or
    # the per-network postfork packages).

    assert_common_daemon_binaries "$CAPTURED_FILES"
    assert_daemon_utils "$CAPTURED_FILES"

    # Generic packages have no config files
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/devnet.json"
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"

    # Generic package must NOT ship mina.service (config package owns it)
    assert_file_not_captured "$CAPTURED_FILES" "usr/lib/systemd/user/mina.service"
}

test_build_daemon_mainnet_generic_deb() {
    safe_build build_daemon_generic_deb mainnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-generic" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-generic"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-logproc"
    # The daemon downloads ledger tarballs with curl.
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "curl"
    assert_control_contains "$CAPTURED_CONTROL" "Suggests" "jq"
    # The generic package is network-agnostic: it carries no network-specific
    # Replaces/Breaks (it neither replaces nor conflicts with mina-<network> or
    # the per-network postfork packages).

    assert_common_daemon_binaries "$CAPTURED_FILES"
    assert_daemon_utils "$CAPTURED_FILES"

    # Generic packages have no config files
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/mainnet.json"
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"

    # Generic package must NOT ship mina.service (config package owns it)
    assert_file_not_captured "$CAPTURED_FILES" "usr/lib/systemd/user/mina.service"
}

################################################################################
# Tests: Profile packages
################################################################################

# The profile package ships only the PROFILE hint file and carries no binaries;
# it must depend on the network-free mina-generic package (which owns the
# daemon binaries that dispatch the profile at runtime).

test_build_profile_lightnet_deb() {
    safe_build build_profile_deb lightnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-lightnet" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-lightnet"

    # Profile packages carry only the PROFILE hint, no deps
    assert_file_captured "$CAPTURED_FILES" "etc/coda/build_config/PROFILE"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" "etc/coda/build_config/PROFILE" "lightnet"
    assert_file_not_captured "$CAPTURED_FILES" "usr/local/bin/mina"

    # mina-lightnet is the profile package's own name, so it carries no Breaks
    # against itself (devnet/mainnet carry the -profile suffix and Break the
    # legacy monolithic name instead).
    assert_control_no_field "$CAPTURED_CONTROL" "Breaks"
}

test_build_profile_devnet_deb() {
    safe_build build_profile_deb devnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-devnet-profile" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-devnet-profile"

    assert_file_captured "$CAPTURED_FILES" "etc/coda/build_config/PROFILE"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" "etc/coda/build_config/PROFILE" "devnet"
    assert_file_not_captured "$CAPTURED_FILES" "usr/local/bin/mina"

    # The -generic profile package supersedes the legacy monolithic mina-devnet
    assert_control_contains "$CAPTURED_CONTROL" "Breaks" "mina-devnet"
}

################################################################################
# Tests: Archive packages
################################################################################

test_build_archive_devnet_deb() {
    safe_build build_archive_deb devnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-archive-devnet" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-archive-devnet"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-archive-generic"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-devnet-profile"
}

test_build_archive_mainnet_deb() {
    safe_build build_archive_deb mainnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-archive-mainnet" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-archive-mainnet"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-archive-generic"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "mina-mainnet-profile"
}

################################################################################
# Tests: Hardfork config packages
################################################################################

test_build_daemon_devnet_hardfork_config_deb() {
    # Set required hardfork env vars
    export RUNTIME_CONFIG_JSON="${TEST_TMPDIR}/fork_config.json"
    export LEDGER_TARBALLS="${TEST_TMPDIR}/ledger1.tar.gz ${TEST_TMPDIR}/ledger2.tar.gz"

    safe_build build_daemon_hardfork_config_deb devnet

    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-devnet-config" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-devnet-config"
    assert_control_field "$CAPTURED_CONTROL" "Architecture" "all"
    assert_control_no_field "$CAPTURED_CONTROL" "Depends"

    # Hardfork runtime config replaces the standard one
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json" '{"fork": true}'

    # Ledger tarballs copied
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/ledger1.tar.gz"
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/ledger2.tar.gz"
    # ... and not the ones of the pre-fork config
    assert_file_not_captured "$CAPTURED_FILES" "var/lib/coda/genesis_ledger_devnet.tar.gz"

    # Old genesis ledger backup
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/devnet.old.json"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" "var/lib/coda/devnet.old.json" "devnet"

    # devnet.json replaced with fork config
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/devnet.json"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" "var/lib/coda/devnet.json" '{"fork": true}'

    # Hardfork config package owns mina.service with the correct devnet seed URL
    assert_file_captured "$CAPTURED_FILES" "usr/lib/systemd/user/mina.service"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "usr/lib/systemd/user/mina.service" \
        "https://storage.googleapis.com/seed-lists/devnet_seeds.txt"

    unset RUNTIME_CONFIG_JSON LEDGER_TARBALLS
}

test_build_daemon_mainnet_hardfork_config_deb() {
    export RUNTIME_CONFIG_JSON="${TEST_TMPDIR}/fork_config.json"
    export LEDGER_TARBALLS="${TEST_TMPDIR}/ledger1.tar.gz ${TEST_TMPDIR}/ledger2.tar.gz"

    safe_build build_daemon_hardfork_config_deb mainnet

    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-mainnet-config" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-mainnet-config"
    assert_control_field "$CAPTURED_CONTROL" "Architecture" "all"
    assert_control_no_field "$CAPTURED_CONTROL" "Depends"
    assert_control_contains "$CAPTURED_CONTROL" "Replaces" "mina-mainnet"

    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "var/lib/coda/config_${EXPECTED_GITHASH_CONFIG}.json" '{"fork": true}'

    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/ledger1.tar.gz"
    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/ledger2.tar.gz"

    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/mainnet.old.json"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" "var/lib/coda/mainnet.old.json" "mainnet"

    assert_file_captured "$CAPTURED_FILES" "var/lib/coda/mainnet.json"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" "var/lib/coda/mainnet.json" '{"fork": true}'

    # Hardfork config package owns mina.service with the correct mainnet seed URL
    assert_file_captured "$CAPTURED_FILES" "usr/lib/systemd/user/mina.service"
    assert_captured_file_contains "$CAPTURED_LAST_BUILD_DIR" \
        "usr/lib/systemd/user/mina.service" \
        "https://storage.googleapis.com/mina-seed-lists/mainnet_seeds.txt"

    unset RUNTIME_CONFIG_JSON LEDGER_TARBALLS
}

################################################################################
# Tests: Architecture restoration after config packages
################################################################################

# Verifies that building a config deb (Architecture: all) followed by a
# non-config deb preserves the original architecture for the second package.
test_config_deb_restores_architecture() {
    # Build config package (sets ARCHITECTURE=all internally)
    safe_build build_daemon_config_deb devnet
    build_succeeded || return

    # ARCHITECTURE should be restored to "amd64" after build_daemon_config_deb
    assert_eq "ARCHITECTURE restored after config deb" "amd64" "$ARCHITECTURE"

    # Build a non-config package and verify it uses the original architecture
    safe_build build_logproc_deb
    build_succeeded || return

    load_captured_state
    assert_control_field "$CAPTURED_CONTROL" "Architecture" "amd64"
}

test_hardfork_config_deb_restores_architecture() {
    export RUNTIME_CONFIG_JSON="${TEST_TMPDIR}/fork_config.json"
    export LEDGER_TARBALLS="${TEST_TMPDIR}/ledger1.tar.gz ${TEST_TMPDIR}/ledger2.tar.gz"

    # Build hardfork config package (sets ARCHITECTURE=all internally)
    safe_build build_daemon_hardfork_config_deb devnet
    build_succeeded || return

    # ARCHITECTURE should be restored to "amd64" after build_daemon_hardfork_config_deb
    assert_eq "ARCHITECTURE restored after hardfork config deb" "amd64" "$ARCHITECTURE"

    # Build a non-config package and verify it uses the original architecture
    safe_build build_logproc_deb
    build_succeeded || return

    load_captured_state
    assert_control_field "$CAPTURED_CONTROL" "Architecture" "amd64"

    unset RUNTIME_CONFIG_JSON LEDGER_TARBALLS
}

################################################################################
# Tests: Utility packages
################################################################################

test_build_delegation_verify_deb() {
    safe_build build_delegation_verify_deb
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-delegation-verify" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-delegation-verify"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"

    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-delegation-verify"
    assert_file_captured "$CAPTURED_FILES" "etc/mina/aws/authenticate.sh"
}

test_build_prefork_devnet_genesis_ledger_deb() {
    safe_build build_prefork_genesis_ledger_deb devnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-create-devnet-prefork-genesis-ledger" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-create-devnet-prefork-genesis-ledger"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"

    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-create-prefork-genesis"
}

test_build_prefork_mainnet_genesis_ledger_deb() {
    safe_build build_prefork_genesis_ledger_deb mainnet
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-create-mainnet-prefork-genesis-ledger" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-create-mainnet-prefork-genesis-ledger"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"

    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-create-prefork-genesis"
}

test_build_prefork_testnet_generic_genesis_ledger_deb() {
    safe_build build_prefork_testnet_generic_genesis_ledger_deb
    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-create-testnet-generic-prefork-genesis-ledger" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-create-testnet-generic-prefork-genesis-ledger"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl1.1"

    assert_file_captured "$CAPTURED_FILES" "usr/local/bin/mina-create-prefork-genesis"
}

################################################################################
# Tests: Naming variants (lightnet, instrumented)
################################################################################

test_build_daemon_devnet_generic_lightnet_naming() {
    local saved_suffix="${DEB_SUFFIX}"
    DEB_SUFFIX="lightnet"

    safe_build build_daemon_generic_deb devnet

    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-generic-lightnet" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-generic-lightnet"
    # A flavored generic must Provide the flavor-neutral mina-generic so it can
    # satisfy the profile packages' dependency.
    assert_control_contains "$CAPTURED_CONTROL" "Provides" "mina-generic"

    DEB_SUFFIX="${saved_suffix}"
}

test_build_archive_devnet_suffix_naming() {
    local saved_name="${MINA_ARCHIVE_DEB_NAME}"
    MINA_ARCHIVE_DEB_NAME="mina-archive-devnet-lightnet"

    safe_build build_archive_deb devnet

    build_succeeded || return

    load_captured_state
    assert_eq "deb name" "mina-archive-devnet-lightnet" "$CAPTURED_DEB_NAME"
    assert_control_field "$CAPTURED_CONTROL" "Package" "mina-archive-devnet-lightnet"

    MINA_ARCHIVE_DEB_NAME="${saved_name}"
}

################################################################################
# Tests: Codename-specific dependencies
################################################################################

# Noble codename dep strings (mirrors the 'noble' case in builder-helpers.sh)
NOBLE_SHARED_DEPS="libssl3t64, libgmp10, libgomp1, tzdata, liblmdb0"
NOBLE_DAEMON_DEPS=", libffi8, libjemalloc2, libpq-dev, libproc2-0, mina-logproc, curl"
NOBLE_ARCHIVE_DEPS="libssl3t64, libgomp1, libpq-dev, libjemalloc2, curl"

test_codename_noble_deps() {
    # Save current deps
    local saved_shared="${SHARED_DEPS}"
    local saved_daemon="${DAEMON_DEPS}"
    local saved_archive="${ARCHIVE_DEPS}"

    # Simulate noble codename deps
    SHARED_DEPS="${NOBLE_SHARED_DEPS}"
    DAEMON_DEPS="${NOBLE_DAEMON_DEPS}"
    ARCHIVE_DEPS="${NOBLE_ARCHIVE_DEPS}"

    safe_build build_logproc_deb

    build_succeeded || return

    load_captured_state
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl3t64"
    assert_not_contains "noble should not have libssl1.1" "$CAPTURED_CONTROL" "libssl1.1"

    # Restore
    SHARED_DEPS="${saved_shared}"
    DAEMON_DEPS="${saved_daemon}"
    ARCHIVE_DEPS="${saved_archive}"
}

test_codename_noble_archive_deps() {
    local saved_archive="${ARCHIVE_DEPS}"
    ARCHIVE_DEPS="${NOBLE_ARCHIVE_DEPS}"

    safe_build build_archive_generic_deb

    build_succeeded || return

    load_captured_state
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "libssl3t64"
    assert_control_contains "$CAPTURED_CONTROL" "Depends" "curl"

    ARCHIVE_DEPS="${saved_archive}"
}

################################################################################
# Tests: build_deb stops when the package build fails
################################################################################

# If a caller runs a build function in a list ("build_x || ..."), bash
# ignores "set -e" in it, so build_deb must stop by itself. The build runs
# here in such a list, without "set -e".
build_without_errexit() {
    local rc=0
    ( set +e; "$@"; echo "build continued after the failure" >&2; exit 0 ) || rc=$?
    return $rc
}

test_build_deb_fails_when_deb_toolkit_fails() {
    rm -rf "${BUILDDIR}"
    DEB_TOOLKIT=false build_without_errexit build_logproc_deb
}

test_build_deb_fails_when_deb_toolkit_is_missing() {
    rm -rf "${BUILDDIR}"
    DEB_TOOLKIT="${TEST_TMPDIR}/no-such-deb-toolkit" build_without_errexit build_logproc_deb
}

# A build function, like build_daemon_config_deb, that runs more commands after
# build_deb must also stop.
test_build_deb_failure_is_not_lost_by_caller() {
    rm -rf "${BUILDDIR}"
    DEB_TOOLKIT=false build_without_errexit build_daemon_config_deb devnet
}

test_build_deb_fails_without_control_fields() {
    rm -rf "${BUILDDIR}"
    mkdir -p "${BUILDDIR}"
    # shellcheck disable=SC2034 # build_deb (builder-helpers.sh) reads it
    DEB_CONTROL_ARGS=()
    build_without_errexit build_deb mina-logproc
}

# deb-toolkit names the file after the package name of create_control_file.
test_build_deb_fails_on_package_name_mismatch() {
    rm -rf "${BUILDDIR}"
    build_without_errexit eval \
        'create_control_file mina-logproc "" "test"; build_deb mina-other'
}

################################################################################
# Main
################################################################################

main() {
    echo "========================================"
    echo "builder-helpers.sh test suite"
    echo "========================================"
    echo ""

    setup_test_environment

    # Simple packages
    run_test test_build_logproc_deb
    run_test test_build_daemon_storage_toolbox_deb
    run_test test_build_test_executive_deb
    run_test test_build_tx_tools_deb

    # Multi-binary packages
    run_test test_build_functional_test_suite_deb

    # Rosetta packages
    run_test test_build_rosetta_mainnet_deb
    run_test test_build_rosetta_devnet_deb

    # Daemon packages
    run_test test_build_daemon_mainnet_config_deb
    run_test test_build_daemon_devnet_config_deb

    # Prefork packages
    run_test test_build_daemon_mainnet_prefork_deb
    run_test test_build_daemon_devnet_prefork_deb
    run_test test_build_prefork_devnet_genesis_ledger_deb
    run_test test_build_prefork_mainnet_genesis_ledger_deb

    # Postfork packages
    run_test test_build_daemon_devnet_postfork_deb
    run_test test_build_daemon_mainnet_postfork_deb
    run_test test_prefork_config_moves_genesis_fork_to_proof_fork
    run_test test_prefork_config_keeps_proof_fork
    run_test test_build_daemon_postfork_deb_without_prefork_version
    run_test test_build_daemon_postfork_deb_unresolvable_prefork_hash
    run_test test_build_daemon_postfork_deb_prefork_githash_override

    # Automode metapackages
    run_test test_build_daemon_devnet_automode_deb
    run_test test_build_daemon_mainnet_automode_deb

    # Generic packages
    run_test test_build_daemon_devnet_generic_deb
    run_test test_build_daemon_mainnet_generic_deb

    # Profile packages
    run_test test_build_profile_lightnet_deb
    run_test test_build_profile_devnet_deb

    # Archive packages
    run_test test_build_archive_devnet_deb
    run_test test_build_archive_mainnet_deb

    # Ledger tarballs in the config packages
    run_test_expect_fail test_config_deb_rejects_bad_ledger_tarball
    run_test_expect_fail test_config_deb_rejects_missing_ledger_tarball

    # Hardfork config packages
    run_test test_build_daemon_devnet_hardfork_config_deb
    run_test test_build_daemon_mainnet_hardfork_config_deb

    # Utility packages
    run_test test_build_delegation_verify_deb

    # Naming variants
    run_test test_build_daemon_devnet_generic_lightnet_naming
    run_test test_build_archive_devnet_suffix_naming

    # Codename dependency variants
    run_test test_codename_noble_deps
    run_test test_codename_noble_archive_deps

    # Architecture restoration after config packages
    run_test test_config_deb_restores_architecture
    run_test test_hardfork_config_deb_restores_architecture

    # Failures of the package build
    run_test_expect_fail test_build_deb_fails_when_deb_toolkit_fails
    run_test_expect_fail test_build_deb_fails_when_deb_toolkit_is_missing
    run_test_expect_fail test_build_deb_failure_is_not_lost_by_caller
    run_test_expect_fail test_build_deb_fails_without_control_fields
    run_test_expect_fail test_build_deb_fails_on_package_name_mismatch

    # Cleanup
    teardown_test_environment

    # Report
    echo ""
    echo "========================================"
    echo "Results: ${TESTS_RUN} tests, ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
    echo "========================================"

    if [[ ${#FAILURES[@]} -gt 0 ]]; then
        echo ""
        echo "Failures:"
        for f in "${FAILURES[@]}"; do
            echo "  - ${f}"
        done
    fi

    echo ""
    if [[ ${TESTS_FAILED} -gt 0 ]]; then
        exit 1
    else
        echo "All tests passed."
        exit 0
    fi
}

main "$@"
