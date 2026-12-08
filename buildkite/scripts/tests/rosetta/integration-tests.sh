#!/bin/bash
set -eox pipefail

# Provision mina, mina-archive, mina-rosetta and mina-zkapp-test-transaction on
# the host (toolchain container), plus the rosetta-cli golang binary.
# mina-zkapp-test-transaction comes only from the apps cache of the build
# (APPS_BARE_BINARIES): no Debian package holds it. Both helpers run as child
# processes so their strict-mode flags don't leak into this shell.
./buildkite/scripts/tests/rosetta/install-debs.sh
./buildkite/scripts/tests/rosetta/install-cli.sh

# `mina daemon` refuses to load the libp2p keypair if any ancestor dir is
# group/world-readable. The toolchain image's $HOME (=/home/opam) is 0755
# by default; the previous mina-rosetta image was already 0700. Locking it
# down here prevents the daemon from aborting at boot with a configuration
# error.
chmod 700 "${HOME}"

# Function to collect logs. Idempotent — collect_logs_done guards against
# the EXIT trap firing it a second time after a manual end-of-script call.
COLLECT_LOGS_DONE=0
collect_logs() {
    [ "$COLLECT_LOGS_DONE" = "1" ] && return 0
    COLLECT_LOGS_DONE=1

    # Stop the long-running transaction senders we spawned in the background
    # so they don't keep firing mina client commands while we're collecting
    # logs (the daemon may already be on its way down).
    for pid in "${TXN_SENDER_PIDS[@]:-}"; do
        [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
    done

    # Capture daemon status *before* stopping the daemon, so the artifact
    # actually reflects the daemon's terminal state instead of a 'connection
    # refused' message.
    mkdir -p test_output/artifacts
    mina client status --json >test_output/artifacts/daemon-status.json 2>/dev/null \
        || echo "Could not get daemon status" >test_output/artifacts/daemon-status.json

    # Graceful daemon shutdown if still running. `${DAEMON_PID:-}` so the
    # trap survives `set -u` when we exit before the daemon was started.
    if [ -n "${DAEMON_PID:-}" ] && kill -0 "$DAEMON_PID" 2>/dev/null; then
        echo "Stopping daemon gracefully..."
        if ! mina client stop-daemon 2>/dev/null; then
            echo "Failed to stop daemon gracefully, using SIGTERM" >&2
            kill -TERM "$DAEMON_PID"
            sleep 2
        fi
    fi

    echo "========================= COLLECTING LOGS ==========================="
    cp daemon-stdout.log test_output/artifacts/ 2>/dev/null || echo "daemon-stdout.log not found"
    cp daemon-stderr.log test_output/artifacts/ 2>/dev/null || echo "daemon-stderr.log not found"
    cp -r "${MINA_CONFIG_DIR}" test_output/artifacts/mina-config 2>/dev/null || echo "mina config dir not accessible"

    echo "Logs collected in test_output/artifacts/"
}

# Track background transaction-sender PIDs so collect_logs can kill them.
TXN_SENDER_PIDS=()

# Ensure logs are collected on exit (even on failure)
trap collect_logs EXIT

# These tests use the mina binary, as rosetta-cli assumes we use a testnet.
# See https://github.com/coinbase/rosetta-sdk-go/blob/master/keys/signer_pallas.go#L222

export MINA_NETWORK=${MINA_NETWORK:=testnet}
export LOG_LEVEL="${LOG_LEVEL:=Info}"

# Postgres database connection string and related variables
POSTGRES_VERSION=$(psql -V | cut -d " " -f 3 | sed 's/.[[:digit:]]*$//g')
export POSTGRES_VERSION
export POSTGRES_USERNAME=${POSTGRES_USERNAME:=pguser}
export POSTGRES_DBNAME=${POSTGRES_DBNAME:=archive}
export POSTGRES_DATA_DIR=${POSTGRES_DATA_DIR:=/data/postgresql}
export PG_CONN=postgres://${POSTGRES_USERNAME}:${POSTGRES_USERNAME}@127.0.0.1:5432/${POSTGRES_DBNAME}

# Mina Archive variables
export MINA_ARCHIVE_PORT=${MINA_ARCHIVE_PORT:=3086}
# Prefer the deb-installed schema; fall back to the in-repo copy when running
# from bare binaries (no mina-archive deb present).
DEB_ARCHIVE_SQL_SCHEMA_PATH=/etc/mina/archive/create_schema.sql
if [ ! -f "$DEB_ARCHIVE_SQL_SCHEMA_PATH" ]; then
  DEB_ARCHIVE_SQL_SCHEMA_PATH=./src/app/archive/create_schema.sql
fi
export MINA_ARCHIVE_SQL_SCHEMA_PATH=${MINA_ARCHIVE_SQL_SCHEMA_PATH:=$DEB_ARCHIVE_SQL_SCHEMA_PATH}

# Mina Rosetta variables
export MINA_ROSETTA_ONLINE_PORT=${MINA_ROSETTA_ONLINE_PORT:=3087}
export MINA_ROSETTA_OFFLINE_PORT=${MINA_ROSETTA_OFFLINE_PORT:=3088}
export MINA_ROSETTA_PG_DATA_INTERVAL=${MINA_ROSETTA_PG_DATA_INTERVAL:=30}
export MINA_ROSETTA_MAX_DB_POOL_SIZE=${MINA_ROSETTA_MAX_DB_POOL_SIZE:=128}

# Mina Daemon variables
export MINA_LIBP2P_KEYPAIR_PATH="${MINA_LIBP2P_KEYPAIR_PATH:=$HOME/libp2p-keypair}"
export MINA_KEYS_PATH="${MINA_KEYS_PATH:=$HOME/keys}"
export MINA_LIBP2P_HELPER_PATH=/usr/local/bin/libp2p_helper
export MINA_LIBP2P_PASS=${MINA_LIBP2P_PASS:=''}
export MINA_PRIVKEY_PASS=${MINA_PRIVKEY_PASS:=''}
export MINA_CONFIG_FILE=$HOME/${MINA_NETWORK}.json
export MINA_CONFIG_DIR="${MINA_CONFIG_DIR:=$HOME/.mina-config}"
export MINA_GRAPHQL_PORT=${MINA_GRAPHQL_PORT:=3085}

# Rosetta CLI variables
# Files from ROSETTA_CLI_CONFIG_FILES will be read from
# ROSETTA_CONFIGURATION_INPUT_DIR and some placeholders will be
# substituted.
# Prefer the deb-installed rosetta-cli-config templates; fall back to the
# in-repo copies when running from bare binaries (no mina-rosetta deb present).
DEB_ROSETTA_CONFIGURATION_INPUT_DIR=/etc/mina/rosetta/rosetta-cli-config
if [ ! -d "$DEB_ROSETTA_CONFIGURATION_INPUT_DIR" ]; then
  DEB_ROSETTA_CONFIGURATION_INPUT_DIR=./src/app/rosetta/rosetta-cli-config
fi
ROSETTA_CONFIGURATION_INPUT_DIR=${ROSETTA_CONFIGURATION_INPUT_DIR:=$DEB_ROSETTA_CONFIGURATION_INPUT_DIR}
ROSETTA_CLI_CONFIG_FILES=${ROSETTA_CLI_CONFIG_FILES:="config.json mina.ros"}
ROSETTA_CLI_MAIN_CONFIG_FILE=${ROSETTA_CLI_MAIN_CONFIG_FILE:="config.json"}

# Frequency (in seconds) at which payment operations will be sent
TRANSACTION_FREQUENCY=10

# Libp2p Keypair
echo "=========================== GENERATING KEYPAIR IN ${MINA_LIBP2P_KEYPAIR_PATH} ==========================="
mina libp2p generate-keypair -privkey-path $MINA_LIBP2P_KEYPAIR_PATH

# Configuration
echo "=========================== GENERATING GENESIS LEDGER FOR ${MINA_NETWORK} ==========================="
mkdir -p $MINA_KEYS_PATH
BLOCK_PRODUCER_KEY=$MINA_KEYS_PATH/block-producer.key
SNARK_PRODUCER_KEY=$MINA_KEYS_PATH/snark-producer.key
ZKAPP_FEE_PAYER_KEY=$MINA_KEYS_PATH/zkapp-fee-payer.key
ZKAPP_SENDER_KEY=$MINA_KEYS_PATH/zkapp-sender.key
ZKAPP_ACCOUNT_KEY=$MINA_KEYS_PATH/zkapp-account.key
TIME_VESTING_ACCOUNT_1_KEY=$MINA_KEYS_PATH/time-vesting-account-1.key
TIME_VESTING_ACCOUNT_2_KEY=$MINA_KEYS_PATH/time-vesting-account-2.key
keys=("$BLOCK_PRODUCER_KEY" "$SNARK_PRODUCER_KEY" "$ZKAPP_FEE_PAYER_KEY" "$ZKAPP_SENDER_KEY" "$ZKAPP_ACCOUNT_KEY" "$TIME_VESTING_ACCOUNT_1_KEY" "$TIME_VESTING_ACCOUNT_2_KEY")
for key in "${keys[@]}"; do
  mina advanced generate-keypair --privkey-path $key
done
chmod -R 0700 $MINA_KEYS_PATH
BLOCK_PRODUCER_PUB_KEY=$(cat ${BLOCK_PRODUCER_KEY}.pub)
SNARK_PRODUCER_PK=$(cat ${SNARK_PRODUCER_KEY}.pub)
ZKAPP_FEE_PAYER_PUB_KEY=$(cat ${ZKAPP_FEE_PAYER_KEY}.pub)
ZKAPP_SENDER_PUB_KEY=$(cat ${ZKAPP_SENDER_KEY}.pub)
ZKAPP_ACCOUNT_PUB_KEY=$(cat ${ZKAPP_ACCOUNT_KEY}.pub)
TIME_VESTING_ACCOUNT_1_PUB_KEY=$(cat ${TIME_VESTING_ACCOUNT_1_KEY}.pub)
TIME_VESTING_ACCOUNT_2_PUB_KEY=$(cat ${TIME_VESTING_ACCOUNT_2_KEY}.pub)

mkdir -p $MINA_CONFIG_DIR/wallets/store
cp ${BLOCK_PRODUCER_KEY} $MINA_CONFIG_DIR/wallets/store/$BLOCK_PRODUCER_PUB_KEY
CURRENT_TIME=$(date +"%Y-%m-%dT%H:%M:%S%z")
cat <<EOF >"$MINA_CONFIG_FILE"
{
  "genesis": { "genesis_state_timestamp": "$CURRENT_TIME" },
  "proof": { "block_window_duration_ms": 20000 },
  "daemon": { "network_id": "${MINA_NETWORK}" },
  "ledger": {
    "add_genesis_winner": true,
    "accounts": [
      { "pk": "${BLOCK_PRODUCER_PUB_KEY}", "balance": "600000000", "delegate": null, "sk": null },
      { "pk": "${SNARK_PRODUCER_PK}", "balance": "2000000", "delegate": "${BLOCK_PRODUCER_PUB_KEY}", "sk": null },
      { "pk": "${ZKAPP_FEE_PAYER_PUB_KEY}", "balance": "1000000", "delegate": null, "sk": null },
      { "pk": "${ZKAPP_SENDER_PUB_KEY}", "balance": "1000000", "delegate": null, "sk": null },
      { "pk": "${ZKAPP_ACCOUNT_PUB_KEY}", "balance": "1000000", "delegate": null, "sk": null },
      { "pk": "${TIME_VESTING_ACCOUNT_1_PUB_KEY}", "balance": "1000000", "delegate": null, "sk": null, "timing": { "initial_minimum_balance": "1000000", "cliff_time": "10", "cliff_amount": "1000000", "vesting_period": "1", "vesting_increment": "0" } },
      { "pk": "${TIME_VESTING_ACCOUNT_2_PUB_KEY}", "balance": "2000000", "delegate": null, "sk": null, "timing": { "initial_minimum_balance": "1000000", "cliff_time": "5", "cliff_amount": "1000000", "vesting_period": "1", "vesting_increment": "200000" } }
    ]
  }
}
EOF

ROSETTA_CONFIGURATION_OUTPUT_DIR=/tmp/rosetta-cli-config
mkdir -p "$ROSETTA_CONFIGURATION_OUTPUT_DIR"

# Create interesting accounts file
ROSETTA_CLI_INTERESTING_ACCOUNTS_FILENAME=interesting_accounts.json
ROSETTA_CLI_INTERESTING_ACCOUNTS_FILEPATH="${ROSETTA_CONFIGURATION_OUTPUT_DIR}/${ROSETTA_CLI_INTERESTING_ACCOUNTS_FILENAME}"
cat <<EOF >"$ROSETTA_CLI_INTERESTING_ACCOUNTS_FILEPATH"
[
  { "account_identifier": { "address": "${TIME_VESTING_ACCOUNT_1_PUB_KEY}" }, "currency": { "symbol": "MINA", "decimals": 9 } },
  { "account_identifier": { "address": "${TIME_VESTING_ACCOUNT_2_PUB_KEY}" }, "currency": { "symbol": "MINA", "decimals": 9 } }
]
EOF
# Stage all rosetta-cli config templates into a writable temp dir before
# applying jq/sed substitutions. The deb-installed copies under
# /etc/mina/rosetta/rosetta-cli-config are root-owned, and this script now
# runs as opam in the toolchain container (the previous mina-rosetta image
# ran as root, so in-place edits worked there).
cp "${ROSETTA_CONFIGURATION_INPUT_DIR}/"* "${ROSETTA_CONFIGURATION_OUTPUT_DIR}/"

ROSETTA_CONFIGURATION_FILE="${ROSETTA_CONFIGURATION_OUTPUT_DIR}/${ROSETTA_CLI_MAIN_CONFIG_FILE}"

jq -r --arg file ${ROSETTA_CLI_INTERESTING_ACCOUNTS_FILENAME} '.data_directory = $file' "${ROSETTA_CONFIGURATION_FILE}" >"${ROSETTA_CONFIGURATION_FILE}.tmp"
mv "${ROSETTA_CONFIGURATION_FILE}.tmp" "${ROSETTA_CONFIGURATION_FILE}"

# Substitute placeholders in rosetta-cli configuration (in place in OUTPUT_DIR).
# Disable xtrace around the private-key extraction + substitution so the
# hex-encoded key never appears in CI logs, then restore it.
{ set +x; } 2>/dev/null
BLOCK_PRODUCER_PRIVKEY=$(mina-ocaml-signer hex-of-private-key-file --private-key-path "${BLOCK_PRODUCER_KEY}")
for config_file in $ROSETTA_CLI_CONFIG_FILES; do
  sed -i \
    -e "s/PLACEHOLDER_PREFUNDED_PRIVKEY/${BLOCK_PRODUCER_PRIVKEY}/" \
    -e "s/PLACEHOLDER_PREFUNDED_ADDRESS/${BLOCK_PRODUCER_PUB_KEY}/" \
    -e "s/PLACEHOLDER_ROSETTA_OFFLINE_PORT/${MINA_ROSETTA_OFFLINE_PORT}/" \
    -e "s/PLACEHOLDER_ROSETTA_ONLINE_PORT/${MINA_ROSETTA_ONLINE_PORT}/" \
    -e "s/PLACEHOLDER_NETWORK_NAME/${MINA_NETWORK}/" \
    "${ROSETTA_CONFIGURATION_OUTPUT_DIR}/${config_file}"
done
unset BLOCK_PRODUCER_PRIVKEY
set -x

# Import Genesis Accounts
echo "==================== IMPORTING GENESIS ACCOUNTS ======================"
mina accounts import --privkey-path ${BLOCK_PRODUCER_KEY} --config-directory $MINA_CONFIG_DIR
mina accounts import --privkey-path ${SNARK_PRODUCER_KEY} --config-directory $MINA_CONFIG_DIR

# Postgres
echo "========================= INITIALIZING POSTGRESQL ==========================="
# Cluster ops require root in the toolchain runner. The previous mina-rosetta
# docker image ran the script as root so sudo wasn't necessary.
sudo pg_ctlcluster ${POSTGRES_VERSION} main start || true
sudo pg_dropcluster --stop ${POSTGRES_VERSION} main || true
sudo mkdir -p ${POSTGRES_DATA_DIR}
sudo chown postgres:postgres ${POSTGRES_DATA_DIR}
# Prefer the deb-installed postgres cluster config; fall back to the in-repo
# copy when running from bare binaries (no mina-rosetta deb present).
POSTGRES_CLUSTER_CONF=${POSTGRES_CLUSTER_CONF:=/etc/mina/rosetta/scripts/postgresql.conf}
if [ ! -f "$POSTGRES_CLUSTER_CONF" ]; then
  POSTGRES_CLUSTER_CONF=./src/app/rosetta/scripts/postgresql.conf
fi
sudo pg_createcluster --start -d ${POSTGRES_DATA_DIR} --createclusterconf "${POSTGRES_CLUSTER_CONF}" ${POSTGRES_VERSION} main
sudo -u postgres psql --command "CREATE USER ${POSTGRES_USERNAME} WITH SUPERUSER PASSWORD '${POSTGRES_USERNAME}';"
sudo -u postgres createdb -O ${POSTGRES_USERNAME} ${POSTGRES_DBNAME}
psql -f "${MINA_ARCHIVE_SQL_SCHEMA_PATH}" "${PG_CONN}"

# --- Indexer smoke test ---
# Used to live in its own RunWithPostgres step against a separate postgres
# docker container. Now run inline against a temporary database loaded from
# the sample archive dump shipped in src/test/archive/sample_db.
echo "========================= ROSETTA INDEXER SMOKE TEST ==========================="
INDEXER_DBNAME="indexer_archive"
INDEXER_PG_CONN="postgres://${POSTGRES_USERNAME}:${POSTGRES_USERNAME}@127.0.0.1:5432/${INDEXER_DBNAME}"
sudo -u postgres createdb -O "${POSTGRES_USERNAME}" "${INDEXER_DBNAME}"
psql -f ./src/test/archive/sample_db/archive_db.sql "${INDEXER_PG_CONN}"
mina-rosetta-indexer-test --archive_uri "${INDEXER_PG_CONN}"
sudo -u postgres dropdb "${INDEXER_DBNAME}"

# /search/transactions on hand-built archives; it creates and drops its own
# databases on this server
echo "========================= ROSETTA SEARCH TESTS ==========================="
MINA_TEST_POSTGRES="postgres://${POSTGRES_USERNAME}:${POSTGRES_USERNAME}@127.0.0.1:5432" \
  mina-rosetta-search-test test search_transactions

echo "=========================== NEGATIVE TEST: healthcheck against not-yet-running Rosetta ==========================="
# Sanity check: before Rosetta is up, `rosetta-healthcheck ready` must
# fail cleanly.  Catches regressions in error formatting and exit codes
# (e.g. raw OCaml [Unix_error] leaking through to stderr on ECONNREFUSED).
set +e
NEGATIVE_OUTPUT=$(rosetta-healthcheck ready \
  --rosetta-uri "http://127.0.0.1:${MINA_ROSETTA_ONLINE_PORT}" \
  --json 2>&1)
NEGATIVE_EXIT=$?
set -e
if [ "$NEGATIVE_EXIT" -eq 0 ]; then
  echo "ERROR: healthcheck reported READY before Rosetta was started" >&2
  echo "Output: $NEGATIVE_OUTPUT" >&2
  exit 1
fi
if echo "$NEGATIVE_OUTPUT" | grep -q "Unix_error\|Unix\.\|Core\.Unix"; then
  echo "ERROR: healthcheck leaked raw OCaml exception syntax" >&2
  echo "Output: $NEGATIVE_OUTPUT" >&2
  exit 1
fi
echo "   ✅  healthcheck correctly reported not-ready with a clean error"

# Mina Rosetta
echo "=========================== STARTING ROSETTA API ONLINE AND OFFLINE INSTANCES ==========================="
ports=("$MINA_ROSETTA_ONLINE_PORT" "$MINA_ROSETTA_OFFLINE_PORT")
for port in "${ports[@]}"; do
  mina-rosetta \
    --archive-uri "${PG_CONN}" \
    --graphql-uri http://127.0.0.1:${MINA_GRAPHQL_PORT}/graphql \
    --log-level ${LOG_LEVEL} \
    --port ${port} &
  # Wait for the HTTP listener to bind.  We intentionally do NOT probe a
  # functional Rosetta endpoint here: at this point the Mina daemon isn't
  # running yet, and any Rosetta route that calls the daemon (e.g.
  # /network/list) would fail for the full timeout.  Functional readiness
  # is exercised later by `rosetta-cli configuration:validate` and the
  # subsequent sweeps, once the daemon is up.
  echo "Waiting for Rosetta on port ${port} to bind..."
  for i in $(seq 1 60); do
    # ":" opens the connection and closes it; "echo" would also write a
    # newline, which Rosetta logs as a malformed request line on every
    # attempt.
    if (: > "/dev/tcp/127.0.0.1/${port}") 2>/dev/null; then
      echo "Rosetta on port ${port} is listening"
      break
    fi
    if [ "$i" -eq 60 ]; then
      echo "ERROR: Rosetta on port ${port} did not bind within 60s"
      exit 1
    fi
    sleep 1
  done
done

# Mina Archive
echo "========================= STARTING ARCHIVE NODE on PORT ${MINA_ARCHIVE_PORT} ==========================="
mina-archive run \
  --config-file ${MINA_CONFIG_FILE} \
  --log-level ${LOG_LEVEL} \
  --postgres-uri "${PG_CONN}" \
  --server-port ${MINA_ARCHIVE_PORT} &
sleep 5

# Daemon
echo "========================= STARTING DAEMON connected to ${MINA_NETWORK} ==========================="
mina daemon \
  --archive-address 127.0.0.1:${MINA_ARCHIVE_PORT} \
  --block-producer-pubkey "$BLOCK_PRODUCER_PUB_KEY" \
  --config-directory ${MINA_CONFIG_DIR} \
  --config-file ${MINA_CONFIG_FILE} \
  --libp2p-keypair ${MINA_LIBP2P_KEYPAIR_PATH} \
  --log-level ${LOG_LEVEL} \
  --proof-level none \
  --rest-port ${MINA_GRAPHQL_PORT} \
  --run-snark-worker "$SNARK_PRODUCER_PK" \
  --seed \
  --demo-mode \
  > daemon-stdout.log 2> daemon-stderr.log &

DAEMON_PID=$!
echo "Daemon started with PID: ${DAEMON_PID}"

echo "========================= WAITING FOR THE DAEMON TO SYNC ==========================="
daemon_status="Pending"
retries_left=20
until [ $daemon_status == "Synced" ]; do
  [[ $retries_left -eq 0 ]] && echo "Unable to Sync the Daemon" && exit 1 || ((retries_left--))
  sleep 15
  daemon_status=$(mina client status --json | jq -r .sync_status 2>/dev/null || echo "Pending")
  echo "Daemon Status: ${daemon_status}"
done

send_zkapp_txn() {
  local GRAPHQL_REQUEST="$1"
  local ESCAPED_GRAPHQL_REQUEST="${GRAPHQL_REQUEST//\"/\\\"}"
  local ENDPOINT="http://127.0.0.1:${MINA_GRAPHQL_PORT}/graphql"

  curl -X POST \
    -H "Content-Type: application/json" \
    --data "{\"query\":\"$ESCAPED_GRAPHQL_REQUEST\"}" \
    "$ENDPOINT"
}

echo "========================= ZKAPP ACCOUNT SETTING UP ==========================="
ZKAPP_TXN_QUERY=$(mina-zkapp-test-transaction create-zkapp-account --fee-payer-key ${ZKAPP_FEE_PAYER_KEY} --nonce 0 --sender-key ${ZKAPP_SENDER_KEY} --sender-nonce 0 --receiver-amount 1000 --zkapp-account-key ${ZKAPP_ACCOUNT_KEY} --fee 5 | sed 1,7d)
send_zkapp_txn "${ZKAPP_TXN_QUERY}"

# Unlock Genesis Accounts
echo "==================== UNLOCKING GENESIS ACCOUNTS ======================"
mina accounts unlock --public-key $BLOCK_PRODUCER_PUB_KEY
mina accounts unlock --public-key $SNARK_PRODUCER_PK

# Start sending value transfer transactions
send_value_transfer_txns() {
  mina client send-payment -rest-server http://127.0.0.1:${MINA_GRAPHQL_PORT}/graphql -amount 1 -nonce 0 -receiver $BLOCK_PRODUCER_PUB_KEY -sender $BLOCK_PRODUCER_PUB_KEY
  while true; do
    sleep $TRANSACTION_FREQUENCY
    mina client send-payment -rest-server http://127.0.0.1:${MINA_GRAPHQL_PORT}/graphql -amount 1 -receiver $BLOCK_PRODUCER_PUB_KEY -sender $BLOCK_PRODUCER_PUB_KEY
  done
}
send_value_transfer_txns &
TXN_SENDER_PIDS+=("$!")

# Start sending zkapp transactions
ZKAPP_FEE_PAYER_NONCE=1
ZKAPP_SENDER_NONCE=1
ZKAPP_STATE=0
send_zkapp_transactions() {
  while true; do
    ZKAPP_TXN_QUERY=$(mina-zkapp-test-transaction transfer-funds-one-receiver --fee-payer-key ${ZKAPP_FEE_PAYER_KEY} --nonce ${ZKAPP_FEE_PAYER_NONCE} --sender-key ${ZKAPP_SENDER_KEY} --sender-nonce ${ZKAPP_SENDER_NONCE} --receiver-amount 1 --fee 5 --receiver ${ZKAPP_ACCOUNT_PUB_KEY} | sed 1,5d)
    send_zkapp_txn "${ZKAPP_TXN_QUERY}"
    let ZKAPP_FEE_PAYER_NONCE++
    let ZKAPP_SENDER_NONCE++

    ZKAPP_TXN_QUERY=$(mina-zkapp-test-transaction update-state --fee-payer-key ${ZKAPP_FEE_PAYER_KEY} --nonce ${ZKAPP_FEE_PAYER_NONCE} --zkapp-account-key ${ZKAPP_SENDER_KEY} --zkapp-state ${ZKAPP_STATE} --fee 5 | sed 1,5d)
    send_zkapp_txn "${ZKAPP_TXN_QUERY}"
    let ZKAPP_FEE_PAYER_NONCE++
    let ZKAPP_STATE++
  done
}

# There is no point to generate transaction just for minimal mode
send_zkapp_transactions &
TXN_SENDER_PIDS+=("$!")

next_block_time=$(mina client status --json | jq '.next_block_production.timing[1].time' | tr -d '"') curr_time=$(date +%s%N | cut -b1-13)
sleep_time=$((($next_block_time - $curr_time) / 1000))
echo "Sleeping for ${sleep_time}s until next block is created..."
sleep ${sleep_time}

# Mina Rosetta Checks (spec construction data perf)
echo "============ ROSETTA CLI: VALIDATE CONF FILE ${ROSETTA_CONFIGURATION_FILE} =============="
rosetta-cli configuration:validate ${ROSETTA_CONFIGURATION_FILE}

echo "========================= ROSETTA CLI: CHECK:SPEC ==========================="
rosetta-cli check:spec --all --configuration-file ${ROSETTA_CONFIGURATION_FILE}

echo "========================= ROSETTA CLI: CHECK:CONSTRUCTION ==========================="
rosetta-cli check:construction --configuration-file ${ROSETTA_CONFIGURATION_FILE}

# shellcheck source=buildkite/scripts/tests/rosetta/offline-signer-smoke.sh
source "$(dirname "$0")/offline-signer-smoke.sh"

echo "========================= OFFLINE SIGNER SMOKE TEST ==========================="
offline_signer_smoke_test

# wait until block height 11 is reached before starting check:data
# so it gives enough time to vest the time-vesting accounts
current_block_height=$(mina client status --json | jq -r '.blockchain_length')
while [[ ${current_block_height} -lt 11 ]]; do
  current_block_height=$(mina client status --json | jq -r '.blockchain_length')
  echo "Waiting for block height 11 to be reached..."
  echo "Current block height is: ${current_block_height}"
  sleep 30
done

echo "========================= ROSETTA CLI: CHECK:DATA ==========================="
rosetta-cli check:data --configuration-file ${ROSETTA_CONFIGURATION_FILE}

echo "========================= ROSETTA CLI: CHECK:PERF ==========================="
echo "rosetta-cli check:perf" # Will run this command when tests are fully implemented

echo "========================= ROSETTA MEMORY GATE ==========================="
# Last, so that every other test above has already passed or failed on its
# own. A failure here exits with MEMORY_GATE_EXIT_STATUS, which the job
# soft-fails on (see buildkite/scripts/bench/memory-gate.sh).
MEMORY_GATE_EXIT_STATUS=42
if ! MINA_TEST_POSTGRES="postgres://${POSTGRES_USERNAME}:${POSTGRES_USERNAME}@127.0.0.1:5432" \
  mina-rosetta-search-test test memory; then
  echo "MEMORY GATE FAILED: rosetta-search-prepared-statements"
  exit "${MEMORY_GATE_EXIT_STATUS}"
fi

# EXIT trap calls collect_logs; no need to invoke it explicitly here.
