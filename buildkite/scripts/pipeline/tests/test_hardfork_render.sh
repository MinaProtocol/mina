#!/bin/bash

# The hardfork package pipeline, rendered as the Buildkite pipeline renders it
# (run-hardfork-package-gen.sh), checked for the properties a fork-day run
# relies on:
#
#   - every depends_on names a step of the pipeline (build 1314 stalled on a
#     key no step had);
#   - every image step pushes to the internal euro registry, never to the
#     public one, and writes the image to this build's cache, where the
#     fork-day publish reads it;
#   - the verification steps load the daemon image from that cache;
#   - MINA_RELEASE_CHANNEL, the variable the release pipelines read, reaches
#     the package Suite, and MINA_RELEASE_DOCKER_REPO does not reach the tags;
#   - a run that takes the generic images from a version in the registry does
#     not look for their bases in the cache;
#   - the verification steps wait for the reference ledgers they read;
#   - each verification step runs the checks it has the inputs for, and the
#     corrupted config must fail on the hash mismatch alone;
#   - the state dump is checked at once, no build waits for that step, and every
#     amd64 codename has its image checked;
#   - with a ready config (HARDFORK_CONFIG_URL) nothing rebuilds the ledgers, and
#     the images still wait for the packages.
#
# Needs dhall-to-yaml, as the render does, and dhall.

set -euo pipefail

cd "$(dirname "$0")/../../../.."

FAILED=0
fail() { echo "  ❌ $1"; FAILED=1; }
ok() { echo "  ✅ $1"; }

# expect <label> <command...>: the command exits 0
expect() {
  local label="$1"
  shift
  if "$@"; then ok "$label"; else fail "$label"; fi
}

# expect_not <label> <command...>: the command exits non-zero
expect_not() {
  local label="$1"
  shift
  if "$@"; then fail "$label"; else ok "$label"; fi
}

CLEAN=(env -u MINA_RELEASE_CHANNEL -u MINA_RELEASE_DOCKER_REPO -u MINA_RELEASE_DOCKER_MIRROR
       -u MINA_RELEASE_DEBIAN_REPO -u MINA_RELEASE_DEBIAN_MIRROR
       -u USE_GENERIC_DOCKERS_FROM_VERSION -u USE_ARTIFACTS_FROM_BUILDKITE_BUILD
       -u HARDFORK_CONFIG_URL)

# render <VAR=value>...: the pipeline YAML for a mainnet noble run. dhall-to-yaml
# 1.6 quotes the keys and step names with ', 1.7 with ". The checks read ', so
# they pass with both.
render() {
  "${CLEAN[@]}" \
    CODENAMES_CONFIG=Noble_Amd64 NETWORK=Mainnet \
    GENESIS_TIMESTAMP=2026-10-29T18:00:00Z \
    CONFIG_JSON_GZ_URL=https://example.invalid/config.json.gz \
    PRECOMPUTED_FORK_BLOCK_PREFIX=gs://example/mainnet \
    "$@" \
    ./buildkite/scripts/entrypoints/run-hardfork-package-gen.sh 2>/dev/null \
    | sed -E "s/^( *(- )?'(key|step)': )\"([^\"]*)\"$/\1'\4'/"
}

keys() { grep -oE "'key': [\"'][^\"']*[\"']" | sed -E "s/'key': [\"']//; s/[\"']\$//" | sort -u; }

# deps_of <key>: the depends_on targets of the step with that key in $yaml,
# one per line. A step is one "  - " item of the quoted YAML; each of its
# depends_on entries is an item holding a "'step': '...'" line.
deps_of() {
  awk -v want="$1" <<< "$yaml" '
    /^  - / { if (key == want) printf "%s", deps; key = ""; deps = ""; indeps = 0 }
    /^    .depends_on.:/ { indeps = 1; next }
    /^    [^ ]/ { indeps = 0 }
    indeps && /^        .step.: / { sub(/^        .step.: \x27/, ""); sub(/\x27$/, ""); deps = deps $0 "\n" }
    /^    .key.: / { sub(/^    .key.: \x27/, ""); sub(/\x27$/, ""); key = $0 }
    END { if (key == want) printf "%s", deps }
  ' | grep . || true
}

# Each build.sh invocation is one line of the YAML. Every command is also
# echoed ("-- Running: ...") by the step; those lines are left out.
commands() { grep -v -- '-- Running:'; }
build_lines() { commands | grep -o "\./scripts/docker/build\.sh[^']*" || true; }

echo "TEST: every dependency names a step of the pipeline"
yaml="$(render)"
undefined="$(comm -23 \
  <(grep -oE "_GenerateHardforkPackage-[A-Za-z0-9_-]+" <<< "$yaml" | sort -u) \
  <(keys <<< "$yaml"))"
expect "no undefined depends_on target (got: ${undefined:-none})" test -z "$undefined"
expect "the profiled daemon step is there" grep -q "daemon_profile-mainnet-noble-docker-image" <<< "$yaml"

echo "TEST: every image is pushed to the euro registry and written to this build's cache"
builds="$(build_lines <<< "$yaml")"
n="$(grep -c . <<< "$builds")"
expect "image steps rendered (got $n)" test "$n" -ge 5
expect_not "no build is --load-only: every image is pushed" grep -q -- '--load-only' <<< "$builds"
expect "every build writes to the build cache" \
  test "$(grep -c -- '--build-cache-dir /var/storagebox/[^ ]*BUILDKITE_BUILD_ID[^ ]*/docker-images' <<< "$builds")" -eq "$n"
expect "layered bases come from the build cache" \
  test "$(grep -c -- '--base-cache-dir /var/storagebox/[^ ]*BUILDKITE_BUILD_ID[^ ]*/docker-images' <<< "$builds")" -eq "$n"

echo "TEST: the verification steps load the daemon image from the build cache"
loads="$(commands <<< "$yaml" | grep -c "CACHE_ROOT=/var/storagebox/[^ ]*BUILDKITE_BUILD_ID[^ ]*/docker-images ./buildkite/scripts/docker/load_from_cache.sh europe-west3-docker.pkg.dev/o1labs-192920/euro-docker-repo/mina-daemon:" || true)"
expect "four verification steps load the image (got $loads)" test "$loads" -eq 4

echo "TEST: the registry is the euro one; the default channel is unstable"
expect "images tagged for the euro registry" \
  test "$(grep -c -- '--docker-registry europe-west3-docker.pkg.dev/o1labs-192920/euro-docker-repo' <<< "$builds")" -eq "$n"
expect_not "internal registry keeps the hash tag" grep -q -- '--no-hash-tag' <<< "$builds"
expect "config packages built for unstable" grep -q "MINA_DEB_RELEASE=unstable" <<< "$yaml"
expect "images built from the unstable packages" test "$(grep -c -- '--deb-release unstable' <<< "$builds")" -eq "$n"

echo "TEST: MINA_RELEASE_CHANNEL reaches the render; MINA_RELEASE_DOCKER_REPO does not"
yaml="$(render MINA_RELEASE_DOCKER_REPO='< Internal | InternalEurope | Public >.Public' MINA_RELEASE_CHANNEL=stable)"
builds="$(build_lines <<< "$yaml")"
expect "images still tagged for the euro registry, never docker.io" \
  test "$(grep -c -- '--docker-registry europe-west3-docker.pkg.dev/o1labs-192920/euro-docker-repo' <<< "$builds")" -eq "$n"
expect_not "no image is tagged for docker.io" grep -q -- '--docker-registry docker.io' <<< "$builds"
expect_not "verification does not look for a docker.io-tagged image" \
  grep -q "load_from_cache.sh docker.io/" <<< "$yaml"
expect "config packages built for stable" grep -q "MINA_DEB_RELEASE=stable" <<< "$yaml"
expect "images built from the stable packages" test "$(grep -c -- '--deb-release stable' <<< "$builds")" -eq "$n"

echo "TEST: a misspelled release variable in the environment stops the render"
if "${CLEAN[@]}" MINA_RELEASE_DOCKER_REPO='< Internal | InternalEurope | Public >.Pubic' \
    CODENAMES_CONFIG=Noble_Amd64 NETWORK=Mainnet CONFIG_JSON_GZ_URL=https://example.invalid/c.json.gz \
    ./buildkite/scripts/entrypoints/run-hardfork-package-gen.sh > /dev/null 2>&1; then
  fail "a typo in MINA_RELEASE_DOCKER_REPO must fail the render"
else
  ok "a typo in MINA_RELEASE_DOCKER_REPO fails the render"
fi

echo "TEST: generic images from a version in the registry: no cached base"
yaml="$(render USE_GENERIC_DOCKERS_FROM_VERSION=4.0.4-c9e2eac)"
builds="$(build_lines <<< "$yaml")"
n="$(grep -c . <<< "$builds")"
expect "only the configured images are built (got $n)" test "$n" -eq 3
expect_not "no --base-cache-dir: the base is pulled" grep -q -- '--base-cache-dir' <<< "$builds"
expect "the configured images still go to the build cache" \
  test "$(grep -c -- '--build-cache-dir' <<< "$builds")" -eq "$n"
expect "verification loads the versioned image" \
  grep -q "load_from_cache.sh europe-west3-docker.pkg.dev/o1labs-192920/euro-docker-repo/mina-daemon:4.0.4-c9e2eac-noble-mainnet" <<< "$yaml"

echo "TEST: the verification steps wait for the reference ledgers they read"
yaml="$(render)"
for check in config ledgers tarballs; do
  expect "the $check check waits for the reference step" \
    grep -qx "_GenerateHardforkPackage-generate-reference-tarballs-noble" <<< "$(deps_of "_GenerateHardforkPackage-verify-packaged-artifacts-$check-noble")"
done
expect "the corrupted-artifacts check waits for it too" \
  grep -qx "_GenerateHardforkPackage-generate-reference-tarballs-noble" <<< "$(deps_of "_GenerateHardforkPackage-assert-unverify-corrupted-packaged-artifacts-noble")"
expect "the packaging waits for the generation step" \
  grep -qx "_GenerateHardforkPackage-generate-hardfork-tarballs-noble" <<< "$(deps_of "_GenerateHardforkPackage-build-hf-debian")"

echo "TEST: each verification step runs its checks"
yaml="$(render)"
step_commands="$(commands <<< "$yaml")"
expect "the corrupted config must fail on the hash mismatch, not on anything else" \
  grep -q -- "--checks config --expect-config-mismatch" <<< "$step_commands"
expect_not "no step counts any failure as a pass" grep -q "&& ! (FORKING_FROM_CONFIG_JSON" <<< "$step_commands"
# dhall text, not dhall-to-yaml: dhall-to-yaml 1.7 prints the quotes of a string.
prefork_version="$(dhall text <<< '(./buildkite/src/Constants/Prefork.dhall).version')"
# Prefork.sourceFormat selects the source flag of the generation step and
# --ledger-migration of the block checks. The two must agree: from the Mesa
# format the packaged ledger hashes are not those of the fork block, and every
# step with the block check must skip them; from this branch's own format no
# step may skip them.
source_format="$(dhall text <<< '(./buildkite/src/Constants/Prefork.dhall).sourceFormatName')"
expect "the generation step gets the source format of the prefork release ($source_format)" \
  grep -q -- "generate-fork-config-and-ledger-tarballs.sh .*--source-format $source_format " <<< "$step_commands"
# Two codenames, so that the image check of the second one is rendered too.
block_commands="$(commands <<< "$(render CODENAMES_CONFIG=Noble_Amd64,Jammy_Amd64)" | grep -E -- "--checks [a-z,]*block")"
expect "the config and image checks run the block check" \
  test "$(grep -cE -- "--checks (config,)?block" <<< "$block_commands")" -ge 2
case "$source_format" in
  mesa)
    migration_arg="--ledger-migration"
    expect_not "every block check skips the ledger hashes of the fork block" \
      grep -v -- "--ledger-migration" <<< "$block_commands"
    ;;
  current)
    migration_arg=""
    expect_not "no block check skips the ledger hashes of the fork block" \
      grep -q -- "--ledger-migration" <<< "$block_commands"
    ;;
  *)
    migration_arg=""
    fail "the source format is mesa or current (got: $source_format)"
    ;;
esac
expect "the config step compares the package with the fork block" \
  grep -q -- "--checks config,block,constants,artifacts $migration_arg --prefork-version $prefork_version" <<< "$step_commands"
expect "the ledgers step compares the accounts with the fork config" \
  grep -q -- "--checks ledgers,accounts" <<< "$step_commands"

echo "TEST: the state dump is checked at once, and no build waits for it"
yaml="$(render)"
expect "the preflight runs" grep -q "check-fork-dump.py --network mainnet --config-url https://example.invalid/config.json.gz --block-prefix gs://example/mainnet" <<< "$(commands <<< "$yaml")"
expect "the preflight waits for nothing" test -z "$(deps_of "_GenerateHardforkPackage-preflight-state-dump")"
expect "the reference tarballs wait for it, and the verification with them" \
  grep -qx "_GenerateHardforkPackage-preflight-state-dump" <<< "$(deps_of "_GenerateHardforkPackage-generate-reference-tarballs-noble")"
waiting="$(awk '
  /^  - / { key = "" }
  /^    .key.: / { sub(/^    .key.: \x27/, ""); sub(/\x27$/, ""); key = $0; if (w) print key; w = 0 }
  /.step.: .*preflight-state-dump/ { w = 1 }
' <<< "$yaml")"
expect "nothing else waits for it, so no deb or image is delayed (got: $waiting)" \
  test "$waiting" = "_GenerateHardforkPackage-generate-reference-tarballs-noble"

echo "TEST: every amd64 codename has its image checked"
yaml="$(render CODENAMES_CONFIG=Noble_Amd64,Jammy_Amd64,Bookworm_Arm64)"
undefined="$(comm -23 \
  <(grep -oE "_GenerateHardforkPackage-[A-Za-z0-9_-]+" <<< "$yaml" | sort -u) \
  <(keys <<< "$yaml"))"
expect "no undefined depends_on target (got: ${undefined:-none})" test -z "$undefined"
deps="$(deps_of "_GenerateHardforkPackage-verify-packaged-image-jammy")"
expect "the jammy check waits for the jammy image" grep -qx "_GenerateHardforkPackage-daemon_config-mainnet-jammy-docker-image" <<< "$deps"
expect "the jammy check waits for the reference ledgers" grep -qx "_GenerateHardforkPackage-generate-reference-tarballs-noble" <<< "$deps"
expect_not "the first codename is not checked twice" grep -q "verify-packaged-image-noble" <<< "$yaml"
expect_not "arm64 is left out: the verification runs on amd64 agents" grep -q "verify-packaged-image-bookworm" <<< "$yaml"

echo "TEST: a ready config replaces the generation, and the images still wait for the packages"
yaml="$(render HARDFORK_CONFIG_URL=https://example.invalid/mainnet-hardfork-config-3Nabc.tar.gz CODENAMES_CONFIG=Noble_Amd64,Jammy_Amd64)"
undefined="$(comm -23 \
  <(grep -oE "_GenerateHardforkPackage-[A-Za-z0-9_-]+" <<< "$yaml" | sort -u) \
  <(keys <<< "$yaml"))"
expect "no undefined depends_on target (got: ${undefined:-none})" test -z "$undefined"
step_commands="$(commands <<< "$yaml")"
expect "the fetch step runs" \
  grep -q "fetch-hardfork-config.sh --network mainnet --url https://example.invalid/mainnet-hardfork-config-3Nabc.tar.gz --config-json-gz-url https://example.invalid/config.json.gz" <<< "$step_commands"
expect_not "no step rebuilds the ledgers" grep -q "generate-fork-config-and-ledger-tarballs" <<< "$step_commands"
expect "the fetch step waits for nothing" test -z "$(deps_of "_GenerateHardforkPackage-generate-hardfork-tarballs-noble")"
deps="$(deps_of "_GenerateHardforkPackage-build-hf-debian")"
expect "the packaging waits for the fetch" grep -qx "_GenerateHardforkPackage-generate-hardfork-tarballs-noble" <<< "$deps"
expect "the packaging waits for the artifacts, or the images start without them" \
  grep -qx "_GenerateHardforkPackage-build-deb-pkg-noble" <<< "$deps"
expect "the verification takes the reference ledgers from the fetch" \
  grep -qx "_GenerateHardforkPackage-generate-hardfork-tarballs-noble" <<< "$(deps_of "_GenerateHardforkPackage-verify-packaged-artifacts-config-noble")"
expect "so does the image check of the other codenames" \
  grep -qx "_GenerateHardforkPackage-generate-hardfork-tarballs-noble" <<< "$(deps_of "_GenerateHardforkPackage-verify-packaged-image-jammy")"
expect "the verification still waits for the preflight" \
  grep -qx "_GenerateHardforkPackage-preflight-state-dump" <<< "$(deps_of "_GenerateHardforkPackage-verify-packaged-artifacts-config-noble")"
expect "so does the image check" \
  grep -qx "_GenerateHardforkPackage-preflight-state-dump" <<< "$(deps_of "_GenerateHardforkPackage-verify-packaged-image-jammy")"
expect_not "the fetch does not wait for the preflight" \
  grep -qx "_GenerateHardforkPackage-preflight-state-dump" <<< "$(deps_of "_GenerateHardforkPackage-generate-hardfork-tarballs-noble")"
expect_not "nor does the packaging" \
  grep -qx "_GenerateHardforkPackage-preflight-state-dump" <<< "$(deps_of "_GenerateHardforkPackage-build-hf-debian")"

if [[ "$FAILED" -ne 0 ]]; then
  echo "❌ test_hardfork_render: failures"
  exit 1
fi
echo "✅ test_hardfork_render: all passed"
