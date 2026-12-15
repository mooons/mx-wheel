#!/bin/bash
# Exercise real compilation and file operations, without talking to launchd or hardware.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/mx-wheel-test.XXXXXXXX")
trap 'rm -rf -- "$sandbox"' EXIT
export HOME="$sandbox/Test & <Wheel> User"
project="$sandbox/Source checkout"
folder="$HOME/Library/Application Support/MX Wheel"
plist="$HOME/Library/LaunchAgents/local.mx-wheel.plist"
mkdir -p "$project/scripts" "$project/src" "$HOME"
cp "$root/"{install.sh,uninstall.sh} "$project/"
cp -R "$root/launchd" "$project/"

# Define the stub inside the isolated copy, before any calls to launchctl.
cat > "$project/scripts/common.sh" <<'STUB'
launchctl() {
    case "$1" in
        print)
            if [[ "$2" == "gui/$EUID" ]]; then return 0; fi
            [[ -f "$HOME/loaded" ]] || return 113
            printf '\tprogram = %s\n' "$(cat "$HOME/loaded")"
            ;;
        bootstrap)
            if [[ -f "$HOME/fail-once" ]]; then rm "$HOME/fail-once"; return 5; fi
            [[ ! -f "$HOME/loaded" && "$2" == "gui/$EUID" && -f "$3" ]] || return 1
            plutil -extract ProgramArguments.0 raw "$3" > "$HOME/loaded"
            ;;
        bootout)
            [[ "$2" == "gui/$EUID/local.mx-wheel" ]] || return 1
            rm "$HOME/loaded"
            ;;
        *) return 1 ;;
    esac
}
STUB
cat "$root/scripts/common.sh" >> "$project/scripts/common.sh"
cat > "$project/src/mx-wheel.m" <<'STUB'
#include <stdlib.h>
#include <string.h>
int main(int argc, char **argv) {
    if (argc != 2 || strcmp(argv[1], "reset")) return 64;
    const char *code = getenv("TEST_RESET");
    return code ? atoi(code) : 0;
}
STUB

expect_failure() {
    if "$@" > "$sandbox/error" 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi
}
check_installed() {
    test -x "$folder/mx-wheel" && test -x "$folder/uninstall.sh" || return 1
    cmp "$folder/installation.plist" "$plist"
    [[ $(cat "$HOME/loaded") == "$folder/mx-wheel" ]]
    [[ $(plutil -extract ProgramArguments raw "$plist") == 2 ]]
    [[ $(plutil -extract ProgramArguments.1 raw "$plist") == agent ]]
}
cd "$sandbox"
"$project/uninstall.sh"
touch "$HOME/fail-once"
expect_failure "$project/install.sh"
[[ ! -e "$folder" && ! -e "$plist" && ! -e "$HOME/loaded" ]]
"$project/install.sh"
check_installed
# A build failure should leave the loaded copy in place.
mv "$project/src/mx-wheel.m" "$project/src/saved.m"
expect_failure "$project/install.sh"
mv "$project/src/saved.m" "$project/src/mx-wheel.m"
check_installed
echo state > "$folder/connections.plist"
echo keep > "$folder/notes.txt"
"$project/install.sh"
check_installed
grep -qx state "$folder/connections.plist"
# Simulate an update that fails to load, then verify the previous job is restored.
touch "$HOME/fail-once"
echo '# Update' >> "$project/uninstall.sh"
expect_failure "$project/install.sh"
check_installed
if grep -q '^# Update' "$folder/uninstall.sh"; then exit 1; fi
echo changed >> "$plist"
expect_failure "$project/uninstall.sh"
expect_failure "$project/install.sh"
cp "$folder/installation.plist" "$plist"
check_installed
TEST_RESET=1 expect_failure "$folder/uninstall.sh"
[[ ! -e "$HOME/loaded" && -x "$folder/mx-wheel" && -f "$plist" ]]
grep -qx state "$folder/connections.plist"
TEST_RESET=2 "$folder/uninstall.sh"
[[ ! -e "$folder/mx-wheel" && ! -e "$plist" && ! -e "$folder/connections.plist" ]]
grep -qx keep "$folder/notes.txt"
"$project/uninstall.sh"
echo unrelated > "$plist"
expect_failure "$project/install.sh"
expect_failure "$project/uninstall.sh"
grep -qx unrelated "$plist"
rm "$plist"
ln -s "$folder/notes.txt" "$folder/mx-wheel"
expect_failure "$project/install.sh"
expect_failure "$project/uninstall.sh"
grep -qx keep "$folder/notes.txt"
rm "$folder/mx-wheel" "$folder/notes.txt"
"$project/install.sh"
"$project/uninstall.sh"
[[ ! -e "$folder" && ! -e "$plist" && ! -e "$HOME/loaded" ]]
echo "Installer and uninstaller tests passed."
