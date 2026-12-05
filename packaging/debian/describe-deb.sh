#!/usr/bin/env bash
# Prints what a .deb holds: its control fields, and the mode, owner and path
# of each file.
#
# Usage: describe-deb.sh [--mask <text> <label>] ...
#                        [--mask-first <text> <label>] ... [--omit <path>] ...
#                        <file.deb>
#
# The output is the same for every build of the same package rule, so it can
# be compared with a file in the repository (the `expected` file next to the
# rule). To get that, it leaves out what a build is free to change:
#
#   - The Version, and that version in a relation field (Depends, Provides,
#     Replaces, ...), is printed as @VERSION@.
#   - The Architecture is printed as `any` unless it is `all`.
#   - A dependency on a package that installs a shared library (a lib*.so
#     file) is not printed. dpkg-shlibdeps computes those from the build
#     system, and their names change with the codename.
#     `Shared-Libraries: computed` shows that the package has such
#     dependencies.
#   - Installed-Size, Codename, the `Built from` line, file sizes and file
#     times are not printed.
#   - --mask prints each occurrence of <text> as <label>. A rule uses it for
#     a value that comes from the environment, such as a commit hash in a
#     file name. A --mask with an empty <text> does nothing.
#   - --mask-first does the same, before the version is printed as
#     @VERSION@. A rule uses it for a <text> that can have the version in it.
#   - --omit leaves out the file at <path>, and each directory that has
#     nothing else below it. A rule uses it for a file that is in the package
#     only when the environment asks for it.

set -euo pipefail

mask_texts=()
mask_labels=()
first_texts=()
first_labels=()
omits=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mask) mask_texts+=("$2"); mask_labels+=("$3"); shift 3 ;;
    --mask-first) first_texts+=("$2"); first_labels+=("$3"); shift 3 ;;
    --omit) omits+=("$2"); shift 2 ;;
    --*) echo "describe-deb: unknown option $1" >&2; exit 2 ;;
    *) break ;;
  esac
done
if [[ $# -ne 1 ]]; then
  echo "usage: $0 [--mask <text> <label>] ... [--mask-first <text> <label>] ... [--omit <path>] ... <file.deb>" >&2
  exit 2
fi
deb="$1"

field() {
  dpkg-deb -f "$deb" "$1"
}

version=$(field Version)
architecture=$(field Architecture)

out="Package: $(field Package)"$'\n'
out+="Version: ${version}"$'\n'
if [[ "$architecture" == all ]]; then
  out+="Architecture: all"$'\n'
else
  out+="Architecture: any"$'\n'
fi

kept=()
libraries=no
IFS=',' read -ra entries <<< "$(field Depends)"
for entry in "${entries[@]}"; do
  entry="${entry#"${entry%%[![:space:]]*}"}"
  entry="${entry%"${entry##*[![:space:]]}"}"
  name="${entry%%[[:space:](]*}"
  # With the same package installed for two architectures, dpkg-query wants
  # the architecture in the name.
  installed_files=$(dpkg-query -L "$name" 2>/dev/null \
    || dpkg-query -L "${name}:${architecture}" 2>/dev/null || true)
  if grep -Eq '/lib[^/]*\.so(\.[0-9.]+)?$' <<< "$installed_files"; then
    libraries=computed
  else
    kept+=("$entry")
  fi
done
if [[ ${#kept[@]} -gt 0 ]]; then
  joined=$(printf ', %s' "${kept[@]}")
  out+="Depends: ${joined:2}"$'\n'
fi
out+="Shared-Libraries: ${libraries}"$'\n'

for name in Pre-Depends Recommends Suggests Provides Replaces Breaks Conflicts; do
  value=$(field "$name")
  if [[ -n "$value" ]]; then
    out+="${name}: ${value}"$'\n'
  fi
done

for i in "${!first_texts[@]}"; do
  if [[ -n "${first_texts[i]}" ]]; then
    out="${out//"${first_texts[i]}"/"${first_labels[i]}"}"
  fi
done
out="${out//"$version"/@VERSION@}"

out+="Description:"
out+=$(field Description | sed -e '/^ *Built from /d' -e '/^ *$/d' -e 's/^ */ /')$'\n'

# `dpkg-deb -c` prints: mode owner size date time path [-> target]
out+="Files:"$'\n'
omitted=$(printf '%s\n' "${omits[@]}")
out+=$(dpkg-deb -c "$deb" \
  | awk -v omitted="$omitted" '
      BEGIN { n = split(omitted, paths, "\n"); for (i = 1; i <= n; i++) omit[paths[i]] = 1 }
      {
        path = substr($6, 2)
        if (path in omit) { left_out[path] = 1; next }
        line = $1 " " $2 " " path
        for (i = 7; i <= NF; i++) line = line " " $i
        lines[path] = line
      }
      END {
        # A directory that held only omitted files is left out too.
        for (path in left_out) {
          dir = path
          while (sub(/[^\/]+\/?$/, "", dir) && dir != "/") {
            used = 0
            for (other in lines)
              if (other != dir && index(other, dir) == 1) { used = 1; break }
            if (used) break
            delete lines[dir]
          }
        }
        for (path in lines) print lines[path]
      }' \
  | LC_ALL=C sort -k3)$'\n'

for i in "${!mask_texts[@]}"; do
  if [[ -n "${mask_texts[i]}" ]]; then
    out="${out//"${mask_texts[i]}"/"${mask_labels[i]}"}"
  fi
done
printf '%s' "$out"
