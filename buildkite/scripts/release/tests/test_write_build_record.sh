#!/bin/bash

# Tests write_build_record.sh in a scratch git repository with fake build
# outputs, with buildkite-cache-manager and buildkite-agent stubbed to copy the
# record where the test can read it.
#
# Usage: buildkite/scripts/release/tests/test_write_build_record.sh

set -eo pipefail

SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/write_build_record.sh"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
fail() { echo "FAIL: $*"; failures=$((failures + 1)); }
pass() { echo "ok:   $*"; }
# expect <what> <actual> <expected>
expect() {
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1: got '$2', expected '$3'"; fi
}

mkdir -p "$WORK/bin" "$WORK/out"
cat > "$WORK/bin/buildkite-cache-manager" <<STUB
#!/bin/bash
[[ \$1 == write ]] && cp "\$2" "$WORK/out/cache-\$(basename "\$2")" && echo "\$3" > "$WORK/out/cache-dest"
STUB
cat > "$WORK/bin/buildkite-agent" <<STUB
#!/bin/bash
[[ \$1 == artifact && \$2 == upload ]] && cp "\$3" "$WORK/out/uploaded-\$(basename "\$3")"
STUB
chmod +x "$WORK/bin/"*

repo() {
  rm -rf "$WORK/repo" "$WORK/out/"* && mkdir -p "$WORK/repo" && cd "$WORK/repo"
  git init -q && git -c user.name=t -c user.email=t@t commit -q --allow-empty -m init
  mkdir -p _build/default/src/app/cli/src _build/default/src/app/logproc src/app/libp2p_helper/result/bin
  printf 'mina' > _build/default/src/app/cli/src/mina.exe
  printf 'logproc' > _build/default/src/app/logproc/logproc.exe
  printf 'ppx' > _build/default/src/app/cli/src/ppx.exe
  printf 'helper' > src/app/libp2p_helper/result/bin/libp2p_helper
  printf 'deb1' > _build/mina-devnet_1.0_amd64.deb
  printf 'deb2' > _build/mina-logproc_1.0_amd64.deb
}

run() {
  PATH="$WORK/bin:$PATH" BUILDKITE_STEP_KEY=build-apps BUILDKITE_BRANCH=compatible \
    BUILDKITE_PIPELINE_SLUG=mina-o-1-labs BUILDKITE_BUILD_NUMBER=42 \
    BUILDKITE_BUILD_URL=https://buildkite.com/o-1-labs-2/mina-o-1-labs/builds/42 \
    BUILDKITE_JOB_ID=job-1 DUNE_PROFILE=devnet "$SCRIPT" "$@"
}

sha() { printf '%s' "$1" | sha256sum | cut -d' ' -f1; }

# binaries
repo
run binaries bookworm >/dev/null
record="$WORK/out/uploaded-binaries-build-apps.json"
if [[ -f "$record" ]]; then pass "binaries record uploaded"; else fail "binaries record not uploaded"; fi
expect "cache copy equals upload" "$(cat "$WORK/out/cache-binaries-build-apps.json")" "$(cat "$record")"
expect "cache path" "$(cat "$WORK/out/cache-dest")" "build-record/bookworm/"
expect "schema" "$(jq -r .schema "$record")" "mina-build-record/1"
expect "commit" "$(jq -r .source.commit "$record")" "$(git rev-parse HEAD)"
expect "build identity" "$(jq -r '"\(.build.pipeline)#\(.build.number) \(.build.step)"' "$record")" "mina-o-1-labs#42 build-apps"
expect "binaries listed by name, ppx left out" "$(jq -c '[.artifacts[].name]' "$record")" '["libp2p_helper","logproc.exe","mina.exe"]'
expect "binary sha256" "$(jq -r '.artifacts[] | select(.name=="mina.exe") | .sha256' "$record")" "$(sha mina)"

# packaging, with a variant
repo
run packaging bookworm instrumented >/dev/null
record="$WORK/out/uploaded-packaging-build-apps.json"
expect "variant cache path" "$(cat "$WORK/out/cache-dest")" "build-record/bookworm/instrumented/"
expect "debs listed" "$(jq -c '[.artifacts[].name]' "$record")" '["mina-devnet_1.0_amd64.deb","mina-logproc_1.0_amd64.deb"]'
expect "deb sha256" "$(jq -r '.artifacts[0].sha256' "$record")" "$(sha deb1)"

# two binaries with one name are refused
repo
mkdir -p _build/default/src/other && printf 'other' > _build/default/src/other/mina.exe
if run binaries bookworm >/dev/null 2>&1; then fail "duplicate names accepted"; else pass "duplicate names refused"; fi

# nothing to record is refused
repo
rm -f _build/*.deb
if run packaging bookworm >/dev/null 2>&1; then fail "empty packaging accepted"; else pass "empty packaging refused"; fi

# an unknown part is refused
repo
if run images bookworm >/dev/null 2>&1; then fail "unknown part accepted"; else pass "unknown part refused"; fi

if [[ $failures -ne 0 ]]; then
  echo "$failures failed"
  exit 1
fi
echo "All tests passed"
