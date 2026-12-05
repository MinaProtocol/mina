#!/usr/bin/env bash
# Makes sure that deb-toolkit, which the package rules build each .deb with,
# is installed.
#
# Usage: ensure-deb-toolkit.sh
#
# If deb-toolkit is in PATH, nothing is installed. If it is not, the
# mina-release-toolkit Debian package that holds it is downloaded from its
# GitHub release and installed with apt-get, which also installs the tools
# deb-toolkit runs (fakeroot, dpkg-dev). The installation needs root: it runs
# through sudo when the user is not root. If apt-get cannot install the
# package, the script runs `apt-get update` and tries one more time, because
# old or missing package lists are the usual cause.
#
# The version is MINA_RELEASE_TOOLKIT_VERSION, or the one the toolchain image
# installs (dockerfiles/toolchain/3-toolchain) when that is not set.
#
# After that, the other programs mkdeb.sh runs are checked. One that is not
# there stops the script with the name of the Debian package that has it.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
toolchain_dockerfile="${here}/../../dockerfiles/toolchain/3-toolchain"

install_deb_toolkit() {
  local version architecture deb url tmp
  local -a as_root=()

  if ! command -v dpkg >/dev/null || ! command -v apt-get >/dev/null; then
    echo "ensure-deb-toolkit: deb-toolkit is not in PATH, and this system has no dpkg and apt-get to install it with" >&2
    exit 1
  fi
  if ! command -v curl >/dev/null; then
    echo "ensure-deb-toolkit: deb-toolkit is not in PATH, and there is no curl to download it with" >&2
    exit 1
  fi

  version="${MINA_RELEASE_TOOLKIT_VERSION:-}"
  if [[ -z "$version" ]]; then
    version=$(sed -n 's/^ARG MINA_RELEASE_TOOLKIT_VERSION=//p' "$toolchain_dockerfile")
  fi
  if [[ -z "$version" ]]; then
    echo "ensure-deb-toolkit: no MINA_RELEASE_TOOLKIT_VERSION in ${toolchain_dockerfile}; set MINA_RELEASE_TOOLKIT_VERSION" >&2
    exit 1
  fi

  architecture=$(dpkg --print-architecture)
  case "$architecture" in
    amd64|arm64) ;;
    *)
      echo "ensure-deb-toolkit: mina-release-toolkit has no package for ${architecture}" >&2
      exit 1
      ;;
  esac

  if [[ "$(id -u)" -ne 0 ]]; then
    if ! command -v sudo >/dev/null; then
      echo "ensure-deb-toolkit: the installation of mina-release-toolkit needs root, and there is no sudo" >&2
      exit 1
    fi
    as_root=(sudo)
  fi

  deb="mina-release-toolkit_${version}_${architecture}.deb"
  url="https://github.com/MinaProtocol/mina-release-toolkit/releases/download/v${version}/${deb}"
  tmp=$(mktemp -d)
  # shellcheck disable=SC2064
  trap "rm -rf '${tmp}'" EXIT
  # apt-get reads the file as the user _apt.
  chmod 0755 "$tmp"

  echo "ensure-deb-toolkit: deb-toolkit is not in PATH; installing ${deb}"
  curl -fsSL -o "${tmp}/${deb}" "$url"
  if ! "${as_root[@]}" env DEBIAN_FRONTEND=noninteractive \
    apt-get install -y --no-install-recommends "${tmp}/${deb}"; then
    echo "ensure-deb-toolkit: apt-get install failed; trying again after apt-get update"
    "${as_root[@]}" apt-get update
    "${as_root[@]}" env DEBIAN_FRONTEND=noninteractive \
      apt-get install -y --no-install-recommends "${tmp}/${deb}"
  fi

  if ! command -v deb-toolkit >/dev/null; then
    echo "ensure-deb-toolkit: ${deb} is installed, but deb-toolkit is still not in PATH" >&2
    exit 1
  fi
}

if ! command -v deb-toolkit >/dev/null; then
  install_deb_toolkit
fi
echo "ensure-deb-toolkit: deb-toolkit is $(command -v deb-toolkit)"

# <program>:<Debian package that has it>
missing=()
for tool in fakeroot:fakeroot dpkg-deb:dpkg dpkg-shlibdeps:dpkg-dev \
  readelf:binutils jq:jq openssl:openssl; do
  if ! command -v "${tool%%:*}" >/dev/null; then
    missing+=("${tool%%:*} (package ${tool#*:})")
  fi
done
if [[ ${#missing[@]} -gt 0 ]]; then
  echo "ensure-deb-toolkit: not in PATH: ${missing[*]}" >&2
  exit 1
fi
