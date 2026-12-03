#!/usr/bin/env bash

# This scripts builds a designated PREFORK branch and current branch with dune
# 0. Prepare environment if needed
# 1. Build PREFORK as a prefork build;
# 2. Build the commit under test as the postfork build, and hardfork_test;
# 3. Execute hardfork_test on them.

# Step 0. Prepare environment if needed
set -eux -o pipefail

PREFORK=""
EXTRA_ARGS=()

USAGE="Usage: $0 --fork-from <PREFORK> [ADDITONAL ARGS TO HF TEST...]"
usage() {
  if (( $# > 0 )); then
    echo "$1" >&2
    echo "$USAGE"
    exit 1
  else
    echo "$USAGE"
    exit 0
  fi
}

# ---- argument parsing --------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    --fork-from)
      # ensure value exists
      if [[ $# -lt 2 ]]; then
        usage "Error: $1 requires an argument."
      fi
      PREFORK="$2"
      shift 2
      ;;
    --help|-h)
      usage
      ;;
    *)
      EXTRA_ARGS+=("$1")
      shift
      ;;
  esac
done

if [[ -z "$PREFORK" ]]; then
  usage "Error: --fork-from must be provided."
fi

export MINA_PROFILE="devnet"

pushd "$(git rev-parse --show-toplevel)"
SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )

if [ -n "${BUILDKITE:-}" ]; then
  git config --global --add safe.directory /workdir
fi

TEST_COMMIT="$(git rev-parse HEAD)"


if [ -n "${BUILDKITE:-}" ]; then
  # This is a CI run, ensure the toolchain image has everything we want.
  set +u
  # shellcheck disable=SC1090
  source ~/.profile
  set -u

  pip3 install --user --break-system-packages \
    -r scripts/mina-local-network/requirements.txt

  git fetch origin
fi

ulimit -s 65532 || true
ulimit -n 10240 || true

# Build the devnet daemon of the current checkout into $1/bin. The daemon is
# wrapped to use the libp2p_helper built alongside it: otherwise it would pick
# up whichever helper is in the checkout when it starts.
build_daemon() {
  local out
  out="$PWD/$1"

  git submodule update --init --recursive --depth 1
  rm -rf src/app/libp2p_helper/result src/libp2p_ipc/libp2p_ipc.capnp.go
  make libp2p_helper
  MINA_COMMIT_SHA1="$(git rev-parse HEAD)" dune build --profile=devnet \
    src/app/cli/src/mina.exe \
    src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe

  mkdir -p "$out/bin" "$out/libexec"
  cp src/app/libp2p_helper/result/bin/libp2p_helper "$out/libexec/libp2p_helper"
  cp _build/default/src/app/cli/src/mina.exe "$out/libexec/mina"
  cp _build/default/src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe \
    "$out/bin/runtime_genesis_ledger"
  cat > "$out/bin/mina" <<EOF
#!/usr/bin/env bash
export MINA_LIBP2P_HELPER_PATH="$out/libexec/libp2p_helper"
exec "$out/libexec/mina" "\$@"
EOF
  chmod +x "$out/bin/mina"
}

# 1. Build PREFORK as a prefork build;
git checkout $PREFORK
build_daemon prefork-devnet

# 2. Build the commit under test as the postfork build, and hardfork_test.
# The postfork daemon must come from the commit under test, not from a fixed
# branch: otherwise a PR that changes the postfork daemon -- such as a
# protocol_version_transaction bump -- is never exercised by this job, and the
# nightly on a given branch tests some other branch's daemon.
git checkout "$TEST_COMMIT"
build_daemon postfork-devnet

MINA_COMMIT_SHA1="$TEST_COMMIT" dune build --profile=devnet \
  src/app/mina_graphql_client/mina_graphql_client_app.exe
mkdir -p mina-graphql-client/bin
cp _build/default/src/app/mina_graphql_client/mina_graphql_client_app.exe \
  mina-graphql-client/bin/mina-graphql-client

mkdir -p hardfork_test/bin
(cd src/app/hardfork_test/src && go build -o "$OLDPWD/hardfork_test/bin/hardfork_test" ./cmd)

# 3. Execute hardfork_test on them.

SLOT_TX_END=${SLOT_TX_END:-$((RANDOM%120+30))}
# WARN: ensure SLOT_CHAIN_END - SLOT_TX_END > k is always true!
SLOT_CHAIN_END=${SLOT_CHAIN_END:-$((SLOT_TX_END+8))}

NETWORK_ROOT=$(mktemp -d --tmpdir hardfork-network.XXXXXXX)

hardfork_test/bin/hardfork_test \
  --main-mina-exe prefork-devnet/bin/mina \
  --main-runtime-genesis-ledger prefork-devnet/bin/runtime_genesis_ledger \
  --fork-mina-exe postfork-devnet/bin/mina \
  --fork-runtime-genesis-ledger postfork-devnet/bin/runtime_genesis_ledger \
  --mina-graphql-client-exe mina-graphql-client/bin/mina-graphql-client \
  --slot-tx-end "$SLOT_TX_END" \
  --slot-chain-end "$SLOT_CHAIN_END" \
  --script-dir "$SCRIPT_DIR" \
  --root "$NETWORK_ROOT" \
  "${EXTRA_ARGS[@]}"

popd
