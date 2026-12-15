#!/bin/bash
set -euo pipefail
[[ $# == 0 ]] || { echo "Usage: ./uninstall.sh" >&2; exit 64; }
root=$(cd "$(dirname "$0")" && pwd -P)
source "$root/scripts/common.sh"

if [[ ! -e "$receipt" && ! -e "$plist" && ! -e "$tool" && $loaded == false ]]; then
    echo "MX Wheel is already uninstalled."
    exit 0
fi
check_installation
[[ -x "$tool" ]] || fail "The helper is missing. Reinstall it before uninstalling."
if $loaded; then launchctl bootout "$service"; fi

# Reset while the helper and its per-connection restore data are still available.
result=0
"$tool" reset || result=$?
if (( result != 0 && result != 2 )); then
    fail "Could not reset every mouse. Files kept. Reconnect the mouse and rerun this uninstaller."
fi

rm -f -- "$plist" "$folder/connections.plist"
for item in "${managed[@]}"; do rm -f -- "$folder/$item"; done
rmdir "$folder/scripts" "$folder" 2>/dev/null || true
echo "Uninstalled MX Wheel."
