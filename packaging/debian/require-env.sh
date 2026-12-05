#!/usr/bin/env bash
# Fails if one of the named environment variables is not set, or is empty.
#
# Usage: require-env.sh <NAME> ...
#
# A package rule runs it first when it puts the value of a variable in a file
# name or in a control field, so a variable that is not set stops the build.

set -euo pipefail

missing=()
for name in "$@"; do
  if [[ -z "${!name:-}" ]]; then
    missing+=("$name")
  fi
done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "require-env: not set: ${missing[*]}" >&2
  exit 1
fi
