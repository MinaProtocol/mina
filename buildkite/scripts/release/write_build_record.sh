#!/bin/bash

# Writes a build record: what this CI job built, from which commit, in which
# build, with the sha256 of every artifact. The release ledger
# (MinaProtocol/mina-release-toolkit, release-ledger/) turns the records of a
# build into the release manifest it commits to on Mina, so whoever verifies a
# download learns the commit and build from the proven manifest instead of
# asking git or Buildkite.
#
# The record is written to the CI cache at
# build-record/<codename>[/<variant>]/<part>-<step key>.json and uploaded as a
# Buildkite artifact of this job.
#
# Usage: write_build_record.sh <part> <codename> [<variant>]
#
#   binaries   the executables of the apps build (the same set
#              apps/write_build_manifest_to_cache.sh lists), plus libp2p_helper
#   packaging  the .deb files in _build/

set -eo pipefail

PART=$1
CODENAME=$2
VARIANT=$3

if [[ -z "$PART" || -z "$CODENAME" ]]; then
  echo "Usage: $0 <binaries|packaging> <codename> [<variant>]" >&2
  exit 1
fi

case "$PART" in
  binaries)
    mapfile -t FILES < <(find _build/default -type f -name "*.exe" ! -name "*ppx.exe" | sort)
    HELPER="src/app/libp2p_helper/result/bin/libp2p_helper"
    [[ -f "$HELPER" ]] && FILES+=("$HELPER")
    ;;
  packaging)
    mapfile -t FILES < <(find _build -maxdepth 1 -type f -name "*.deb" | sort)
    ;;
  *)
    echo "Unknown part: $PART (expected binaries or packaging)" >&2
    exit 1
    ;;
esac

if [[ ${#FILES[@]} -eq 0 ]]; then
  echo "No ${PART} found to record" >&2
  exit 1
fi

STEP="${BUILDKITE_STEP_KEY:?BUILDKITE_STEP_KEY is not set}"
COMMIT=$(git rev-parse HEAD)

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
RECORD="${TMP_DIR}/${PART}-${STEP}.json"

# Artifacts are named by basename: a binary is installed and a deb is
# downloaded under that name, and both sets have unique basenames.
for file in "${FILES[@]}"; do
  sha256sum "$file" | awk -v name="$(basename "$file")" '{ printf "%s\t%s\n", name, $1 }'
done > "${TMP_DIR}/artifacts.tsv"

jq -n \
  --arg part "$PART" \
  --arg repository "${BUILDKITE_REPO:-https://github.com/MinaProtocol/mina}" \
  --arg commit "$COMMIT" \
  --arg branch "${BUILDKITE_BRANCH:-}" \
  --arg tag "${BUILDKITE_TAG:-}" \
  --arg pipeline "${BUILDKITE_PIPELINE_SLUG:-}" \
  --arg number "${BUILDKITE_BUILD_NUMBER:-}" \
  --arg url "${BUILDKITE_BUILD_URL:-}" \
  --arg step "$STEP" \
  --arg job "${BUILDKITE_JOB_ID:-}" \
  --arg codename "$CODENAME" \
  --arg variant "${VARIANT:-}" \
  --arg profile "${DUNE_PROFILE:-}" \
  --rawfile artifacts "${TMP_DIR}/artifacts.tsv" \
  '{
     schema: "mina-build-record/1",
     part: $part,
     source: { repository: $repository, commit: $commit, branch: $branch, tag: $tag },
     build: {
       pipeline: $pipeline, number: $number, url: $url, step: $step, job: $job,
       codename: $codename, variant: $variant, profile: $profile
     },
     artifacts: [
       $artifacts | split("\n")[] | select(length > 0) | split("\t")
       | { name: .[0], sha256: .[1] }
     ] | sort_by(.name)
   }' > "$RECORD"

if [[ $(jq '.artifacts | map(.name) | length' "$RECORD") != $(jq '.artifacts | map(.name) | unique | length' "$RECORD") ]]; then
  echo "Two ${PART} share a name; the record would be ambiguous" >&2
  exit 1
fi

echo "--- Writing ${PART} build record ($(jq '.artifacts | length' "$RECORD") artifacts) for ${CODENAME}${VARIANT:+/${VARIANT}}"
buildkite-cache-manager write "$RECORD" "build-record/${CODENAME}${VARIANT:+/${VARIANT}}/"
(cd "$TMP_DIR" && buildkite-agent artifact upload "$(basename "$RECORD")")
