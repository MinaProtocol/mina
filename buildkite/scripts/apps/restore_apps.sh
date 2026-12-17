#!/bin/bash

# Restore a list of freshly-built binaries from the apps cache, for tests that
# run from bare binaries only. Unlike debian/restore-or-install.sh there is no
# fallback to installing debian packages: a test must not quietly pick up a
# packaged build, and a cache miss is an error.
#
# Usage: restore_apps.sh [<exe>:<install-as>[,<exe>:<install-as>...]]
#   The list defaults to $APPS_BARE_BINARIES, in the same form that
#   restore-or-install.sh takes, e.g.
#   "mina.exe:mina,rosetta.exe:mina-rosetta,libp2p_helper:libp2p_helper".
#
# In Buildkite each binary is restored by restore_app.sh, which also derives
# the cache variant from MINA_DEB_CODENAME / APPS_BUILD_FLAG / APPS_ARCH.
# Outside Buildkite (a local run) nothing is restored: each <install-as> must
# already be on PATH, e.g. built with dune and copied there.

set -eo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

LIST="${1:-${APPS_BARE_BINARIES:-}}"

if [[ -z "$LIST" ]]; then
  echo "Usage: $0 <exe>:<install-as>[,...]  (or set APPS_BARE_BINARIES)" >&2
  exit 1
fi

IFS=',' read -ra pairs <<< "$LIST"
for pair in "${pairs[@]}"; do
  exe="${pair%%:*}"
  install_as="${pair##*:}"
  if [[ -z "$exe" || -z "$install_as" || "$exe" == "$pair" ]]; then
    echo "restore_apps: malformed entry '$pair'" >&2
    exit 1
  fi
  if [[ -v BUILDKITE_BUILD_ID ]]; then
    "${SCRIPT_DIR}/restore_app.sh" "$exe" "$install_as"
  elif ! command -v "$install_as" >/dev/null 2>&1; then
    echo "restore_apps: not in Buildkite and ${install_as} is not on PATH" >&2
    exit 1
  fi
done

echo "restore_apps: binaries ready: [${LIST}]" >&2
