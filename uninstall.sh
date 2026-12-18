#!/bin/bash
# Removes Deadbolt. Refuses while a block is running. Usage: sudo ./uninstall.sh
set -euo pipefail
if [[ $EUID -ne 0 ]]; then exec sudo "$0" "$@"; fi
SUPPORT="/Library/Application Support/Deadbolt"
if grep -q '"active" : true' "$SUPPORT/state.json" 2>/dev/null; then
  echo "A block is running — Deadbolt can't be uninstalled until the timer ends."; exit 1
fi
USER_ID="$(id -u "${SUDO_USER:-$(stat -f %Su /dev/console)}")"
launchctl bootout system/com.deadbolt.daemon 2>/dev/null || true
launchctl bootout "gui/$USER_ID/com.deadbolt.agent" 2>/dev/null || true
chflags -R noschg "$SUPPORT" /Library/LaunchDaemons/com.deadbolt.daemon.plist /Library/LaunchAgents/com.deadbolt.agent.plist 2>/dev/null || true
rm -rf "$SUPPORT" /Library/LaunchDaemons/com.deadbolt.daemon.plist /Library/LaunchAgents/com.deadbolt.agent.plist /Applications/Deadbolt.app /usr/local/bin/deadboltctl
# Remove any leftover hosts entries.
sed -i '' -e '/^# >>> Deadbolt/,/^# <<< Deadbolt/d' -e '/^# >>> MacBlock/,/^# <<< MacBlock/d' /private/etc/hosts
dscacheutil -flushcache; killall -HUP mDNSResponder 2>/dev/null || true
echo "Deadbolt removed."
