#!/usr/bin/env bash

# Enable debug output only in CI environments
if [[ -n "$CI" || -n "$BUILDKITE" || -n "$GITHUB_ACTIONS" ]]; then
  set -x
fi

# Author's Note: Because the structure of this repo is inconsistent (Dockerfiles and build contexts placed willy-nilly)
# we have to trustlist and configure image builds individually because each one is going to be slightly different.
# This is needed as opposed to trusting the structure of the each project to be consistent for every deployable.

CLEAR='\033[0m'
RED='\033[0;31m'

SCRIPTPATH="$( cd "$(dirname "$0")" || exit ; pwd -P )"
# shellcheck disable=SC1090
source "${SCRIPTPATH}"/helper.sh
# gar-cache rewriting helpers live in buildkite/scripts/docker/ so that
# scripts/docker/helper.sh stays infra-free; build.sh is the boundary
# where o1labs CI infra (the in-cluster pull-through cache) is wired in.
# shellcheck disable=SC1090,SC1091
source "${SCRIPTPATH}"/../../buildkite/scripts/docker/gar-cache.sh

# Several services assemble their Dockerfile by concatenating staged fragments
# into a temp file (see the SERVICE case below); they all assign the same
# variable, so one trap cleans up whichever branch ran -- including on the early
# `exit 1` paths and on a failed docker build, where a tail-of-script rm would be
# skipped and leak the file. Expands to a no-op rm when no temp file was made.
#
# The same trap removes a half-written cache archive, and the job-private tag
# of the base image (see --base-cache-dir).
cleanup () {
  rm -f "${TEMP_DOCKERFILE:-}" "${PARTIAL_ARCHIVE:-}"
  if [[ -n "${JOB_BASE_REF:-}" ]]; then
    docker rmi "${JOB_BASE_REF}" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

function usage() {
  if [[ -n "$1" ]]; then
    echo -e "${RED}☞  $1${CLEAR}\n";
  fi
  echo "Usage: $0 [-s service-to-release] [-v service-version] [-n network]"
  echo "  -i, --image-name          (Optional) Custom image name for the built docker image. Default is based on service name and version (e.g. mina-daemon:3.3.0-devnet)"
  echo "  -s, --service             The Service being released to Dockerhub"
  echo "  -v, --version             The version to be used in the docker image tag"
  echo "  -n, --network             The network configuration to use (devnet or mainnet). Default=devnet"
  echo "  -b, --branch              The branch of the mina repository to use for staged docker builds. Default=compatible"
  echo "  -r, --repo                The currently used mina repository"
  echo "      --deb-codename        The debian codename to build the docker image from. Default=bullseye"
  echo "      --deb-release         The debian package release channel to pull from (unstable,alpha,beta,stable). Default=unstable"
  echo "      --deb-version         The version string for the debian package to install"
  echo "      --deb-profile         The profile string for the debian package to install"
  echo "      --deb-build-flags     The build-flags string for the debian package to install"
  echo "      --deb-suffix          The debian suffix to use for the docker image"
  echo "      --base-image          (Optional) Published mina-base image to use for the shared base-deps stage of a staged build, instead of rebuilding that stage inline. Ignored when the image is not present locally."
  echo "  -c, --cache-from          Docker cache source image(s) to use for build caching"
  echo "      --custom-suffix       A custom suffix to append to the docker tag (e.g. -instrumented)"
  echo "      --custom-arg          Custom build arg to pass to docker build (e.g. --build-arg my_arg=value)"
  echo "  -p, --platform            The target platform for the docker build (e.g. linux/amd64). Default=linux/amd64"
  echo "  -l, --load-only           Load the built image into local docker daemon only, do not push to remote registry"
  echo "      --owned-refs-file     (Optional) Append the local image refs this run created to the file, for remove-owned-images.sh"
  echo "      --image-ref-file      (Optional) Write the local image ID (sha256:...) of the built image to this file"
  echo "      --build-cache-dir     (Optional) Save the image, with the tags it is published under, to <dir>/<service>/<tag>.tar.zst"
  echo "      --base-cache-dir      (Optional) Load the -generic base of a layered image from <dir>/<image>/<tag>.tar.zst when it is not local"
  echo "      --no-hash-tag         Push only the version tag; do not add the short hash tag in the registry"
  echo ""
  echo "Example: $0 --service faucet --version v0.1.0"
  echo "Valid Services: ${VALID_SERVICES[*]}"
  exit 1
}

# Defines if build is for pushing to remote registry or loading locally only.
# Can be overridden with --load-only flag.
DOCKER_ACTION="push"
# By default we use cache
NO_CACHE=""
CUSTOM_ARG=""

# Default build context are the dockerfiles of the repo, but some images require a different context
#(e.g. if their Dockerfile uses COPY to pull in files from the same directory)
DOCKER_CONTEXT="dockerfiles/"


while [[ "$#" -gt 0 ]]; do case $1 in
  -i|--image-name) IMAGE_NAME="$2"; shift;;
  -s|--service) SERVICE="$2"; shift;;
  -v|--version) VERSION="$2"; shift;;
  -n|--network) INPUT_NETWORK="$2"; shift;;
  -b|--branch) INPUT_BRANCH="$2"; shift;;
  -c|--cache-from) INPUT_CACHE="$2"; shift;;
  -r|--repo) MINA_REPO="$2"; shift;;
  -p|--platform) INPUT_PLATFORM="$2"; shift;;
  -l|--load-only) DOCKER_ACTION="load" ;;
  --no-hash-tag) PUSH_HASH_TAG=0 ;;
  --docker-registry) export DOCKER_REGISTRY="$2"; shift;;
  --save-to-ci-cache) export SAVE_TO_CI_CACHE_ROOT="$2"; shift;;
  --image-ref-file) IMAGE_REF_FILE="$2"; shift;;
  --build-cache-dir) BUILD_CACHE_DIR="$2"; shift;;
  --base-cache-dir) BASE_CACHE_DIR="$2"; shift;;
  --owned-refs-file) OWNED_REFS_FILE="$2"; shift;;
  --no-cache) NO_CACHE="--no-cache"; ;;
  --custom-suffix) export CUSTOM_SUFFIX="$2"; shift;;
  --deb-codename) INPUT_CODENAME="$2"; shift;;
  --deb-release) INPUT_RELEASE="$2"; shift;;
  --deb-version) DEB_VERSION="$2"; shift;;
  --deb-legacy-version) INPUT_LEGACY_VERSION="$2"; shift;;
  --deb-profile) DEB_PROFILE="$2"; shift;;
  --deb-arch) DEB_ARCH="$2"; shift;;
  --deb-build-flags) DEB_BUILD_FLAGS="$2"; shift;;
  --deb-suffix) export DOCKER_DEB_SUFFIX="$2"; shift;;
  --custom-arg) CUSTOM_ARG="$2"; shift;;
  --docker-target) INPUT_DOCKER_TARGET="$2"; shift;;
  --base-image) INPUT_BASE_IMAGE="$2"; shift;;
  *) echo "Unknown parameter passed: $1"; exit 1;;
esac; shift; done

# Verify Required Parameters are Present
if [[ -z "$SERVICE" ]]; then usage "Service is not set!"; fi;
if [[ -z "$VERSION" ]]; then usage "Version is not set!"; fi;

NETWORK="--build-arg network=$INPUT_NETWORK"
if [[ -z "$INPUT_NETWORK" ]]; then
  echo "Network is not set. Using the default (devnet)"
  NETWORK="--build-arg network=devnet"
fi

LEGACY_VERSION=""
if [[ -n "${INPUT_LEGACY_VERSION:-}" ]]; then
  LEGACY_VERSION="--build-arg deb_legacy_version=$INPUT_LEGACY_VERSION"
fi

if [[ -z "${IMAGE_NAME:-}" ]]; then
  IMAGE_NAME_ARG=""
else
  IMAGE_NAME_ARG="--build-arg image_name=$IMAGE_NAME"
fi

if [[ -z "${INPUT_BRANCH:-}" ]]; then
  echo "Branch is not set. Using the default (compatible)"
  BRANCH="--build-arg MINA_BRANCH=compatible"
else
  BRANCH="--build-arg MINA_BRANCH=$INPUT_BRANCH"
fi

if [[ -z "${MINA_REPO:-}" ]]; then
  echo "Repository is not set. Using the default (https://github.com/MinaProtocol/mina)"
  REPO="--build-arg MINA_REPO=https://github.com/MinaProtocol/mina"
else
  REPO="--build-arg MINA_REPO=$MINA_REPO"
fi

if [[ -z "${DEB_ARCH:-}" ]]; then
  echo "Debian architecture is not set. Using the default (all)"
  DEB_ARCH="--build-arg deb_arch=all"
else
  DEB_ARCH="--build-arg deb_arch=$DEB_ARCH"
fi

if [[ -z "${INPUT_CODENAME:-}" ]]; then
  echo "Debian codename is not set. Using the default (bullseye)"
  DEB_CODENAME="--build-arg deb_codename=bullseye"
else
  DEB_CODENAME="--build-arg deb_codename=$INPUT_CODENAME"
fi

if [[ -z "${INPUT_PLATFORM:-}" ]]; then
  INPUT_PLATFORM="linux/amd64"
fi

PLATFORM="--platform ${INPUT_PLATFORM}"

HOST_PLATFORM="linux/$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')"
if [[ "${INPUT_PLATFORM}" != "${HOST_PLATFORM}" ]]; then
  echo "Cross-building ${INPUT_PLATFORM} on host ${HOST_PLATFORM}; setting up buildx + QEMU"
  ARCHS="${INPUT_PLATFORM##*/}" "${SCRIPTPATH}/setup_buildx.sh"
fi

if [[ -z "${DOCKER_REGISTRY:-}" ]]; then
  echo "Docker registry is not set. Using the default ($USER/mina-protocol)"
  DOCKER_REGISTRY="$USER/mina-protocol"
fi

# Set the upstream prefix here; for services that use Dockerfile-install-config
# (mina-daemon-configured / mina-rosetta-configured) we may re-set this AFTER
# export_docker_tag below, once the dependency tag is fully resolved and we can
# probe the cache for its specific manifest. Output TAGs are always built from
# the upstream $DOCKER_REGISTRY so push lands on the real registry.
DOCKER_REPO_ARG="--build-arg docker_repo=$DOCKER_REGISTRY"

if [[ -z "${INPUT_RELEASE:-}" ]]; then
  echo "Debian release is not set. Using the default (unstable)"
  DEB_RELEASE="--build-arg deb_release=unstable"
else
  DEB_RELEASE="--build-arg deb_release=$INPUT_RELEASE"
fi

if [[ -z "${DEB_VERSION:-}" ]]; then
  echo "Debian version is not set. Using the default ($VERSION)"
  DEB_VERSION="--build-arg deb_version=$VERSION"
else
  DEB_VERSION="--build-arg deb_version=$DEB_VERSION"
fi

VERSION_ARG="--build-arg version=$VERSION"



if [[ -z "${DEB_BUILD_FLAGS:-}" ]]; then
  DEB_BUILD_FLAGS=""
fi


if [[ -z "${INPUT_CACHE:-}" ]]; then
  CACHE=""
else
  CACHE="--cache-from $INPUT_CACHE"
fi

# The mina packages are installed from the .deb files staged into the build
# context (see the _debs staging below), never from an apt repository, so the
# build takes no Debian repository argument at all. The only URL left to pass in
# is the optional apt cache proxy, and "localhost" in it must be rewritten to the
# docker bridge gateway: the host resolves it, the build container does not.
APT_CACHE_ARG=""
if [[ -n "${APT_CACHE_PROXY:-}" ]]; then
  LOCALHOST_REPLACEMENT=$(docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}')
  CONVERTED_PROXY=$(echo "$APT_CACHE_PROXY" | sed "s/localhost/$LOCALHOST_REPLACEMENT/g")
  # Probe proxy reachability before passing to Docker build; fall back to direct if unreachable
  if curl -so /dev/null --connect-timeout 2 --max-time 4 "$CONVERTED_PROXY" 2>/dev/null; then
    APT_CACHE_ARG="--build-arg apt_cache_url=$CONVERTED_PROXY"
  else
    echo "WARNING: APT cache proxy ($CONVERTED_PROXY) is unreachable, building without proxy"
  fi
fi

if [[ $(echo "${VALID_SERVICES[@]}" | grep -o "$SERVICE" - | wc -w) -eq 0 ]]; then usage "Invalid service!"; fi

export_base_image
# Route GAR-prefixed bases (today: bookworm) through the gar-cache
# pull-through when reachable. focal/jammy/noble/bullseye fall through
# to docker.io unchanged because they're outside the cache's scope.
IMAGE="$(rewrite_via_gar_cache "${IMAGE}")"
export IMAGE="--build-arg image=${IMAGE}"

# --base-image lets a staged build reuse the PUBLISHED mina-base image for its
# shared base-deps stage instead of re-executing that stage, which is the
# expensive part of the build (apt-get update/upgrade + the gcloud SDK tarball).
# The CI step preloads the image from the storagebox cache with
# load_from_cache.sh; we only consult the local docker daemon here.
#
# Availability is deliberately soft: if the image is not present -- nothing
# published for this pin yet, a cold/janitored cache, or any local build -- we
# inline the fragment exactly as before. That keeps the build correct in every
# environment and costs only the speedup, rather than making every daemon and
# archive build hard-depend on a cache entry existing.
STAGED_BASE_IMAGE=""
if [[ -n "${INPUT_BASE_IMAGE:-}" ]]; then
  if docker image inspect "${INPUT_BASE_IMAGE}" >/dev/null 2>&1; then
    STAGED_BASE_IMAGE="${INPUT_BASE_IMAGE}"
    echo "Reusing published base image ${STAGED_BASE_IMAGE} for the base-deps stage"
  else
    echo "WARNING: base image ${INPUT_BASE_IMAGE} not available locally; building the base-deps stage inline"
  fi
fi

# Assemble a staged Dockerfile into $1 from the shared base-deps stage followed
# by the fragments listed in $2... The base-deps stage is either the published
# image (one FROM, reusing the existing --build-arg image plumbing so the
# reference is never baked into a Dockerfile) or the inlined fragment.
function assemble_staged_dockerfile () {
  local out="$1"
  shift
  if [[ -n "$STAGED_BASE_IMAGE" ]]; then
    printf 'ARG image\nFROM ${image} AS base-deps\n' > "$out"
    export IMAGE="--build-arg image=${STAGED_BASE_IMAGE}"
  else
    cat dockerfiles/stages/1-base-deps > "$out"
  fi
  cat "$@" >> "$out"
}

CUSTOM_ARG=${CUSTOM_ARG:-""}

# Segment of the base image tag that the install-config FROM line pulls,
# between the version and "-generic". Set per-service below.
GENERIC_BASE_SEG=""

# Services whose image depends on the node profile: it picks the profile
# packages they install or the profiled image they are built on. The node has
# no default profile, so neither does this script. Set per-service below.
NEEDS_DEB_PROFILE=0

# Target stage to stop at for staged (multi-fragment) Dockerfiles. Each staged
# service sets a sensible default below; --docker-target overrides it. Empty
# means "build the final stage" (no --target passed to buildx).
DOCKER_TARGET="${INPUT_DOCKER_TARGET:-}"

case "${SERVICE}" in
    mina-base)
        # Build ONLY the shared, mina-unrelated common base layer. This image is
        # published to docker.io as a reference image and saved/loaded via the CI cache.
        TEMP_DOCKERFILE=$(mktemp "${TMPDIR:-/tmp}"/Dockerfile-mina-base.XXXXXX)
        cat dockerfiles/stages/1-base-deps > "$TEMP_DOCKERFILE"
        DOCKERFILE_PATH="$TEMP_DOCKERFILE"
        DOCKER_TARGET="${INPUT_DOCKER_TARGET:-base-deps}"
        ;;
    mina-archive)
        NEEDS_DEB_PROFILE=1
        # Staged build: shared base-deps + archive-specific stage.
        TEMP_DOCKERFILE=$(mktemp "${TMPDIR:-/tmp}"/Dockerfile-mina-archive.XXXXXX)
        assemble_staged_dockerfile "$TEMP_DOCKERFILE" dockerfiles/stages/archive/2-mina-archive
        DOCKERFILE_PATH="$TEMP_DOCKERFILE"
        DOCKER_TARGET="${INPUT_DOCKER_TARGET:-mina-archive}"
        ;;
    mina-daemon)
        # Staged build: shared base-deps + daemon stage + opt-in prefork-genesis stage.
        # Default target is the daemon stage (the CONFIGLESS generic daemon, tagged
        # "<version>-generic" with no network segment); the prefork-genesis layer is
        # opt-in via --docker-target mina-daemon-prefork-genesis.
        TEMP_DOCKERFILE=$(mktemp "${TMPDIR:-/tmp}"/Dockerfile-mina-daemon.XXXXXX)
        assemble_staged_dockerfile "$TEMP_DOCKERFILE" dockerfiles/stages/daemon/2-mina-daemon dockerfiles/stages/daemon/3-prefork-genesis
        DOCKERFILE_PATH="$TEMP_DOCKERFILE"
        DOCKER_TARGET="${INPUT_DOCKER_TARGET:-mina-daemon}"
        export NETWORKLESS_TAG=1
        ;;
    mina-daemon-configured)
        DOCKERFILE_PATH="dockerfiles/Dockerfile-install-config"
        SERVICE="mina-daemon"
        # The --version arg points to the base generic image for the Dockerfile FROM.
        # Override VERSION_ARG to keep it, then set VERSION to current commit for output tags.
        VERSION_ARG_OVERRIDE="--build-arg version=$VERSION"
        # The base is the profiled image ("<version>-<profile>-generic"): the
        # network-free generic image has no profile.
        NEEDS_DEB_PROFILE=1
        GENERIC_BASE_SEG="-${DEB_PROFILE:-}"
        ;;
    mina-daemon-profiled)
        # Profiled image = the network-free generic base + a baked profile hint
        # package (mina-${profile}-profile, or mina-lightnet).
        # Layered like the configured image.
        DOCKERFILE_PATH="dockerfiles/Dockerfile-install-profile"
        SERVICE="mina-daemon"
        NEEDS_DEB_PROFILE=1
        VERSION_ARG_OVERRIDE="--build-arg version=$VERSION"
        # Tag is "<version>-<profile>-generic" (devnet/mainnet) or "<version>-lightnet"
        # (lightnet); no network segment.
        export NETWORKLESS_TAG=1
        export PROFILED_TAG=1
        ;;
    mina-daemon-legacy-hardfork)
        # Same staged daemon assembly as mina-daemon, but the legacy-hardfork image
        # needs the prefork-genesis layer, so default to that (opt-in) stage.
        TEMP_DOCKERFILE=$(mktemp "${TMPDIR:-/tmp}"/Dockerfile-mina-daemon-legacy.XXXXXX)
        assemble_staged_dockerfile "$TEMP_DOCKERFILE" dockerfiles/stages/daemon/2-mina-daemon dockerfiles/stages/daemon/3-prefork-genesis
        DOCKERFILE_PATH="$TEMP_DOCKERFILE"
        DOCKER_TARGET="${INPUT_DOCKER_TARGET:-mina-daemon-prefork-genesis}"
        ;;
    mina-daemon-auto-hardfork)
        # Installs the profile package of its network.
        NEEDS_DEB_PROFILE=1
        if [[ -z "$INPUT_LEGACY_VERSION" ]]; then
          echo "Legacy version is not set for mina-daemon-auto-hardfork."
          echo "Please provide the --deb-legacy-version argument."
          exit 1
        fi
        # Staged build: shared base-deps + the auto-hardfork stage (postfork
        # metapackage at deb_version + legacy prefork at deb_legacy_version).
        TEMP_DOCKERFILE=$(mktemp "${TMPDIR:-/tmp}"/Dockerfile-mina-daemon-auto-hardfork.XXXXXX)
        assemble_staged_dockerfile "$TEMP_DOCKERFILE" dockerfiles/stages/daemon/4-auto-hardfork
        DOCKERFILE_PATH="$TEMP_DOCKERFILE"
        DOCKER_TARGET="${INPUT_DOCKER_TARGET:-mina-daemon-auto-hardfork}"
        ;;
    mina-toolchain)
        # Create temp combined Dockerfile so we can use a build context (needed for COPY)
        TEMP_DOCKERFILE=$(mktemp "${TMPDIR:-/tmp}"/Dockerfile-toolchain.XXXXXX)
        cat dockerfiles/toolchain/1-build-deps dockerfiles/toolchain/2-opam-deps dockerfiles/toolchain/3-toolchain > "$TEMP_DOCKERFILE"
        DOCKERFILE_PATH="$TEMP_DOCKERFILE"
        ;;
    mina-rosetta)
        NEEDS_DEB_PROFILE=1
        # Staged build: the slim stage, rosetta's own heavy base on top of it, then
        # the mina-rosetta stage.
        TEMP_DOCKERFILE=$(mktemp "${TMPDIR:-/tmp}"/Dockerfile-mina-rosetta.XXXXXX)
        cat dockerfiles/stages/rosetta/mina-rosetta-slim dockerfiles/stages/rosetta/1-base-deps dockerfiles/stages/rosetta/2-mina-rosetta > "$TEMP_DOCKERFILE"
        DOCKERFILE_PATH="$TEMP_DOCKERFILE"
        DOCKER_TARGET="${INPUT_DOCKER_TARGET:-mina-rosetta}"
        ;;
    mina-rosetta-slim)
        NEEDS_DEB_PROFILE=1
        # Standalone image with only the Rosetta server and its tools; it does not
        # use the rosetta-base or shared base-deps stages.
        DOCKERFILE_PATH="dockerfiles/stages/rosetta/mina-rosetta-slim"
        ;;
    mina-rosetta-configured)
        DOCKERFILE_PATH="dockerfiles/Dockerfile-install-config"
        SERVICE="mina-rosetta"
        VERSION_ARG_OVERRIDE="--build-arg version=$VERSION"
        # The rosetta generic base image is still per-network ("<version>-<network>-generic").
        GENERIC_BASE_SEG="-${INPUT_NETWORK}"
        ;;
    delegation-backend)
        DOCKERFILE_PATH="dockerfiles/Dockerfile-delegation-backend"
        DOCKER_CONTEXT="src/app/delegation_backend"
        ;;
    mina-delegation-verifier)
        DOCKERFILE_PATH="dockerfiles/Dockerfile-delegation-stateless-verifier"
        ;;
    delegation-backend-toolchain)
        DOCKERFILE_PATH="dockerfiles/Dockerfile-delegation-backend-toolchain"
        DOCKER_CONTEXT="src/app/delegation_backend"
        ;;
    *)
        echo "Unsupported service: $SERVICE"
        exit 1
        ;;
esac

if [[ "${NEEDS_DEB_PROFILE}" -eq 1 && -z "${DEB_PROFILE:-}" ]]; then
  echo "Debian profile is not set. The ${SERVICE} image depends on it; pass --deb-profile." >&2
  exit 1
fi

if [[ -n "${VERSION_ARG_OVERRIDE:-}" ]]; then
  # For services like mina-daemon-configured, the build arg version (base image)
  # differs from the output tag version (current commit).
  VERSION_ARG="$VERSION_ARG_OVERRIDE"
  VERSION="$MINA_DOCKER_TAG"
fi

# Stage the .deb files from the build context so the Dockerfiles can COPY them
# and install the mina packages directly from the local filesystem (no apt repo
# / no apt index). The CI step (DownloadOnly install mode) drops the
# freshly-built .deb files flat into the "dockerfiles/" docker build context via
# read_all_from_cache.sh; we move them under "${DOCKER_CONTEXT}/_debs/" which the
# Dockerfiles bind-mount at /opt/mina-local-debs for the install step and
# install via install-mina-debs.sh. The _debs directory is always created
# (possibly empty) so the Dockerfiles' bind mount never fails.
LOCAL_DEB_STAGE="${DOCKER_CONTEXT%/}/_debs"
mkdir -p "${LOCAL_DEB_STAGE}"
rm -f "${LOCAL_DEB_STAGE}"/*.deb
shopt -s nullglob
context_debs=("${DOCKER_CONTEXT%/}"/*.deb)
shopt -u nullglob
if [[ "${#context_debs[@]}" -gt 0 ]]; then
  echo "Staging ${#context_debs[@]} .deb file(s) from build context into ${LOCAL_DEB_STAGE}"
  cp "${context_debs[@]}" "${LOCAL_DEB_STAGE}/"
else
  echo "No .deb files in build context to stage into ${LOCAL_DEB_STAGE}"
fi

export_version
export_docker_tag

function ensure_zstd () {
  if ! command -v zstd >/dev/null 2>&1; then
    echo "zstd not found on host; installing"
    if command -v apt-get >/dev/null 2>&1; then
      ${SUDO:-sudo} apt-get update -qq
      ${SUDO:-sudo} apt-get install -y --no-install-recommends zstd
    else
      echo "ERROR: zstd missing and no apt-get available to install it"
      exit 1
    fi
  fi
}

# gar-cache (Phase 2): for Dockerfile-install-config services, probe the
# cache for the specific dependency manifest the FROM line will pull, and
# only rewrite docker_repo to use the cache when that manifest is present.
# Without this probe, a cache miss on the dep image fails the entire build
# (buildx doesn't fall back like the agent-side docker-pull shim does).
#
# Dockerfile-install-config:16 is
#   FROM ${docker_repo}/${image_name}:${version}-${network}-generic${build_flags_suffix}${custom_suffix}
# so we reconstruct that ref from build-args available here.
if [[ "${DOCKERFILE_PATH}" == "dockerfiles/Dockerfile-install-config" || "${DOCKERFILE_PATH}" == "dockerfiles/Dockerfile-install-profile" ]]; then
    _dep_image_name="${IMAGE_NAME:-mina-daemon}"
    _dep_version="${VERSION_ARG#--build-arg version=}"
    # BUILD_FLAGS_SUFFIX_ARG is set by export_suffixes (called inside
    # export_docker_tag) and looks like "--build-arg build_flags_suffix=-instrumented".
    _dep_build_flags="${BUILD_FLAGS_SUFFIX_ARG#--build-arg build_flags_suffix=}"
    _dep_custom="${CUSTOM_SUFFIX_ARG#--build-arg custom_suffix=}"
    # GENERIC_BASE_SEG is "-<profile>" for the daemon (profiled base) and
    # "-<network>" for rosetta (per-network generic base).
    _dep_tag="${_dep_version}${GENERIC_BASE_SEG}-generic${_dep_build_flags}${_dep_custom}"
    _dep_ref="${DOCKER_REGISTRY}/${_dep_image_name}:${_dep_tag}"
    # --base-cache-dir: the base was built in this release and never pushed,
    # so it comes from the build cache (see --build-cache-dir) unless this
    # agent already has it.
    #
    # The FROM names a tag private to this job, not the shared one: a job of
    # the same build on this agent that loaded the base removes the shared tag
    # when it ends (see --owned-refs-file). If that happens between the check
    # and the tag below, load the base again.
    if [[ -n "${BASE_CACHE_DIR:-}" ]]; then
      _dep_archive="${BASE_CACHE_DIR}/${_dep_image_name}/${_dep_tag}.tar.zst"
      _job_repo="job-${BUILDKITE_JOB_ID:-$$}"
      if ! docker image inspect "${_dep_ref}" >/dev/null 2>&1 \
        || ! docker tag "${_dep_ref}" "${_job_repo}/${_dep_image_name}:${_dep_tag}" 2>/dev/null; then
        if [[ ! -f "${_dep_archive}" ]]; then
          echo "ERROR: base image ${_dep_ref} is neither local nor in the build cache at ${_dep_archive}"
          exit 1
        fi
        ensure_zstd
        echo "Loading base image ${_dep_ref} from ${_dep_archive}"
        zstd -dc "${_dep_archive}" | docker load
        docker tag "${_dep_ref}" "${_job_repo}/${_dep_image_name}:${_dep_tag}"
        if [[ -n "${OWNED_REFS_FILE:-}" ]]; then
          echo "${_dep_ref}" >> "${OWNED_REFS_FILE}"
        fi
      fi
      JOB_BASE_REF="${_job_repo}/${_dep_image_name}:${_dep_tag}"
      DOCKER_REPO_ARG="--build-arg docker_repo=${_job_repo}"
    elif docker image inspect "${_dep_ref}" >/dev/null 2>&1; then
      # A local base must not be redirected through gar-cache.
      DOCKER_REPO_ARG="--build-arg docker_repo=${DOCKER_REGISTRY}"
    else
      _rewritten_repo="$(rewrite_docker_repo_via_gar_cache "${DOCKER_REGISTRY}" "${_dep_image_name}" "${_dep_tag}")"
      DOCKER_REPO_ARG="--build-arg docker_repo=${_rewritten_repo}"
    fi
    unset _dep_image_name _dep_version _dep_build_flags _dep_custom _dep_tag _dep_ref _dep_archive _job_repo _rewritten_repo
fi

# FORCE_DOCKER_OVERWRITE — when set (to any non-empty value), allows pushing a
# Docker image even if the tag already exists in the remote registry. Without it
# the script errors out to prevent silent overwrites (e.g. a hardfork build
# accidentally replacing a release devnet image). The variable is expected to be
# set at the Buildkite pipeline level so that hardfork pipelines can opt in while
# regular release pipelines remain protected.
# Checked before the build so we fail fast rather than after a long buildx run.
if [[ "${DOCKER_ACTION}" == "push" ]]; then
  if docker manifest inspect "$TAG" > /dev/null 2>&1; then
    if [[ -n "${FORCE_DOCKER_OVERWRITE:-}" ]]; then
      echo "⚠️  Image $TAG already exists in the registry. Overwriting (FORCE_DOCKER_OVERWRITE is set)."
    else
      echo "❌ Image $TAG already exists in the registry. Refusing to overwrite."
      echo "   To overwrite, set FORCE_DOCKER_OVERWRITE=1"
      exit 1
    fi
  fi
fi

BUILD_NETWORK="--allow=network.host"

TARGET_ARG=""
if [[ -n "${DOCKER_TARGET:-}" ]]; then
  TARGET_ARG="--target ${DOCKER_TARGET}"
fi

docker buildx build --load --network=host --progress=plain $PLATFORM $TARGET_ARG $DOCKER_REPO_ARG $NO_CACHE $BUILD_NETWORK $CACHE $NETWORK $IMAGE $DEB_CODENAME $DEB_RELEASE $DEB_VERSION --build-arg deb_profile="${DEB_PROFILE:-}" --build-arg generic_base_segment="$GENERIC_BASE_SEG" $DOCKER_DEB_SUFFIX_ARG $BUILD_FLAGS_SUFFIX_ARG $APT_CACHE_ARG $BRANCH $REPO $LEGACY_VERSION $CUSTOM_SUFFIX_ARG $CUSTOM_ARG $DEB_ARCH $IMAGE_NAME_ARG $VERSION_ARG "$DOCKER_CONTEXT" -t "$TAG" -t "$HASHTAG" -f $DOCKERFILE_PATH

# Local hash tag: --save-to-ci-cache saves it, and --load-only consumers look
# the image up by it. Also set by buildx above, and re-asserted here because the
# local image store is not stable on agents shared between concurrent jobs.
docker tag "$TAG" "$HASHTAG"

if [[ -n "${OWNED_REFS_FILE:-}" ]]; then
  printf '%s\n' "$TAG" "$HASHTAG" >> "${OWNED_REFS_FILE}"
fi

# The ID, not a tag: a tag in a daemon shared with concurrent jobs can be
# re-pointed by another build of the same tag.
if [[ -n "${IMAGE_REF_FILE:-}" ]]; then
  docker image inspect --format '{{.Id}}' "$TAG" > "$IMAGE_REF_FILE"
fi

if [[ -n "${SAVE_TO_CI_CACHE_ROOT:-}" ]]; then

  FULL_IMAGE_PATH="${SAVE_TO_CI_CACHE_ROOT}/${SERVICE}/${HASHTAG_VERSION_PART}.tar.zst"

  ensure_zstd

  # Hard sanity check: fail if --load did not produce the expected local image.
  docker image inspect "$TAG"

  mkdir -p "$(dirname "${FULL_IMAGE_PATH}")"
  echo "Saving built image to CI cache at ${FULL_IMAGE_PATH}"
  # Write then rename: a reader never sees a partial archive.
  PARTIAL_ARCHIVE="${FULL_IMAGE_PATH}.partial.$$"
  docker save "$TAG" "$HASHTAG" | zstd -T0 -3 > "${PARTIAL_ARCHIVE}"
  mv -f "${PARTIAL_ARCHIVE}" "${FULL_IMAGE_PATH}"
fi

# --build-cache-dir: the image as the publish stage will push it. Named by its
# version tag, which is what a layered image's FROM names, and holding only
# the tags it is published under.
if [[ -n "${BUILD_CACHE_DIR:-}" ]]; then
  ensure_zstd
  PUBLISH_TAGS=("$TAG")
  if [[ "${PUSH_HASH_TAG:-1}" == "1" ]]; then
    PUBLISH_TAGS+=("$HASHTAG")
  fi
  BUILD_CACHE_PATH="${BUILD_CACHE_DIR}/${SERVICE}/${TAG##*:}.tar.zst"
  mkdir -p "$(dirname "${BUILD_CACHE_PATH}")"
  echo "Saving ${PUBLISH_TAGS[*]} to ${BUILD_CACHE_PATH}"
  # Write then rename: a reader never sees a partial archive.
  PARTIAL_ARCHIVE="${BUILD_CACHE_PATH}.partial.$$"
  docker save "${PUBLISH_TAGS[@]}" | zstd -T0 -3 > "${PARTIAL_ARCHIVE}"
  mv -f "${PARTIAL_ARCHIVE}" "${BUILD_CACHE_PATH}"
fi

if [[ "$DOCKER_ACTION" == "push" ]]; then
  docker push "$TAG"

  # The hash tag is an alias for a manifest that is now in the registry, so add
  # it there instead of pushing the local tag again. A second `docker push`
  # re-reads the local image store, which is not stable on agents shared between
  # concurrent jobs, and fails with "tag does not exist" when the tag is evicted
  # during the (multi-GB, multi-minute) push above.
  #
  # This publishes the hash tag as a single-entry manifest list, so it does not
  # share a top-level digest with $TAG; both resolve to the same image, and
  # consumers pull/run it, which handles a list transparently.
  if [[ "${PUSH_HASH_TAG:-1}" == "1" ]]; then
    echo "📎 Tagging pushed image as ${HASHTAG} (registry-side)"
    docker buildx imagetools create --tag "$HASHTAG" "$TAG"
  else
    echo "Skipping the registry-side hash tag (--no-hash-tag)."
  fi
else
  echo "Skipping push to remote registry, image loaded to local docker daemon only."
fi

echo "✅ Docker image for service ${SERVICE} built successfully."
echo "🐳 Full image name: ${HASHTAG}"
