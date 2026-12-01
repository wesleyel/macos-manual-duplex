#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "Please run with sudo: sudo $0" >&2
    exit 1
fi

echo "Removing Manual Duplex CUPS queues..."
while IFS= read -r line; do
    queue=$(echo "$line" | awk '{print $3}' | tr -d ':')
    uri=$(echo "$line" | awk '{print $4}')
    if [[ "$uri" == manualduplex://* ]]; then
        echo "  Deleting printer queue: $queue"
        lpadmin -x "$queue" || true
    fi
done < <(LC_ALL=C lpstat -v 2>/dev/null | grep "manualduplex://" || true)

CONSOLE_UID=$(/usr/bin/stat -f '%u' /dev/console 2>/dev/null || echo "")
if [[ -n "$CONSOLE_UID" && "$CONSOLE_UID" -gt 0 ]]; then
    launchctl bootout "gui/${CONSOLE_UID}/com.local.manualduplex.ui" >/dev/null 2>&1 || true
fi

rm -f /Library/LaunchAgents/com.local.manualduplex.ui.plist
rm -f /usr/libexec/cups/backend/manualduplex
rm -rf /Library/Printers/ManualDuplex
rm -rf "/Library/Application Support/ManualDuplex"

echo "Manual Duplex Driver uninstalled."
