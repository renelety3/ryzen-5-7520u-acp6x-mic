#!/bin/bash
# Replace ACPProbe with ACPCapture + install ACPMicPlugin on macOS Sequoia + OpenCore.
# Requires administrator privileges. Passwords are requested by sudo/macOS, never pasted into chat.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ESP=${ESP:-/Volumes/SYSTEM}
OC="$ESP/EFI/OC"
CFG="$OC/config.plist"
KEXTS="$OC/Kexts"
CAPTURE_NAME="ACPCapture.kext"
PROBE_NAME="ACPProbe.kext"
CAPTURE_SRC="$HERE/$CAPTURE_NAME"
CAPTURE_DST="$KEXTS/$CAPTURE_NAME"
PROBE_DST="$KEXTS/$PROBE_NAME"
PLUGIN_NAME="ACPMicPlugin.driver"
PLUGIN_SRC="$HERE/$PLUGIN_NAME"
HAL_DIR=${HAL_DIR:-/Library/Audio/Plug-Ins/HAL}
PLUGIN_DST="$HAL_DIR/$PLUGIN_NAME"
MODE=${1:-install}
BACKUP_ROOT=${BACKUP_ROOT:-"$HERE/backups"}

require_root() {
    [ "$(id -u)" -eq 0 ] || {
        echo "Run with: sudo bash \"$0\" ${1:-install}" >&2
        exit 1
    }
}

kickstart_coreaudio() {
    launchctl kickstart -k system/com.apple.audio.coreaudiod 2>/dev/null || true
}

restore_snapshot() {
    local snap=$1
    local name
    [ -f "$snap/config.plist" ] || { echo "No backup config in $snap" >&2; exit 1; }

    cp -p "$snap/config.plist" "$CFG"

    for name in "$CAPTURE_NAME" "$PROBE_NAME"; do
        rm -rf "$KEXTS/$name"
        if [ -d "$snap/$name" ]; then
            cp -R "$snap/$name" "$KEXTS/$name"
        fi
    done

    mkdir -p "$HAL_DIR"
    rm -rf "$PLUGIN_DST"
    if [ -d "$snap/$PLUGIN_NAME" ]; then
        cp -R "$snap/$PLUGIN_NAME" "$PLUGIN_DST"
        chown -R root:wheel "$PLUGIN_DST"
        chmod -R u+rwX,go+rX "$PLUGIN_DST"
    fi
    kickstart_coreaudio
    echo "Restored $snap"
}

require_root "$@"

if [ "$MODE" = restore ]; then
    [ $# -eq 2 ] || { echo "Usage: sudo bash $0 restore BACKUP_DIR" >&2; exit 2; }
    restore_snapshot "$2"
    exit 0
fi
if [ "$MODE" != install ]; then
    echo "Usage: sudo bash $0 [install]" >&2
    echo "       sudo bash $0 restore BACKUP_DIR" >&2
    exit 2
fi

[ -f "$CFG" ] || { echo "No OpenCore config at $CFG" >&2; exit 1; }
[ -f "$CAPTURE_SRC/Contents/MacOS/ACPCapture" ] || { echo "No built $CAPTURE_NAME at $CAPTURE_SRC" >&2; exit 1; }
[ -f "$CAPTURE_SRC/Contents/Info.plist" ] || { echo "No $CAPTURE_NAME Info.plist" >&2; exit 1; }
[ -f "$PLUGIN_SRC/Contents/MacOS/ACPMicPlugin" ] || { echo "No built $PLUGIN_NAME at $PLUGIN_SRC" >&2; exit 1; }
[ -f "$PLUGIN_SRC/Contents/Info.plist" ] || { echo "No $PLUGIN_NAME Info.plist" >&2; exit 1; }

STAMP=$(date +%Y%m%d-%H%M%S)
SNAP="$BACKUP_ROOT/acp-mic-$STAMP"
mkdir -p "$SNAP" "$KEXTS" "$HAL_DIR"
cp -p "$CFG" "$SNAP/config.plist"

if [ -d "$CAPTURE_DST" ]; then cp -R "$CAPTURE_DST" "$SNAP/$CAPTURE_NAME"; fi
if [ -d "$PROBE_DST" ]; then cp -R "$PROBE_DST" "$SNAP/$PROBE_NAME"; fi
if [ -d "$PLUGIN_DST" ]; then cp -R "$PLUGIN_DST" "$SNAP/$PLUGIN_NAME"; fi

SUCCESS=0
rollback_on_error() {
    if [ "$SUCCESS" -eq 0 ]; then
        echo "Error; restoring backup $SNAP" >&2
        restore_snapshot "$SNAP" || true
    fi
}
trap rollback_on_error ERR

# Replace temporary read-only probe with capture kext.
rm -rf "$PROBE_DST" "$CAPTURE_DST"
cp -R "$CAPTURE_SRC" "$CAPTURE_DST"

python3 - "$CFG" <<'PY'
import plistlib
import sys

path = sys.argv[1]
with open(path, 'rb') as f:
    config = plistlib.load(f)

kernel = config.setdefault('Kernel', {})
adds = kernel.setdefault('Add', [])

for name in ('ACPProbe.kext', 'ACPCapture.kext'):
    adds[:] = [entry for entry in adds if entry.get('BundlePath') != name]

adds.append({
    'Arch': 'Any',
    'BundlePath': 'ACPCapture.kext',
    'Comment': 'ACP6x PDM capture for Ryzen 5 7520U / AMD ACP6x',
    'Enabled': True,
    'ExecutablePath': 'Contents/MacOS/ACPCapture',
    'MaxKernel': '',
    'MinKernel': '24.0.0',
    'PlistPath': 'Contents/Info.plist',
})

with open(path, 'wb') as f:
    plistlib.dump(config, f)
PY

plutil -lint "$CFG" >/dev/null

# Install input-only CoreAudio HAL plugin; replace, don't merge an older version.
rm -rf "$PLUGIN_DST"
cp -R "$PLUGIN_SRC" "$PLUGIN_DST"
chown -R root:wheel "$PLUGIN_DST"
chmod -R u+rwX,go+rX "$PLUGIN_DST"
xattr -cr "$PLUGIN_DST" 2>/dev/null || true
codesign --force --sign - "$PLUGIN_DST"
codesign --verify --strict "$PLUGIN_DST"
kickstart_coreaudio

SUCCESS=1
trap - ERR

echo "Replaced read-only hardware check with $CAPTURE_NAME"
echo "Installed $PLUGIN_NAME as AMD ACP PDM Microphone"
echo "Backup: $SNAP"
echo "Reboot for OpenCore to inject ACPCapture."
echo "Then select AMD ACP PDM Microphone in System Settings > Sound > Input."
echo "Checks: kmutil showloaded | grep ACPCapture"
echo "Checks: ioreg -rc ACPCapture -w0 | grep -E 'writeBytes|dmaEnable|ticks'"
echo "Rollback: sudo bash \"$0\" restore \"$SNAP\""
