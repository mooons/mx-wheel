#!/bin/bash
set -euo pipefail
[[ $# == 0 ]] || { echo "Usage: ./install.sh" >&2; exit 64; }
root=$(cd "$(dirname "$0")" && pwd -P)
source "$root/scripts/common.sh"

update=false
if [[ -e "$receipt" || -e "$plist" || -e "$tool" || -e "$folder/connections.plist" || $loaded == true ||
      -e "$folder/uninstall.sh" || -e "$folder/scripts/common.sh" ]]; then
    check_installation
    update=true
fi
xcrun --sdk macosx --find clang >/dev/null 2>&1 ||
    fail "Install Apple's Command Line Tools with xcode-select --install, then retry."

mkdir -p "$support" "$agent_dir"
stage=$(mktemp -d "$support/.mx-wheel.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir "$stage/scripts" "$stage/old" "$stage/old/scripts"
echo "Building MX Wheel for $(uname -m)…"
xcrun --sdk macosx clang -O2 -Wall -fobjc-arc -framework Foundation -framework IOKit \
    "$root/src/mx-wheel.m" -o "$stage/mx-wheel"
install -m 700 "$root/uninstall.sh" "$stage/uninstall.sh"
install -m 600 "$root/scripts/common.sh" "$stage/scripts/common.sh"
plutil -insert ProgramArguments.0 -string "$tool" -o "$stage/installation.plist" \
    "$root/launchd/local.mx-wheel.plist.in"
plutil -lint -s "$stage/installation.plist"

# Build and verify first. Keep the old helper, job and connection state usable on update.
if $update; then
    for item in "${managed[@]}"; do
        if [[ -f "$folder/$item" ]]; then cp -p "$folder/$item" "$stage/old/$item"; fi
    done
    if [[ -f "$plist" ]]; then cp -p "$plist" "$stage/old/job"; fi
fi
mkdir -p "$folder/scripts"
rollback() {
    trap - ERR INT TERM
    set +e
    echo "Installation failed. Restoring previous files." >&2
    for item in "${managed[@]}"; do
        if [[ -f "$stage/old/$item" ]]; then
            cp -p "$stage/old/$item" "$folder/$item"
        else
            rm -f "$folder/$item"
        fi
    done
    if [[ -f "$stage/old/job" ]]; then cp -p "$stage/old/job" "$plist"; else rm -f "$plist"; fi
    if $loaded; then launchctl bootstrap "$domain" "$plist"; fi
    rmdir "$folder/scripts" "$folder" 2>/dev/null
    exit 1
}
if $loaded; then launchctl bootout "$service"; fi
trap rollback ERR INT TERM
for item in "${managed[@]}"; do mv -f "$stage/$item" "$folder/$item"; done
install -m 600 "$receipt" "$plist"
launchctl bootstrap "$domain" "$plist"
trap - ERR INT TERM
printf 'Installed MX Wheel. Check connected mice in a few seconds with\n  "%s" status\n' "$tool"
