#!/usr/bin/env bash

set -euo pipefail
TOTAL_BLOCKS=${TOTAL_BLOCKS:-25}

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

PROOF_LEVEL=${PROOF_LEVEL:-full}
ARCHIVE_SERVER_PORT=${ARCHIVE_SERVER_PORT:-3086}

# First ports of the network's nodes. Shift these to run alongside another
# local network.
SEED_START_PORT=${SEED_START_PORT:-3000}
WHALE_START_PORT=${WHALE_START_PORT:-4000}
FISH_START_PORT=${FISH_START_PORT:-5000}
NODE_START_PORT=${NODE_START_PORT:-6000}
SNARK_COORDINATOR_PORT=${SNARK_COORDINATOR_PORT:-7000}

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
     src/app/logproc/logproc.exe

# start mina-local-network
./scripts/mina-local-network/mina-local-network.sh --profile "${PROFILE}" \
    --root "${NETWORK_ROOT}" \
    --config reset \
    --seed "spawn:${SEED_START_PORT}" \
    --whale-start-port "${WHALE_START_PORT}" \
    --fish-start-port "${FISH_START_PORT}" \
    --node-start-port "${NODE_START_PORT}" \
    --snark-coordinator-start-port "${SNARK_COORDINATOR_PORT}" \
    --proof-level "${PROOF_LEVEL}" \
    --archive-server-port "${ARCHIVE_SERVER_PORT}" \
    -ph "${PG_HOST}" \
    -pp "${PG_PORT}" \
    -pu "${PG_USER}" \
    -pd "${PG_DB}" \
    -ppw "${PG_PW}" \
    --transaction-interval 1 \
    --override-slot-time 30000 \
    -zt \
    -vt \
    -lp &
NETWORK_PID=$!

stop_network() {
  kill "${NETWORK_PID}" 2>/dev/null || true
}

trap stop_network EXIT

# stop mina-local-network once enough blocks have been produced
while true; do
  sleep 10s
  # psql outputs "    " until there are blocks in the db, the +0 defaults that to 0
  BLOCKS="$((
    $(PGPASSWORD="${PG_PW}" \
      psql -U "$PG_USER" -h "$PG_HOST" -p "$PG_PORT" "$PG_DB" \
      -t \
      -c "select MAX(height) from blocks" 2>/dev/null) + 0
  ))"
  echo "Generated ${BLOCKS}/${TOTAL_BLOCKS} blocks"
  if [ "${BLOCKS}" -ge "${TOTAL_BLOCKS}" ] ; then
    stop_network
    wait "${NETWORK_PID}" || true
    break
  fi
done

# Stop the processes the network leaves behind, such as the archive node,
# which would otherwise keep the database in use
pkill -f -- "--config-file ${NETWORK_ROOT}/daemon.json" || true
pkill -f -- "--root ${NETWORK_ROOT}" || true
sleep 5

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
