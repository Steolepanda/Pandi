#!/bin/zsh
# Builds Pandi for iOS and installs it on a USB-connected iPhone.
#
# Normal path: an automatically signed build with the App Group, using
# DEVELOPMENT_TEAM from Config/LocalSigning.xcconfig.
#
# Fallback (--local-profile): signs an unsigned build with an existing team
# wildcard profile on this Mac. Use it when Xcode cannot reach the developer
# portal (for example, an unaccepted Program License Agreement). That build
# has no App Group, so the app and keyboard do not share progress.
#
#   Tools/install_ios_device.sh [--local-profile] [device-udid]
set -euo pipefail

cd "${0:A:h}/.."
MODE=automatic
if [[ "${1:-}" == "--local-profile" ]]; then MODE=local; shift; fi

DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/connected/ && /physical/ {for (i = 1; i <= NF; i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) print $i}' | head -1)}"
[[ -n "$DEVICE" ]] || { echo "No connected iPhone found. Plug it in, unlock it, and trust this Mac." >&2; exit 1; }

TEAM="$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' Config/LocalSigning.xcconfig 2>/dev/null | tail -1)"
[[ -n "$TEAM" ]] || { echo "Set DEVELOPMENT_TEAM in Config/LocalSigning.xcconfig." >&2; exit 1; }

DERIVED=build/DerivedData
APP="$DERIVED/Build/Products/Debug-iphoneos/Pandi.app"
EXT="$APP/PlugIns/PandiKeyboard.appex"

if [[ "$MODE" == automatic ]]; then
  xcodebuild -project Pandi.xcodeproj -scheme PandiIOS -configuration Debug \
    -destination "id=$DEVICE" -derivedDataPath "$DERIVED" -allowProvisioningUpdates build
else
  xcodebuild -project Pandi.xcodeproj -scheme PandiIOS -configuration Debug \
    -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED" CODE_SIGNING_ALLOWED=NO build

  PROFILE=""
  for candidate in ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.mobileprovision(N) \
                   ~/Library/MobileDevice/Provisioning\ Profiles/*.mobileprovision(N); do
    decoded="$(security cms -D -i "$candidate" 2>/dev/null)" || continue
    if grep -q "<string>$TEAM\.\*</string>" <<< "$decoded" && grep -q "$DEVICE" <<< "$decoded"; then
      PROFILE="$candidate"; break
    fi
  done
  [[ -n "$PROFILE" ]] || { echo "No wildcard profile for team $TEAM that includes $DEVICE." >&2; exit 1; }

  IDENTITY="$(security find-identity -v -p codesigning | awk -v team="$TEAM" '/Apple Development/ {print $2; exit}')"
  [[ -n "$IDENTITY" ]] || { echo "No Apple Development signing identity found." >&2; exit 1; }

  ENTITLEMENTS_DIR="$(mktemp -d)"
  trap 'rm -rf "$ENTITLEMENTS_DIR"' EXIT
  for name in app:com.pandi.ios ext:com.pandi.ios.keyboard; do
    cat > "$ENTITLEMENTS_DIR/${name%%:*}.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>$TEAM.${name#*:}</string>
<key>com.apple.developer.team-identifier</key><string>$TEAM</string>
<key>get-task-allow</key><true/>
</dict></plist>
EOF
  done

  cp "$PROFILE" "$EXT/embedded.mobileprovision"
  cp "$PROFILE" "$APP/embedded.mobileprovision"
  codesign -f -s "$IDENTITY" --entitlements "$ENTITLEMENTS_DIR/ext.plist" "$EXT"
  codesign -f -s "$IDENTITY" --entitlements "$ENTITLEMENTS_DIR/app.plist" "$APP"
  codesign --verify --deep --strict "$APP"
fi

xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" com.pandi.ios
