#!/usr/bin/env bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
server_source="$project_root/src/mod_homebrew_gm.cpp"
addon_root="$project_root/client/HomebrewGM"
expected_version="1.0.1"

fail()
{
    echo "FAIL: $*" >&2
    exit 1
}

for command in rg unzip zip sha256sum; do
    command -v "$command" >/dev/null || fail "required command is unavailable: $command"
done

rg -q --fixed-strings 'char const* const kProtocolVersion = "2";' "$server_source" ||
    fail "server protocol is not 2"
rg -q --fixed-strings 'local PROTOCOL = "2"' "$addon_root/HomebrewGM_Comm.lua" ||
    fail "client protocol is not 2"
rg -q --fixed-strings "## Version: $expected_version" "$addon_root/HomebrewGM.toc" ||
    fail "TOC version is not $expected_version"
rg -q --fixed-strings "Homebrew GM $expected_version" "$addon_root/HomebrewGM.lua" ||
    fail "Lua version is not $expected_version"
rg -q --fixed-strings '## Title: Homebrew GM by PMZFX' "$addon_root/HomebrewGM.toc" ||
    fail "TOC publisher branding is missing"
rg -q --fixed-strings '## Author: PMZFX' "$addon_root/HomebrewGM.toc" ||
    fail "TOC author is not PMZFX"

if rg -n 'BotAutonomyDirector|sBotAutonomyDirector|Homebrew Azeroth' \
    "$project_root/src" "$addon_root"; then
    fail "private Homebrew dependencies or branding remain in public runtime files"
fi

if command -v luajit >/dev/null; then
    HGM_COMM="$addon_root/HomebrewGM_Comm.lua" HGM_UI="$addon_root/HomebrewGM.lua" \
        luajit -e 'assert(loadfile(os.getenv("HGM_COMM"))); assert(loadfile(os.getenv("HGM_UI")))'
elif command -v lua >/dev/null; then
    HGM_COMM="$addon_root/HomebrewGM_Comm.lua" HGM_UI="$addon_root/HomebrewGM.lua" \
        lua -e 'assert(loadfile(os.getenv("HGM_COMM"))); assert(loadfile(os.getenv("HGM_UI")))'
else
    fail "Lua or LuaJIT is required to validate addon syntax"
fi

bash -n "$project_root/scripts/package-addon.sh"
temporary="$(mktemp -d "${TMPDIR:-/tmp}/homebrew-gm-test.XXXXXX")"
trap 'rm -rf -- "$temporary"' EXIT

SOURCE_DATE_EPOCH=1786161600 "$project_root/scripts/package-addon.sh" "$temporary/one" >/dev/null
SOURCE_DATE_EPOCH=1786161600 "$project_root/scripts/package-addon.sh" "$temporary/two" >/dev/null
first="$temporary/one/HomebrewGM-$expected_version.zip"
second="$temporary/two/HomebrewGM-$expected_version.zip"
[[ "$(sha256sum "$first" | cut -d' ' -f1)" == "$(sha256sum "$second" | cut -d' ' -f1)" ]] ||
    fail "addon archives are not reproducible"

expected_files=$'HomebrewGM/HomebrewGM.lua\nHomebrewGM/HomebrewGM.toc\nHomebrewGM/HomebrewGM_Comm.lua\nHomebrewGM/LICENSE.txt'
actual_files="$(unzip -Z1 "$first" | LC_ALL=C sort)"
[[ "$actual_files" == "$expected_files" ]] || fail "addon archive contains unexpected files"

echo "HomebrewGM release checks passed."
