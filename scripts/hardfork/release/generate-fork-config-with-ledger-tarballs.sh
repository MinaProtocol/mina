#!/usr/bin/env bash

set -ex -o pipefail

usage() {
  echo "Usage: $0 --network NETWORK_NAME --config-url CONFIG_JSON_GZ_URL --runtime-ledger RUNTIME_GENESIS_LEDGER --source-format SOURCE_FORMAT --logproc LOGPROC --output-dir OUTPUT_DIR"
  echo ""
  echo "Generates hardfork ledger tarballs and runtime config for the specified network."
  echo ""
  echo "Options:"
  echo "  --network NETWORK_NAME                 Name of the network (e.g., mainnet, testnet, devnet)"
  echo "  --config-url CONFIG_JSON_GZ_URL        URL to download the network configuration JSON file (gzipped)"
  echo "  --runtime-ledger RUNTIME_GENESIS_LEDGER   Path to the runtime genesis ledger generator executable"
  echo "  --source-format SOURCE_FORMAT          Account format of the downloaded config: mesa, or current for the format of the generator executable"
  echo "  --logproc LOGPROC                      Command to process log output (e.g., cat, grep)"
  echo "  --output-dir OUTPUT_DIR                Directory to output the generated ledger tarballs. WARNING: will be cleared if it exists."
}

NETWORK_NAME=""
CONFIG_JSON_GZ_URL=""
RUNTIME_GENESIS_LEDGER=""
SOURCE_FORMAT=""
LOGPROC="cat"
OUTPUT_DIR="hardfork_ledgers"

TMP=$(mktemp -d)

while [[ $# -gt 0 ]]; do
  case $1 in
    --network)
      NETWORK_NAME="$2"
      shift 2
      ;;
    --config-url)
      CONFIG_JSON_GZ_URL="$2"
      shift 2
      ;;
    --runtime-ledger)
      RUNTIME_GENESIS_LEDGER="$2"
      shift 2
      ;;
    --source-format)
      SOURCE_FORMAT="$2"
      shift 2
      ;;
    --logproc)
      LOGPROC="$2"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage
      exit 1
      ;;
  esac
done


if [[ -z "$NETWORK_NAME" ]]; then
  echo "[ERROR] --network argument is required."
  usage
  exit 1
fi

if [[ -z "$CONFIG_JSON_GZ_URL" ]]; then
  echo "[ERROR] --config-url argument is required."
  usage
  exit 1
fi

if [[ -z "$RUNTIME_GENESIS_LEDGER" ]]; then
  echo "[ERROR] --runtime-ledger argument is required."
  usage
  exit 1
fi

# The account format of the config selects how the generator reads it. There
# is no default: a wrong choice either fails on correct data or skips the check
# of the source ledger hashes.
case "$SOURCE_FORMAT" in
  mesa)
    SOURCE_FLAG="--from-mesa"
    ;;
  current)
    SOURCE_FLAG="--identity-conversion"
    ;;
  "")
    echo "[ERROR] --source-format argument is required."
    usage
    exit 1
    ;;
  *)
    echo "[ERROR] --source-format must be mesa or current, got: $SOURCE_FORMAT"
    usage
    exit 1
    ;;
esac

# Info log
echo "[INFO] Network: $NETWORK_NAME"
echo "[INFO] Config URL: $CONFIG_JSON_GZ_URL"
echo "[INFO] Runtime Genesis Ledger: $RUNTIME_GENESIS_LEDGER"
echo "[INFO] Source format: $SOURCE_FORMAT ($SOURCE_FLAG)"
echo "[INFO] Log Processor: $LOGPROC"

# Clean up any existing config files
echo "--- Clean up any existing config files"
rm -f config.json config.json.gz hashes.json new_config.json
rm -rf "$OUTPUT_DIR"

# Check that the network is a known one.
FORKING_FROM_CONFIG_JSON="genesis_ledgers/${NETWORK_NAME}.json"
if [ ! -f "${FORKING_FROM_CONFIG_JSON}" ]; then
  echo "[ERROR] ${NETWORK_NAME} is not a known network name; check for existing network configs in 'genesis_ledgers/'"
  exit 1
fi

echo "--- Download and extract previous network config"
curl -sL "$CONFIG_JSON_GZ_URL" | gunzip > "$TMP/config.json"


echo "--- Generate hardfork ledger tarballs"
mkdir "$OUTPUT_DIR"

# --source-format selects the source flag. The slot duration does not change,
# so with either flag the timing of each account stays as it is. Without a
# source flag the tool applies the Berkeley -> Mesa slot_reduction_update, which
# doubles the vesting period of every account still vesting at the fork slot.
#
# mesa (--from-mesa): the fork is from Mesa to this branch's account format,
# which has no zkapp_version. --identity-conversion is wrong here: it requires
# the accounts to hash to the config's ledger hashes, and this binary hashes
# accounts in its own format, not in the Mesa format. Thus the packaged ledger
# hashes are not those of the fork block. The Mesa tool checks the source
# hashes: the reference tarballs step runs it on the same dump, and the config
# check compares its hashes with the fork block.
#
# current (--identity-conversion): the config is in this binary's account
# format, so the tool checks that the accounts hash to the config's ledger
# hashes.
#
# Both flags ignore --prefork-genesis-config, so none is passed. The config is
# passed as downloaded: token symbols and zkApp URIs are arbitrary bytes, so the
# file must stay byte for byte.
"$RUNTIME_GENESIS_LEDGER" "$SOURCE_FLAG" --pad-app-state --config-file "$TMP/config.json" --genesis-dir "$OUTPUT_DIR"/ --hash-output-file hashes.json | tee runtime_genesis_ledger.log | $LOGPROC

# create_runtime_config.sh takes network_id and peer_list_url from it.
export FORKING_FROM_CONFIG_JSON

echo "--- Create hardfork config"
FORK_CONFIG_JSON="$TMP/config.json" LEDGER_HASHES_JSON=hashes.json scripts/hardfork/create_runtime_config.sh > new_config.json

echo "--- New genesis config"
cat new_config.json

echo "--- Ledger tarballs generated:"

ls -lh "$OUTPUT_DIR"/
