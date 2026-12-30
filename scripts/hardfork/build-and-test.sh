#!/usr/bin/env bash

# This scripts builds a designated PREFORK branch and current branch with dune
# 0. Prepare environment if needed
# 1. Build PREFORK as a prefork build;
# 2. Build the commit under test as the postfork build, and hardfork_test;
# 3. Execute hardfork_test on them.
#
# When HARDFORK_TEST_PG_URI is set (CI starts a PostgreSQL server and sets it),
# both networks also run an archive node in that database, and the test checks
# the archive upgrade, the hard-fork data repair and rosetta-cli across the
# fork.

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

  # PostgreSQL for the archive across the fork, from the toolchain image's
  # postgresql package. The job runs as the opam user, so the server can run
  # as that user, in a cluster of its own.
  PG_BIN=$(printf "%s\n" /usr/lib/postgresql/*/bin | sort -V | tail -n1)
  PG_DATA=$(mktemp -d --tmpdir hardfork-pgdata.XXXXXXX)
  PG_SOCKET_DIR=$(mktemp -d --tmpdir hardfork-pgsocket.XXXXXXX)
  "$PG_BIN/initdb" -D "$PG_DATA" -U postgres --auth=trust >/dev/null
  "$PG_BIN/pg_ctl" -D "$PG_DATA" -l "$PG_DATA/postgres.log" -w start \
    -o "-c listen_addresses=127.0.0.1 -c port=5432 -c max_connections=200 -k $PG_SOCKET_DIR"
  export HARDFORK_TEST_PG_URI="postgres://postgres:postgres@127.0.0.1:5432/archive"
fi

# The toolchain image of the commit under test builds both daemons. Warn when
# the prefork branch pins a different environment, so that a failure of the
# prefork build explains itself.
if ! git diff --quiet "$PREFORK" "$TEST_COMMIT" -- opam.export dockerfiles/toolchain; then
  echo "WARNING: $PREFORK and $TEST_COMMIT differ in opam.export or dockerfiles/toolchain." >&2
  echo "The toolchain of $TEST_COMMIT builds the prefork daemon, not the toolchain of $PREFORK." >&2
  git --no-pager diff --stat "$PREFORK" "$TEST_COMMIT" -- opam.export dockerfiles/toolchain >&2
fi

# rosetta-cli, as the rosetta integration test installs it: from the CI cache,
# or built from its sources. It is installed while the commit under test is
# checked out, since the script comes from it.
ROSETTA_CLI="$PWD/rosetta-cli/bin/rosetta-cli"
if [[ -n "${HARDFORK_TEST_PG_URI:-}" ]]; then
  mkdir -p "$(dirname "$ROSETTA_CLI")"
  SUDO="" ROSETTA_CLI_INSTALL_PATH="$ROSETTA_CLI" \
    ./buildkite/scripts/tests/rosetta/install-cli.sh
  # install-cli.sh does nothing when a rosetta-cli is on the PATH already.
  [[ -x "$ROSETTA_CLI" ]] || ROSETTA_CLI=$(command -v rosetta-cli)
fi

# create_schema.sql of the prefork version, copied while it is checked out.
ARCHIVE_SQL_DIR=$(mktemp -d --tmpdir hardfork-archive-sql.XXXXXXX)

ulimit -s 65532 || true
ulimit -n 10240 || true

# Build the devnet daemon of the current checkout into $1/bin, and its archive
# node into $1-archive/bin. The daemon is wrapped to use the libp2p_helper
# built alongside it: otherwise it would pick up whichever helper is in the
# checkout when it starts. Further dune targets of the checkout can follow
# $1; they are built with the daemon, and copied by the caller.
build_daemon() {
  local out archive
  out="$PWD/$1"
  archive="$PWD/$1-archive"
  shift

  git submodule update --init --recursive --depth 1
  rm -rf src/app/libp2p_helper/result src/libp2p_ipc/libp2p_ipc.capnp.go
  make libp2p_helper
  MINA_COMMIT_SHA1="$(git rev-parse HEAD)" dune build --profile=devnet \
    src/app/cli/src/mina.exe \
    src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe \
    src/app/archive/archive.exe \
    "$@"

  mkdir -p "$out/bin" "$out/libexec" "$archive/bin"
  cp src/app/libp2p_helper/result/bin/libp2p_helper "$out/libexec/libp2p_helper"
  cp _build/default/src/app/cli/src/mina.exe "$out/libexec/mina"
  cp _build/default/src/app/runtime_genesis_ledger/runtime_genesis_ledger.exe \
    "$out/bin/runtime_genesis_ledger"
  cp _build/default/src/app/archive/archive.exe "$archive/bin/mina-archive"
  cat > "$out/bin/mina" <<EOF
#!/usr/bin/env bash
export MINA_LIBP2P_HELPER_PATH="$out/libexec/libp2p_helper"
exec "$out/libexec/mina" "\$@"
EOF
  chmod +x "$out/bin/mina"
}

# 1. Build PREFORK as a prefork build;
git checkout "$PREFORK"
build_daemon prefork-devnet
cp src/app/archive/create_schema.sql "$ARCHIVE_SQL_DIR/prefork_create_schema.sql"

# 2. Build the commit under test as the postfork build, and hardfork_test.
# The postfork daemon must come from the commit under test, not from a fixed
# branch: otherwise a PR that changes the postfork daemon -- such as a
# protocol_version_transaction bump -- is never exercised by this job, and the
# nightly on a given branch tests some other branch's daemon.
git checkout "$TEST_COMMIT"
build_daemon postfork-devnet \
  src/app/archive_hardfork_toolbox/archive_hardfork_toolbox.exe \
  src/app/patch_fork_ledgers/patch_fork_ledgers.exe \
  src/app/rosetta/rosetta.exe \
  src/app/rosetta/ocaml-signer/signer.exe \
  src/app/mina_graphql_client/mina_graphql_client_app.exe

cp _build/default/src/app/archive_hardfork_toolbox/archive_hardfork_toolbox.exe \
  postfork-devnet-archive/bin/mina-archive-hardfork-toolbox
cp _build/default/src/app/patch_fork_ledgers/patch_fork_ledgers.exe \
  postfork-devnet/bin/patch_fork_ledgers
cp _build/default/src/app/rosetta/rosetta.exe postfork-devnet/bin/rosetta
cp _build/default/src/app/rosetta/ocaml-signer/signer.exe \
  postfork-devnet/bin/mina-ocaml-signer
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

ARCHIVE_ARGS=()
if [[ -n "${HARDFORK_TEST_PG_URI:-}" ]]; then
  ARCHIVE_ARGS=(
    --pg-uri "$HARDFORK_TEST_PG_URI"
    --main-archive-exe "$PWD/prefork-devnet-archive/bin/mina-archive"
    --main-archive-schema "$ARCHIVE_SQL_DIR/prefork_create_schema.sql"
    --fork-archive-exe "$PWD/postfork-devnet-archive/bin/mina-archive"
    --fork-archive-upgrade-script "$PWD/src/app/archive/upgrade.sql"
    --fork-archive-toolbox-exe "$PWD/postfork-devnet-archive/bin/mina-archive-hardfork-toolbox"
    --fork-rosetta-exe "$PWD/postfork-devnet/bin/rosetta"
    --fork-signer-exe "$PWD/postfork-devnet/bin/mina-ocaml-signer"
    --rosetta-cli-exe "$ROSETTA_CLI"
    --rosetta-cli-config-dir "$PWD/src/app/rosetta/rosetta-cli-config"
  )
fi

hardfork_test/bin/hardfork_test \
  --main-mina-exe prefork-devnet/bin/mina \
  --main-runtime-genesis-ledger prefork-devnet/bin/runtime_genesis_ledger \
  --fork-mina-exe postfork-devnet/bin/mina \
  --fork-runtime-genesis-ledger postfork-devnet/bin/runtime_genesis_ledger \
  --fork-ledger-patch-exe postfork-devnet/bin/patch_fork_ledgers \
  --mina-graphql-client-exe mina-graphql-client/bin/mina-graphql-client \
  --slot-tx-end "$SLOT_TX_END" \
  --slot-chain-end "$SLOT_CHAIN_END" \
  --script-dir "$SCRIPT_DIR" \
  --root "$NETWORK_ROOT" \
  "${ARCHIVE_ARGS[@]}" \
  "${EXTRA_ARGS[@]}"

popd
