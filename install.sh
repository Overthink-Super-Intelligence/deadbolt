#!/bin/bash
# Installs (or updates) Deadbolt. Usage: sudo ./install.sh
set -euo pipefail
cd "$(dirname "$0")"
if [[ $EUID -ne 0 ]]; then exec sudo "$0" "$@"; fi

SUPPORT="/Library/Application Support/Deadbolt"
DAEMON_PLIST=/Library/LaunchDaemons/com.deadbolt.daemon.plist
AGENT_PLIST=/Library/LaunchAgents/com.deadbolt.agent.plist
USER_NAME="${SUDO_USER:-$(stat -f %Su /dev/console)}"
USER_ID="$(id -u "$USER_NAME")"

if grep -q '"active" : true' "$SUPPORT/state.json" 2>/dev/null; then
  echo "A block is running — Deadbolt can't be reinstalled until the timer ends."; exit 1
fi

# Deadbolt used to be called MacBlock. Remove that install if it's still here.
OLD_SUPPORT="/Library/Application Support/MacBlock"
if [[ -e "$OLD_SUPPORT" || -e /Library/LaunchDaemons/com.macblock.daemon.plist ]]; then
  if grep -q '"active" : true' "$OLD_SUPPORT/state.json" 2>/dev/null; then
    echo "A MacBlock block is still running — wait for it to end, then run this again."; exit 1
  fi
  echo "==> Removing the old MacBlock install"
  launchctl bootout system/com.macblock.daemon 2>/dev/null || true
  launchctl bootout "gui/$USER_ID/com.macblock.agent" 2>/dev/null || true
  chflags -R noschg "$OLD_SUPPORT" /Library/LaunchDaemons/com.macblock.daemon.plist /Library/LaunchAgents/com.macblock.agent.plist 2>/dev/null || true
  rm -rf "$OLD_SUPPORT" /Library/LaunchDaemons/com.macblock.daemon.plist /Library/LaunchAgents/com.macblock.agent.plist \
         /Applications/MacBlock.app /usr/local/bin/macblockctl /var/log/macblock.log
  sed -i '' '/^# >>> MacBlock/,/^# <<< MacBlock/d' /private/etc/hosts
fi

echo "==> Building"
sudo -u "$USER_NAME" ./build.sh

echo "==> Stopping old copies"
launchctl bootout system/com.deadbolt.daemon 2>/dev/null || true
launchctl bootout "gui/$USER_ID/com.deadbolt.agent" 2>/dev/null || true
chflags -R noschg "$SUPPORT" "$DAEMON_PLIST" "$AGENT_PLIST" 2>/dev/null || true

echo "==> Installing helper to $SUPPORT"
mkdir -p "$SUPPORT"
rm -rf "$SUPPORT/DeadboltAgent.app"
cp build/deadboltd "$SUPPORT/deadboltd"
cp -R build/DeadboltAgent.app "$SUPPORT/"
chown -R root:wheel "$SUPPORT"
chmod 755 "$SUPPORT" "$SUPPORT/deadboltd"

cat > "$DAEMON_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.deadbolt.daemon</string>
  <key>ProgramArguments</key><array><string>$SUPPORT/deadboltd</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/var/log/deadbolt.log</string>
  <key>StandardErrorPath</key><string>/var/log/deadbolt.log</string>
</dict></plist>
PLIST

cat > "$AGENT_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.deadbolt.agent</string>
  <key>ProgramArguments</key><array><string>$SUPPORT/DeadboltAgent.app/Contents/MacOS/DeadboltAgent</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>StandardOutPath</key><string>/tmp/deadbolt-agent.log</string>
  <key>StandardErrorPath</key><string>/tmp/deadbolt-agent.log</string>
</dict></plist>
PLIST
chown root:wheel "$DAEMON_PLIST" "$AGENT_PLIST"
chmod 644 "$DAEMON_PLIST" "$AGENT_PLIST"

echo "==> Starting"
launchctl bootstrap system "$DAEMON_PLIST"
launchctl bootstrap "gui/$USER_ID" "$AGENT_PLIST" 2>/dev/null || launchctl kickstart -k "gui/$USER_ID/com.deadbolt.agent"

echo "==> Installing Deadbolt.app and deadboltctl"
rm -rf /Applications/Deadbolt.app
cp -R build/Deadbolt.app /Applications/
chown -R "$USER_NAME":staff /Applications/Deadbolt.app
mkdir -p /usr/local/bin
ln -sf "$PWD/build/deadboltctl" /usr/local/bin/deadboltctl

echo
echo "Done. Open /Applications/Deadbolt.app to start a block."
echo "The first time a block checks your browsers, macOS will ask to let"
echo "DeadboltAgent control Safari/Chrome — click Allow, or those browsers get closed."
