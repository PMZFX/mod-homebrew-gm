#!/usr/bin/env bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
addon_source="$project_root/client/HomebrewGM"
dist_dir="${1:-$project_root/dist}"
source_date_epoch="${SOURCE_DATE_EPOCH:-1786161600}"
version="$(sed -n 's/^## Version:[[:space:]]*//p' "$addon_source/HomebrewGM.toc")"

if [[ -z "$version" ]]; then
    echo "Could not read the addon version from HomebrewGM.toc." >&2
    exit 1
fi

for required in HomebrewGM.toc HomebrewGM_Comm.lua HomebrewGM.lua LICENSE.txt; do
    if [[ ! -f "$addon_source/$required" ]]; then
        echo "Missing addon file: $required" >&2
        exit 1
    fi
done

temporary="$(mktemp -d "${TMPDIR:-/tmp}/homebrew-gm-package.XXXXXX")"
trap 'rm -rf -- "$temporary"' EXIT

mkdir -p "$temporary/HomebrewGM" "$dist_dir"
for file in HomebrewGM.toc HomebrewGM_Comm.lua HomebrewGM.lua LICENSE.txt; do
    cp "$addon_source/$file" "$temporary/HomebrewGM/$file"
    touch -d "@$source_date_epoch" "$temporary/HomebrewGM/$file"
done
touch -d "@$source_date_epoch" "$temporary/HomebrewGM"

archive="$dist_dir/HomebrewGM-$version.zip"
rm -f -- "$archive"
(
    cd "$temporary"
    LC_ALL=C find HomebrewGM -type f -print | LC_ALL=C sort |
        zip -X -9 "$archive" -@
)

echo "$archive"
