#!/usr/bin/env bash
# Prints an overview of a set of packages, from the output of describe-deb.sh
# for each of them.
#
# Usage: summarize-debs.sh <listing> ...
#
# It prints three lists:
#
#   - The packages, with the number of files of each.
#   - Each dependency on a mina-* package that no package of the set has as
#     its name or in its Provides.
#   - Each pair of packages that install a file at the same path, when neither
#     has the other in its Conflicts, Replaces or Breaks. dpkg stops the
#     installation of the second package of such a pair.
#
# The output is compared with a file in the repository, so a change in one of
# the lists shows in review.

set -euo pipefail

declare -A architecture depends provides relations file_count owners
names=()

# Prints the package names of a relation field, one for each line.
names_of() {
  local entry
  local -a entries
  IFS=',' read -ra entries <<< "$1"
  for entry in "${entries[@]}"; do
    entry="${entry#"${entry%%[![:space:]]*}"}"
    if [[ -n "$entry" ]]; then
      echo "${entry%%[[:space:](]*}"
    fi
  done
}

for listing in "$@"; do
  name=""
  in_files=0
  while IFS= read -r line; do
    if [[ "$in_files" -eq 1 ]]; then
      read -r mode _ path _ <<< "$line"
      if [[ "$mode" != d* ]]; then
        file_count[$name]=$((file_count[$name] + 1))
        owners[$path]+="${name} "
      fi
      continue
    fi
    case "$line" in
      "Package: "*)
        name="${line#Package: }"
        names+=("$name")
        file_count[$name]=0
        ;;
      "Architecture: "*) architecture[$name]="${line#Architecture: }" ;;
      "Depends: "*) depends[$name]="${line#Depends: }" ;;
      "Provides: "*) provides[$name]="${line#Provides: }" ;;
      "Replaces: "*|"Breaks: "*|"Conflicts: "*)
        relations[$name]+="${line#*: }, " ;;
      "Files:") in_files=1 ;;
    esac
  done < "$listing"
done

mapfile -t names < <(printf '%s\n' "${names[@]}" | LC_ALL=C sort)

# The names a package is known by: its own, and those it provides.
declare -A known_as
for name in "${names[@]}"; do
  known_as[$name]="${name} $(names_of "${provides[$name]:-}" | tr '\n' ' ')"
done

echo "Packages:"
for name in "${names[@]}"; do
  echo "  ${name} (${architecture[$name]}): ${file_count[$name]} files"
done

echo
echo "Dependencies on a mina package that no package here provides:"
for name in "${names[@]}"; do
  while IFS= read -r dep; do
    [[ "$dep" == mina-* ]] || continue
    found=0
    for other in "${names[@]}"; do
      if [[ " ${known_as[$other]} " == *" ${dep} "* ]]; then
        found=1
        break
      fi
    done
    if [[ "$found" -eq 0 ]]; then
      echo "  ${name} -> ${dep}"
    fi
  done < <(names_of "${depends[$name]:-}")
done

# Returns 0 if package $1 names package $2 in Conflicts, Replaces or Breaks.
declares() {
  local related known
  while IFS= read -r related; do
    for known in ${known_as[$2]}; do
      if [[ "$related" == "$known" ]]; then
        return 0
      fi
    done
  done < <(names_of "${relations[$1]:-}")
  return 1
}

declare -A shared first_path
while IFS= read -r path; do
  read -ra pkgs <<< "${owners[$path]}"
  for ((i = 0; i < ${#pkgs[@]}; i++)); do
    for ((j = i + 1; j < ${#pkgs[@]}; j++)); do
      if [[ "${pkgs[i]}" < "${pkgs[j]}" ]]; then
        pair="${pkgs[i]} ${pkgs[j]}"
      else
        pair="${pkgs[j]} ${pkgs[i]}"
      fi
      shared[$pair]=$((${shared[$pair]:-0} + 1))
      if [[ -z "${first_path[$pair]:-}" ]]; then
        first_path[$pair]="$path"
      fi
    done
  done
done < <(printf '%s\n' "${!owners[@]}" | LC_ALL=C sort)

echo
echo "Packages that install the same file, with no Conflicts, Replaces or Breaks:"
while IFS= read -r pair; do
  [[ -n "$pair" ]] || continue
  read -r a b <<< "$pair"
  if ! declares "$a" "$b" && ! declares "$b" "$a"; then
    echo "  ${a} and ${b}: ${shared[$pair]} files, the first is ${first_path[$pair]}"
  fi
done < <(printf '%s\n' "${!shared[@]}" | LC_ALL=C sort)
