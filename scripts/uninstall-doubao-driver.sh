#!/bin/zsh
set -euo pipefail

DESTINATION="/Library/Audio/Plug-Ins/HAL/MiRemoteV2ch.driver"

if [[ "${EUID}" -ne 0 ]]; then
  exec sudo "$0" "$@"
fi

if [[ ! -d "$DESTINATION" && ! -L "$DESTINATION" ]]; then
  print "Driver is not installed: $DESTINATION"
  exit 0
fi

DRIVER_PLIST="$DESTINATION/Contents/Info.plist"
if [[ -L "$DESTINATION" || -L "$DRIVER_PLIST" || ! -f "$DRIVER_PLIST" ]] || \
   [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$DRIVER_PLIST" 2>/dev/null || true)" != "com.hd838a.MiRemoteV2ch" ]]; then
  print -u2 "Refusing to remove unverified path: $DESTINATION"
  exit 1
fi

rm -rf -- "$DESTINATION"
# The driver is already gone; a failed audio-service restart must not abort
# the script after the real work succeeded.
restart_audio_service() {
  if ! pgrep -qx coreaudiod; then
    print "The system audio service is not running; no restart was needed."
  elif killall coreaudiod; then
    print "Restarted the system audio service."
  else
    print "The driver was removed but the system audio service could not be restarted; restart your Mac to finish."
  fi
}
restart_audio_service
print "Removed: $DESTINATION"
