# Shared by the installer and the installed uninstaller. Use macOS system tools.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
fail() { printf 'MX Wheel: %s\n' "$*" >&2; exit 1; }

[[ $(uname -s) == Darwin ]] || fail "This helper runs on macOS."
[[ $EUID != 0 ]] || fail "Run as your logged-in user, without sudo."
[[ $HOME == /* && $HOME != / ]] || fail "Expected an absolute home directory."
label=local.mx-wheel
domain="gui/$EUID"
service="$domain/$label"
support="$HOME/Library/Application Support"
folder="$support/MX Wheel"
agent_dir="$HOME/Library/LaunchAgents"
plist="$agent_dir/$label.plist"
receipt="$folder/installation.plist"
tool="$folder/mx-wheel"
managed=(mx-wheel uninstall.sh scripts/common.sh installation.plist)
launchctl print "$domain" >/dev/null 2>&1 || fail "Run in a logged-in macOS desktop session."

# Never follow a symlink into an unrelated install or remove a same-named job.
for item in "$folder" "$folder/scripts" "$tool" "$folder/uninstall.sh" "$folder/scripts/common.sh" \
            "$receipt" "$folder/connections.plist" "$plist"; do
    [[ ! -L "$item" ]] || fail "Refusing to follow symlink $item"
done
for item in "$tool" "$folder/uninstall.sh" "$folder/scripts/common.sh" "$receipt" "$folder/connections.plist" "$plist"; do
    [[ ! -e "$item" || -f "$item" ]] || fail "Expected a regular file at $item"
done
loaded=false
if job_info=$(launchctl print "$service" 2>/dev/null); then
    loaded=true
    program=$(sed -n 's/^[[:space:]]*program = //p' <<<"$job_info")
    [[ $program == "$tool" ]] || fail "Another job uses $label."
fi

check_installation() {
    [[ -f "$receipt" ]] || fail "No MX Wheel installation receipt. Leaving existing files and jobs untouched."
    [[ $(plutil -extract Label raw "$receipt") == "$label" &&
       $(plutil -extract ProgramArguments.0 raw "$receipt") == "$tool" &&
       $(plutil -extract ProgramArguments.1 raw "$receipt") == agent ]] ||
        fail "The installation receipt does not match this account."
    if [[ -e "$plist" ]]; then
        cmp -s "$receipt" "$plist" || fail "LaunchAgent differs from the installed copy. Review $plist first."
    fi
}
