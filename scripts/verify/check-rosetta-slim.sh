#!/usr/bin/env bash
# Verification checks for the mina-rosetta-slim image: the Rosetta server and
# its tools only, without the daemon or the archive node.
set -euo pipefail

echo "Verifying mina-rosetta-slim..."
mina-rosetta --version
mina-rosetta --help
for tool in rosetta-client rosetta-healthcheck mina-ocaml-signer; do
  command -v "$tool"
done
