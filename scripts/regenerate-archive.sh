#!/usr/bin/env bash

set -euo pipefail
# Give up if the chain reaches this height without meeting the conditions
# below
TOTAL_BLOCKS=${TOTAL_BLOCKS:-25}
# The chain is cut at the first block by which it holds this many user
# commands, as the Rosetta indexer test pages through up to 70 of them, and
# some snark work paid by fee transfers
MIN_USER_COMMANDS=${MIN_USER_COMMANDS:-70}

# PostgreSQL configuration
PG_USER=${PG_USER:-postgres}
export PG_PW=${PG_PW:-postgres}
PG_DB=${PG_DB:-archive}
PG_HOST=${PG_HOST:-localhost}
PG_PORT=${PG_PORT:-5432}
PG_URI="postgresql://${PG_USER}:${PG_PW}@${PG_HOST}:${PG_PORT}/${PG_DB}"

# Node profile for every mina binary this script runs.
PROFILE=devnet

# Where the local network keeps its keys, config and logs. This folder is
# deleted and recreated.
NETWORK_ROOT=${NETWORK_ROOT:-${HOME}/.mina-network}

PROOF_LEVEL=${PROOF_LEVEL:-check}
ARCHIVE_SERVER_PORT=${ARCHIVE_SERVER_PORT:-3086}

# First ports of the network's nodes. Shift these to run alongside another
# local network.
SEED_START_PORT=${SEED_START_PORT:-3000}
WHALE_START_PORT=${WHALE_START_PORT:-4000}
FISH_START_PORT=${FISH_START_PORT:-5000}
NODE_START_PORT=${NODE_START_PORT:-6000}
SNARK_COORDINATOR_PORT=${SNARK_COORDINATOR_PORT:-7000}

# The transactions to include: payments, and rounds of one zkApp transfer and
# one zkApp state update. They are signed and proved before the network
# starts, then submitted one every SUBMIT_INTERVAL seconds.
NUM_PAYMENTS=${NUM_PAYMENTS:-80}
NUM_ZKAPP_ROUNDS=${NUM_ZKAPP_ROUNDS:-20}
SUBMIT_INTERVAL=${SUBMIT_INTERVAL:-0.2}

# go to root of mina repo
cd "$(dirname -- "${BASH_SOURCE[0]}")"/..

# Prepare the database
PGPASSWORD="${PG_PW}" dropdb \
          -U "${PG_USER}" \
          -h "${PG_HOST}" \
          -p "${PG_PORT}" \
          "${PG_DB}" || true # fails when db doesn't exist which is fine
PGPASSWORD="${PG_PW}" createdb \
          -U "${PG_USER}" \
          -h "${PG_HOST}" \
          -p "${PG_PORT}" "${PG_DB}"
PGPASSWORD="${PG_PW}" psql \
          -U "${PG_USER}" \
          -h "${PG_HOST}" \
          -p "${PG_PORT}" \
          "${PG_DB}" < ./src/app/archive/create_schema.sql
dune build \
     src/app/cli/src/mina.exe \
     src/app/archive/archive.exe \
     src/app/zkapp_test_transaction/zkapp_test_transaction.exe \
     src/app/batch_txn_tool/batch_txn_tool.exe \
     src/test/archive/precomputed_genesis_block/precomputed_genesis_block.exe \
     src/app/logproc/logproc.exe

NETWORK_ARGS=(
    --profile "${PROFILE}"
    --root "${NETWORK_ROOT}"
    --seed "spawn:${SEED_START_PORT}"
    --whale-start-port "${WHALE_START_PORT}"
    --fish-start-port "${FISH_START_PORT}"
    --node-start-port "${NODE_START_PORT}"
    --snark-coordinator-start-port "${SNARK_COORDINATOR_PORT}"
    --proof-level "${PROOF_LEVEL}"
    --archive-server-port "${ARCHIVE_SERVER_PORT}"
    -ph "${PG_HOST}"
    -pp "${PG_PORT}"
    -pu "${PG_USER}"
    -pd "${PG_DB}"
    -ppw "${PG_PW}"
    --override-slot-time 15000
)

# Write the network's keys and config, without starting it
./scripts/mina-local-network/mina-local-network.sh "${NETWORK_ARGS[@]}" \
    --config reset \
    --config-only \
    -zt

# A small scan state, so that blocks need snark work, and pay its fees,
# after the first hundred or so transactions
jq '.proof.transaction_capacity = {"2_to_the": 5} | .proof.work_delay = 2' \
    "${NETWORK_ROOT}/daemon.json" > "${NETWORK_ROOT}/daemon.json.tmp"
mv "${NETWORK_ROOT}/daemon.json.tmp" "${NETWORK_ROOT}/daemon.json"

echo "Generating transactions"
# The password mina-local-network.sh gives every key it generates
export MINA_PRIVKEY_PASS='naughty blue worm'
export MINA_PROFILE="${PROFILE}"
TXNS_DIR="${NETWORK_ROOT}/transactions"
mkdir -p "${TXNS_DIR}"
ZKAPP_EXE=./_build/default/src/app/zkapp_test_transaction/zkapp_test_transaction.exe
ZKAPP_FEE_PAYER_KEY="${NETWORK_ROOT}/offline_whale_keys/offline_whale_account_0"
ZKAPP_SENDER_KEY="${NETWORK_ROOT}/offline_whale_keys/offline_whale_account_1"
ZKAPP_ACCOUNT_KEY="${NETWORK_ROOT}/zkapp_keys/zkapp_account"

./_build/default/src/app/batch_txn_tool/batch_txn_tool.exe sign-payments \
    --sender-sk-path "${NETWORK_ROOT}/offline_fish_keys/offline_fish_account_0" \
    --receiver "$(cat "${NETWORK_ROOT}/online_fish_keys/online_fish_account_0.pub")" \
    --first-nonce 0 \
    --count "${NUM_PAYMENTS}" \
    --amount 1 \
    --fee 0.25 \
    > "${TXNS_DIR}/payments.jsonl"

# Print a zkapp_test_transaction mutation as a GraphQL request body
zkapp_request() {
  "${ZKAPP_EXE}" "$@" | sed -n '/^mutation/,$p' | jq -Rsc '{query: .}'
}

zkapp_request create-zkapp-account \
    --fee-payer-key "${ZKAPP_FEE_PAYER_KEY}" --nonce 0 \
    --sender-key "${ZKAPP_SENDER_KEY}" --sender-nonce 0 \
    --receiver-amount 1000 \
    --zkapp-account-key "${ZKAPP_ACCOUNT_KEY}" \
    --fee 5 \
    > "${TXNS_DIR}/zkapp_account.json"

# Each round's commands have their own nonces, so rounds are independent
zkapp_round() {
  local round=$1
  {
    zkapp_request transfer-funds-one-receiver \
        --fee-payer-key "${ZKAPP_FEE_PAYER_KEY}" --nonce $((1 + 2 * round)) \
        --sender-key "${ZKAPP_SENDER_KEY}" --sender-nonce $((1 + round)) \
        --receiver-amount 1 \
        --receiver "$(cat "${ZKAPP_ACCOUNT_KEY}.pub")" \
        --fee 5
    zkapp_request update-state \
        --fee-payer-key "${ZKAPP_FEE_PAYER_KEY}" --nonce $((2 + 2 * round)) \
        --zkapp-account-key "${ZKAPP_ACCOUNT_KEY}" \
        --zkapp-state "${round}" \
        --fee 5
  } > "${TXNS_DIR}/zkapp_round_${round}.jsonl"
}
export -f zkapp_request zkapp_round
export ZKAPP_EXE ZKAPP_FEE_PAYER_KEY ZKAPP_SENDER_KEY ZKAPP_ACCOUNT_KEY TXNS_DIR
seq 0 $((NUM_ZKAPP_ROUNDS - 1)) | xargs -P "$(nproc)" -I{} bash -c 'zkapp_round {}'

# Interleave the payments with the zkApp rounds
: > "${TXNS_DIR}/transactions.jsonl"
for ((i = 0; i < NUM_PAYMENTS || i < NUM_ZKAPP_ROUNDS; i++)); do
  if (( i < NUM_PAYMENTS )); then
    sed -n "$((i + 1))p" "${TXNS_DIR}/payments.jsonl" >> "${TXNS_DIR}/transactions.jsonl"
  fi
  if (( i < NUM_ZKAPP_ROUNDS )); then
    cat "${TXNS_DIR}/zkapp_round_${i}.jsonl" >> "${TXNS_DIR}/transactions.jsonl"
  fi
done

# Start the network from the same keys and config, with a fresh genesis
# timestamp
./scripts/mina-local-network/mina-local-network.sh "${NETWORK_ARGS[@]}" \
    --config inherit \
    -u delay_sec:30 \
    -lp &
NETWORK_PID=$!

GRAPHQL_URI="http://127.0.0.1:$((WHALE_START_PORT + 1))/graphql"

graphql() {
  curl -s -H 'Content-Type: application/json' --data-binary @- "${GRAPHQL_URI}"
}

archived_zkapp_commands() {
  PGPASSWORD="${PG_PW}" \
    psql -U "$PG_USER" -h "$PG_HOST" -p "$PG_PORT" "$PG_DB" -t -A \
    -c "select count(*) from blocks_zkapp_commands" 2>/dev/null || echo 0
}

submit_transactions() {
  until echo '{"query": "{ syncStatus }"}' | graphql | grep -q SYNCED; do
    sleep 5
  done
  echo "Creating the zkApp account"
  graphql < "${TXNS_DIR}/zkapp_account.json"
  echo
  # The zkApp commands need the account to exist when they are submitted
  until [ "$(archived_zkapp_commands)" -ge 1 ]; do
    sleep 5
  done
  echo "Submitting $(wc -l < "${TXNS_DIR}/transactions.jsonl") transactions"
  local failed=0
  while IFS= read -r request; do
    response=$(echo "${request}" | graphql)
    if [ -z "${response}" ] || [[ "${response}" == *'"errors"'* ]]; then
      failed=$((failed + 1))
      echo "Failed to submit a transaction: ${response}"
    fi
    sleep "${SUBMIT_INTERVAL}"
  done < "${TXNS_DIR}/transactions.jsonl"
  echo "Submitted the transactions, ${failed} failed"
}

submit_transactions &
SUBMIT_PID=$!

stop_network() {
  kill "${SUBMIT_PID}" 2>/dev/null || true
  kill "${NETWORK_PID}" 2>/dev/null || true
}

trap stop_network EXIT

SNARK_FEE_RECEIVER=$(cat "${NETWORK_ROOT}/snark_coordinator_keys/snark_coordinator_account.pub")

psql_archive() {
  PGPASSWORD="${PG_PW}" \
    psql -U "$PG_USER" -h "$PG_HOST" -p "$PG_PORT" "$PG_DB" -v ON_ERROR_STOP=1 "$@"
}

# Print 'id|height|global slot' of the block at which to cut the chain ending
# at the highest block, or nothing if that chain doesn't meet the conditions
# yet
cut_block() {
  psql_archive -t -A <<EOF 2>/dev/null || true
WITH RECURSIVE chain AS (
  (SELECT id, parent_id, height, global_slot_since_genesis FROM blocks
   ORDER BY height DESC, global_slot_since_genesis DESC LIMIT 1)
  UNION ALL
  SELECT b.id, b.parent_id, b.height, b.global_slot_since_genesis
  FROM blocks b JOIN chain c ON b.id = c.parent_id
), totals AS (
  SELECT c.id, c.height, c.global_slot_since_genesis,
    SUM((SELECT COUNT(*) FROM blocks_user_commands bu WHERE bu.block_id = c.id))
      OVER (ORDER BY c.height) AS user_commands,
    SUM((SELECT COUNT(*) FROM blocks_internal_commands bi
         JOIN internal_commands ic ON ic.id = bi.internal_command_id
         JOIN public_keys pk ON pk.id = ic.receiver_id
         WHERE bi.block_id = c.id AND pk.value = '${SNARK_FEE_RECEIVER}'))
      OVER (ORDER BY c.height) AS snark_fees
  FROM chain c
)
SELECT id || '|' || height || '|' || global_slot_since_genesis FROM totals
WHERE user_commands >= ${MIN_USER_COMMANDS} AND snark_fees > 0
ORDER BY height LIMIT 1
EOF
}

# Stop the network once two blocks have been built on top of the cut
while true; do
  sleep 10s
  # psql outputs "    " until there are blocks in the db, the +0 defaults that to 0
  BLOCKS="$(( $(psql_archive -t -c "select MAX(height) from blocks" 2>/dev/null || true) + 0 ))"
  CUT=$(cut_block)
  echo "Generated ${BLOCKS} blocks, cut at: ${CUT:-not yet}"
  if [ -n "${CUT}" ] && [ "${BLOCKS}" -ge $(( $(echo "${CUT}" | cut -d'|' -f2) + 2 )) ]; then
    break
  fi
  if [ "${BLOCKS}" -ge "${TOTAL_BLOCKS}" ]; then
    echo "Reached ${TOTAL_BLOCKS} blocks without ${MIN_USER_COMMANDS} user commands and snark work"
    exit 1
  fi
done
stop_network
wait "${NETWORK_PID}" || true

# Stop the processes the network leaves behind, such as the archive node,
# which would otherwise keep the database in use
pkill -f -- "--config-file ${NETWORK_ROOT}/daemon.json" || true
pkill -f -- "--root ${NETWORK_ROOT}" || true
sleep 5

IFS='|' read -r CUT_ID CUT_HEIGHT CUT_SLOT <<< "$(cut_block)"
echo "Removing the blocks after block ${CUT_ID}, at height ${CUT_HEIGHT}"
psql_archive <<EOF
BEGIN;
CREATE TEMP TABLE removed AS SELECT id FROM blocks
  WHERE height > ${CUT_HEIGHT}
     OR global_slot_since_genesis > ${CUT_SLOT}
     OR (height = ${CUT_HEIGHT} AND id <> ${CUT_ID});
DELETE FROM blocks_user_commands WHERE block_id IN (SELECT id FROM removed);
DELETE FROM blocks_zkapp_commands WHERE block_id IN (SELECT id FROM removed);
DELETE FROM blocks_internal_commands WHERE block_id IN (SELECT id FROM removed);
DELETE FROM accounts_accessed WHERE block_id IN (SELECT id FROM removed);
DELETE FROM accounts_created WHERE block_id IN (SELECT id FROM removed);
DELETE FROM blocks WHERE id IN (SELECT id FROM removed);
DELETE FROM user_commands
  WHERE id NOT IN (SELECT user_command_id FROM blocks_user_commands);
DELETE FROM zkapp_commands
  WHERE id NOT IN (SELECT zkapp_command_id FROM blocks_zkapp_commands);
DELETE FROM internal_commands
  WHERE id NOT IN (SELECT internal_command_id FROM blocks_internal_commands);
COMMIT;
EOF

echo "Converting canonical blocks"
source ./src/test/archive/sample_db/convert_chain_to_canonical.sh "$PG_URI"

echo "Regenerating precomputed_blocks.tar.xz"
rm -rf precomputed_blocks || true
mkdir precomputed_blocks
find "${NETWORK_ROOT}" -name 'precomputed_blocks.log' -exec ./scripts/mina-local-network/split_precomputed_log.sh {} precomputed_blocks \;
rm ./src/test/archive/sample_db/precomputed_blocks.tar.xz || true
tar -C precomputed_blocks -cvf ./src/test/archive/sample_db/precomputed_blocks.tar.xz .
rm -rf precomputed_blocks

echo "Regenerating archive_db.sql"
PGPASSWORD="${PG_PW}" pg_dump \
          -U "${PG_USER}" \
          -h "${PG_HOST}" \
          -p "${PG_PORT}" \
          -d "${PG_DB}" > ./src/test/archive/sample_db/archive_db.sql


echo "Regenerating input file"
cp ./scripts/mina-local-network/annotated_ledger.json _tmp.json
echo '{ "genesis_ledger": { "accounts": '"$(cat _tmp.json | jq '.accounts')"', "num_accounts": '"$(cat _tmp.json | jq '.num_accounts')"' }}' \
  | jq -c > ./src/test/archive/sample_db/replayer_input_file.json
rm _tmp.json

echo "Regenerating genesis_ledger"
cat src/test/archive/sample_db/genesis.json | jq ".ledger=$(cat ${NETWORK_ROOT}/genesis_ledger.json | jq -c)"  > _tmp.json
#update genesis_state_timestamp to the one from daemon.json
jq --arg timestamp \
   "$(cat ${NETWORK_ROOT}/daemon.json | jq -r '.genesis.genesis_state_timestamp')" \
   '.genesis.genesis_state_timestamp = $timestamp' \
   _tmp.json > _tmp2.json && mv _tmp2.json _tmp.json

mv _tmp.json src/test/archive/sample_db/genesis.json

echo "Regenerating genesis_block.json"
./_build/default/src/test/archive/precomputed_genesis_block/precomputed_genesis_block.exe \
    --config-file "${NETWORK_ROOT}/daemon.json" \
    --output ./src/test/archive/sample_db/genesis_block.json

echo "Finished regenerate testing replay"

PGPASSWORD="${PG_PW}" dropdb \
          -U "${PG_USER}" \
          -h "${PG_HOST}" \
          -p "${PG_PORT}" \
          "${PG_DB}"
PGPASSWORD="${PG_PW}" createdb \
          -U "${PG_USER}" \
          -h "$PG_HOST" \
          -p "${PG_PORT}" \
          "${PG_DB}"
PGPASSWORD="${PG_PW}" psql \
          -U "${PG_USER}" \
          -h "${PG_HOST}" \
          -p "${PG_PORT}" \
          "${PG_DB}" < ./src/test/archive/sample_db/archive_db.sql
MINA_PROFILE="${PROFILE}" dune exec src/app/replayer/replayer.exe -- \
     --archive-uri "$PG_URI" \
     --input-file src/test/archive/sample_db/replayer_input_file.json \
     --log-level Trace \
     --log-json  | jq
