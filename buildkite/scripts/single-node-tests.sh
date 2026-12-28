#!/bin/bash

set -eo pipefail

git config --global --add safe.directory /workdir

source buildkite/scripts/export-git-env-vars.sh

# mina-command-line-tests spins up a real lightnet daemon but generates its own
# random genesis/config, so it needs only binaries. Restore them from the apps
# cache, each from the build variant that produced it:
#   - mina (daemon) + libp2p_helper  <- the generic devnet build (devnet-devnet).
#     The apps build only compiles one profile; the lightnet behaviour is selected
#     at runtime via MINA_PROFILE=lightnet (set below), which node_config_profiled
#     resolves at startup -- there is no separate lightnet binary in the cache.
#   - mina-command-line-tests (the driver) + mina-node-status-mock-server (a
#     subprocess the suite spawns)  <- the instrumented build
#     (devnet-devnet-instrumented), so bisect_ppx coverage still works.
# The daemon finds the helper as coda-libp2p_helper on PATH.
./buildkite/scripts/apps/restore_binary.sh
./buildkite/scripts/apps/restore_app.sh libp2p_helper coda-libp2p_helper
APPS_BUILD_FLAG=instrumented ./buildkite/scripts/apps/restore_app.sh command_line_tests.exe mina-command-line-tests
APPS_BUILD_FLAG=instrumented ./buildkite/scripts/apps/restore_app.sh node_status_mock_server.exe mina-node-status-mock-server

export MINA_LIBP2P_PASS="naughty blue worm"
export MINA_PRIVKEY_PASS="naughty blue worm"

export MINA_PROFILE=lightnet

mina-command-line-tests test -v
