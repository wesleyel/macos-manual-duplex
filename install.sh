#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
TARGET_QUEUE=""
NEW_QUEUE=""
DISPLAY_NAME=""
FLIP_MODE="auto"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --target)
            TARGET_QUEUE="$2"
            shift 2
            ;;
        --name)
            NEW_QUEUE="$2"
            shift 2
            ;;
        --display-name)
            DISPLAY_NAME="$2"
            shift 2
            ;;
        --flip-mode)
            FLIP_MODE="$2"
            shift 2
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

if [[ $EUID -ne 0 ]]; then
    echo "Please run with sudo: sudo $0 $*" >&2
    exit 1
fi

if [[ -z "$TARGET_QUEUE" ]]; then
    TARGET_QUEUE=$(LC_ALL=C lpstat -d 2>/dev/null | sed -E 's/^.*:[[:space:]]*//' | tr -d '[:space:]' || true)
    if [[ -z "$TARGET_QUEUE" ]]; then
        TARGET_QUEUE=$(LC_ALL=C lpstat -p 2>/dev/null | head -n 1 | awk '{print $2}' || true)
    fi
fi

if [[ -z "$TARGET_QUEUE" ]]; then
    echo "Error: Could not detect target printer. Pass --target <printer_queue>." >&2
    exit 1
fi

SOURCE_PPD="/etc/cups/ppd/${TARGET_QUEUE}.ppd"
if [[ ! -f "$SOURCE_PPD" ]]; then
    echo "Error: Source PPD not found at $SOURCE_PPD" >&2
    exit 1
fi

if [[ -z "$NEW_QUEUE" ]]; then
    NEW_QUEUE="${TARGET_QUEUE}_ManualDuplex"
fi

if [[ -z "$DISPLAY_NAME" ]]; then
    CLEAN_NAME="${TARGET_QUEUE//_/ }"
    CLEAN_NAME="${CLEAN_NAME% Series}"
    DISPLAY_NAME="${CLEAN_NAME} (手动双面)"
fi

echo "Building latest driver binaries..."
rm -rf "$ROOT_DIR/build"
if [[ -n "${SUDO_USER:-}" ]]; then
    sudo -u "$SUDO_USER" "$ROOT_DIR/build.sh"
else
    "$ROOT_DIR/build.sh"
fi

echo "Installing Manual Duplex Driver for '$TARGET_QUEUE' -> '$NEW_QUEUE' ($DISPLAY_NAME)..."

# 1. Install CUPS backend (0700 root:wheel so CUPS runs it with privileges for -U and console UI fallback)
install -d -m 755 -o root -g wheel /usr/libexec/cups/backend
install -m 700 -o root -g wheel "$ROOT_DIR/build/manualduplex" /usr/libexec/cups/backend/manualduplex

# 2. Install Prompt GUI App & PPD directory
install -d -m 755 -o root -g wheel /Library/Printers/ManualDuplex/PPDs
rm -rf /Library/Printers/ManualDuplex/ManualDuplexPrompt.app
cp -R "$ROOT_DIR/build/ManualDuplexPrompt.app" /Library/Printers/ManualDuplex/ManualDuplexPrompt.app
chown -R root:wheel /Library/Printers/ManualDuplex/ManualDuplexPrompt.app
chmod -R a+rX /Library/Printers/ManualDuplex/ManualDuplexPrompt.app

# 3. Generate & validate PPD
PPD_DEST="/Library/Printers/ManualDuplex/PPDs/${NEW_QUEUE}.ppd"
/opt/homebrew/bin/python3 "$ROOT_DIR/make_ppd.py" \
    --source "$SOURCE_PPD" \
    --output "$PPD_DEST" \
    --flip-mode "$FLIP_MODE" 2>/dev/null || \
/usr/bin/python3 "$ROOT_DIR/make_ppd.py" \
    --source "$SOURCE_PPD" \
    --output "$PPD_DEST" \
    --flip-mode "$FLIP_MODE"
chown root:wheel "$PPD_DEST"
chmod 644 "$PPD_DEST"
cupstestppd "$PPD_DEST"

# 4. Prepare IPC directories (0777 without sticky bit so the GUI agent can unlink handled pending files)
install -d -m 755 -o root -g wheel "/Library/Application Support/ManualDuplex"
install -d -m 777 -o root -g wheel "/Library/Application Support/ManualDuplex/pending"
install -d -m 777 -o root -g wheel "/Library/Application Support/ManualDuplex/responses"
chmod 777 "/Library/Application Support/ManualDuplex/pending" "/Library/Application Support/ManualDuplex/responses"

# 5. Install and load LaunchAgent for the active GUI user
PLIST_DEST="/Library/LaunchAgents/com.local.manualduplex.ui.plist"
install -m 644 -o root -g wheel "$ROOT_DIR/Resources/com.local.manualduplex.ui.plist" "$PLIST_DEST"

CONSOLE_UID=$(/usr/bin/stat -f '%u' /dev/console 2>/dev/null || echo "")
if [[ -n "$CONSOLE_UID" && "$CONSOLE_UID" -gt 0 ]]; then
    launchctl bootout "gui/${CONSOLE_UID}/com.local.manualduplex.ui" >/dev/null 2>&1 || true
    launchctl bootstrap "gui/${CONSOLE_UID}" "$PLIST_DEST"
fi

# 6. Register CUPS printer queue
DEVICE_URI="manualduplex://${TARGET_QUEUE}"
lpadmin -p "$NEW_QUEUE" -E -v "$DEVICE_URI" -P "$PPD_DEST" -D "$DISPLAY_NAME" -L "Manual Duplex Wrapper -> $TARGET_QUEUE"
cupsenable "$NEW_QUEUE"
cupsaccept "$NEW_QUEUE"

echo ""
echo "Installation complete!"
echo "  Printer Queue : $NEW_QUEUE"
echo "  Display Name  : $DISPLAY_NAME"
echo "  Device URI    : $DEVICE_URI"
echo "  PPD           : $PPD_DEST"
lpstat -p "$NEW_QUEUE"
