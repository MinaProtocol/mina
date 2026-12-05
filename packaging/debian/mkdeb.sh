#!/usr/bin/env bash
# Builds one .deb from files that a dune rule has already built.
#
# Usage:
#   mkdeb.sh --output <file.deb> --deb-toolkit <program> --defaults <file.json>
#            --package <name> --version <version>
#            --architecture <arch> --description <text>
#            [--depends <extra Depends>] [--suggests <pkgs>] [--provides <pkgs>]
#            [--replaces <pkgs>] [--breaks <pkgs>] [--conflicts <pkgs>]
#            [--base-name <name>] [--githash <hash>] [--buildurl <url>]
#            [--symlink <path>:<target>] [--dir <directory>]
#            [--tree <archive.tar>:<directory>]
#            <source>:<destination> ... [--into <directory> <source> ...]
#
# <source>:<destination> installs <source> at <destination>. After
# --into <directory>, a <source> on its own is installed in <directory> under
# its own name, and a <source> that is a directory has each of its files
# installed there. --tree installs every file of a tar archive below
# <directory>, at the path it has in the archive. An ELF file or a script
# starting with #! is installed with mode 0755, and anything else with 0644,
# whatever the mode of <source>. --symlink makes <path> a symbolic link to
# <target>, and --dir makes an empty directory. Directories have mode 0755.
#
# A package with no files is a metapackage: it holds only the control fields.
#
# deb-toolkit (MinaProtocol/mina-release-toolkit) writes the control file and
# builds the package. --deb-toolkit is the program to run, normally dune's
# %{bin:deb-toolkit}, and --defaults is its defaults file: the control fields
# that are the same for every package (Maintainer, Vendor, License, ...).
#
# --architecture is what the package must be built for, normally dune's
# %{architecture}: the target of the compiler that built the binaries. Every
# ELF file in the package is checked against it, so a binary built for a
# different architecture fails the build instead of being packaged. A package
# of --architecture all may hold no ELF file at all.
#
# The shared libraries the binaries need are found by dpkg-shlibdeps, from the
# libraries installed where the build runs. So a package built on bookworm
# depends on bookworm's library packages, and one built on jammy on jammy's.
# --depends adds dependencies that are not shared libraries. Each library
# dependency must be met by what is installed where the build runs, and every
# versioned symbol a binary uses must be known there. So a binary built on a
# newer system than this one fails the build: the package could not be
# installed on the system it was built for.
#
# In --depends, --suggests, --provides, --replaces, --breaks and --conflicts,
# @VERSION@ stands for the --version of this package.
#
# --base-name is the package's name without a variant suffix. A package whose
# name has a suffix (mina-generic-instrumented) provides its base name
# (mina-generic) at its own version, so it satisfies what depends on that.
#
# --output must be named <package>_<version>_<architecture>.deb.
#
# Codename is the VERSION_CODENAME of /etc/os-release, which is where the
# library dependencies come from.
#
# Files are owned by root and dated 1970-01-01, so the same inputs give the
# same package.

set -euo pipefail

output="" package="" version="" architecture="" description=""
deb_toolkit="" defaults=""
depends="" suggests="" provides="" replaces="" breaks="" conflicts=""
githash="" buildurl="" into="" base_name=""
installs=() symlinks=() trees=() dirs=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output) output="$2"; shift 2 ;;
    --deb-toolkit) deb_toolkit="$2"; shift 2 ;;
    --defaults) defaults="$2"; shift 2 ;;
    --package) package="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    --architecture) architecture="$2"; shift 2 ;;
    --description) description="$2"; shift 2 ;;
    --depends) depends="$2"; shift 2 ;;
    --suggests) suggests="$2"; shift 2 ;;
    --provides) provides="$2"; shift 2 ;;
    --replaces) replaces="$2"; shift 2 ;;
    --breaks) breaks="$2"; shift 2 ;;
    --conflicts) conflicts="$2"; shift 2 ;;
    --base-name) base_name="$2"; shift 2 ;;
    --githash) githash="$2"; shift 2 ;;
    --buildurl) buildurl="$2"; shift 2 ;;
    --symlink) symlinks+=("$2"); shift 2 ;;
    --dir) dirs+=("$2"); shift 2 ;;
    --tree) trees+=("$2"); shift 2 ;;
    --into) into="$2"; shift 2 ;;
    --*) echo "mkdeb: unknown option $1" >&2; exit 2 ;;
    *:*) installs+=("$1"); shift ;;
    *)
      if [[ -z "$into" ]]; then
        echo "mkdeb: $1 has no destination; give <source>:<destination> or --into" >&2
        exit 2
      fi
      if [[ -d "$1" ]]; then
        while IFS= read -r f; do
          installs+=("${f}:${into%/}/$(basename "$f")")
        done < <(find "$1" -maxdepth 1 -type f | LC_ALL=C sort)
      else
        installs+=("$1:${into%/}/$(basename "$1")")
      fi
      shift ;;
  esac
done

for v in output deb_toolkit defaults package version architecture description; do
  if [[ -z "${!v}" ]]; then
    echo "mkdeb: --${v//_/-} is required" >&2
    exit 2
  fi
done

deb_file="${package}_${version}_${architecture}.deb"
if [[ "$(basename "$output")" != "$deb_file" ]]; then
  echo "mkdeb: --output is $(basename "$output"), but this package is ${deb_file}" >&2
  exit 2
fi

for v in depends suggests provides replaces breaks conflicts; do
  printf -v "$v" '%s' "${!v//@VERSION@/${version}}"
done

if [[ -n "$base_name" && "$base_name" != "$package" ]]; then
  provides="${base_name} (= ${version})${provides:+, ${provides}}"
fi

# The ELF machine names readelf prints for each Debian architecture.
case "$architecture" in
  amd64) elf_machine="Advanced Micro Devices X86-64" ;;
  arm64) elf_machine="AArch64" ;;
  all) elf_machine="" ;;
  *) echo "mkdeb: no Debian package architecture for '${architecture}'" >&2; exit 1 ;;
esac

# shellcheck disable=SC1091
codename=$(. /etc/os-release && echo "${VERSION_CODENAME:?}")

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
root="${work}/debian/${package}"
mkdir -p "${root}/DEBIAN"

elfs=()

# Installs the file $1 in the package at the path $2.
install_file() {
  local src="$1" dest="$2" magic mode machine
  magic=$(head -c 4 "$src" | tr -d '\0')
  mode=0644
  if [[ "$magic" == $'\x7fELF' || "$magic" == '#!'* ]]; then
    mode=0755
  fi
  if [[ -e "${root}${dest}" || -L "${root}${dest}" ]]; then
    echo "mkdeb: ${dest} is installed more than once" >&2
    exit 1
  fi
  install -D -m "$mode" "$src" "${root}${dest}"
  if [[ "$magic" == $'\x7fELF' ]]; then
    machine=$(readelf -h "$src" | sed -n 's/^ *Machine: *//p')
    if [[ -z "$elf_machine" || "$machine" != "$elf_machine" ]]; then
      echo "mkdeb: ${src} is built for '${machine}', not ${architecture}" >&2
      exit 1
    fi
    elfs+=("${root}${dest}")
  fi
}

for entry in "${installs[@]}"; do
  install_file "${entry%%:*}" "${entry#*:}"
done

tree_number=0
for entry in "${trees[@]}"; do
  tree_number=$((tree_number + 1))
  tree="${work}/tree-${tree_number}"
  mkdir "$tree"
  tar -xf "${entry%%:*}" -C "$tree"
  dest="${entry#*:}"
  while IFS= read -r f; do
    install_file "$f" "${dest%/}/${f#"${tree}/"}"
  done < <(find "$tree" -type f | LC_ALL=C sort)
done

for dir in "${dirs[@]}"; do
  mkdir -p "${root}${dir}"
done

for entry in "${symlinks[@]}"; do
  path="${entry%%:*}"
  if [[ -e "${root}${path}" || -L "${root}${path}" ]]; then
    echo "mkdeb: ${path} is installed more than once" >&2
    exit 1
  fi
  mkdir -p "$(dirname "${root}${path}")"
  ln -s "${entry#*:}" "${root}${path}"
done

find "$root" -type d -exec chmod 0755 {} +

shlib_depends=""
if [[ ${#elfs[@]} -gt 0 ]]; then
  : > "${work}/debian/control"
  shlib_depends=$(cd "$work" && dpkg-shlibdeps -O "${elfs[@]/#${work}\//}" \
    2> "${work}/shlibdeps.err" | sed -n 's/^shlibs:Depends=//p')
  cat "${work}/shlibdeps.err" >&2
  if grep -q 'unresolvable reference to symbol' "${work}/shlibdeps.err"; then
    echo "mkdeb: a binary uses library symbols that ${codename} does not have" >&2
    echo "mkdeb: the binaries were built for a newer system than ${codename}" >&2
    exit 1
  fi
fi
unmet=0
IFS=',' read -ra shlib_entries <<< "$shlib_depends"
for entry in "${shlib_entries[@]}"; do
  if [[ "$entry" =~ ^[[:space:]]*([^[:space:]]+)[[:space:]]*\(\>=[[:space:]]*([^\)]+)\) ]]; then
    dep="${BASH_REMATCH[1]}" min="${BASH_REMATCH[2]}"
    installed=$(dpkg-query -W -f='${Version}' "$dep" 2>/dev/null || true)
    if [[ -z "$installed" ]] || ! dpkg --compare-versions "$installed" ge "$min"; then
      echo "mkdeb: needs ${dep} (>= ${min}), but this system has ${installed:-none}" >&2
      unmet=1
    fi
  fi
done
if [[ "$unmet" -ne 0 ]]; then
  echo "mkdeb: the binaries were built for a newer system than ${codename}" >&2
  exit 1
fi
all_depends="${shlib_depends}${depends:+${shlib_depends:+, }${depends}}"

control_args=(
  --build-dir "$root"
  --output-dir "${work}/out"
  --defaults-file "$defaults"
  --package-name "$package"
  --version "$version"
  --codename "$codename"
  --architecture "$architecture"
  --description "$description"
  --githash "$githash"
  --buildurl "$buildurl"
)
if [[ -n "$all_depends" ]]; then
  control_args+=(--depends "$all_depends")
fi
if [[ -n "$suggests" ]]; then
  control_args+=(--suggested-depends "$suggests")
fi
if [[ -n "$provides" ]]; then
  control_args+=(--provides "$provides")
fi
if [[ -n "$replaces" ]]; then
  control_args+=(--replaces "$replaces")
fi
if [[ -n "$breaks" ]]; then
  control_args+=(--breaks "$breaks")
fi
if [[ -n "$conflicts" ]]; then
  control_args+=(--conflicts "$conflicts")
fi

# deb-toolkit runs `fakeroot dpkg-deb -Zgzip --build`. dpkg-deb gives every
# file that is newer than SOURCE_DATE_EPOCH that time, the control file
# included.
find "$root" -exec touch -h -d @0 {} +
if ! SOURCE_DATE_EPOCH=0 "$deb_toolkit" build "${control_args[@]}" \
  > "${work}/deb-toolkit.log" 2>&1; then
  cat "${work}/deb-toolkit.log" >&2
  echo "mkdeb: '${deb_toolkit} build' failed for ${deb_file}" >&2
  exit 1
fi
if [[ ! -f "${work}/out/${deb_file}" ]]; then
  cat "${work}/deb-toolkit.log" >&2
  echo "mkdeb: ${deb_toolkit} did not write ${deb_file}" >&2
  exit 1
fi
mv "${work}/out/${deb_file}" "$output"
