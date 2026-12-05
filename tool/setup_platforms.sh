#!/usr/bin/env bash
# Generates the native platform folders (android, ios, windows, macos, linux)
# with `flutter create` and applies the VMPP-specific patches
# (permissions, app name, Android TV support, casting, file access).
#
# Usage:  bash tool/setup_platforms.sh [platforms]
#         e.g. bash tool/setup_platforms.sh android,windows
set -euo pipefail
cd "$(dirname "$0")/.."

PLATFORMS="${1:-android,ios,linux,macos,windows}"

flutter create --org com.vmpp --project-name vmpp --platforms="$PLATFORMS" .

# flutter create adds a counter-app test that does not apply to VMPP.
if [ -f test/widget_test.dart ] && grep -q MyApp test/widget_test.dart; then
  rm test/widget_test.dart
fi

patch() { perl -0pi -e "$1" "$2"; }

# ---------------------------------------------------------------- Android ----
if [ -d android ]; then
  M=android/app/src/main/AndroidManifest.xml
  grep -q 'android.permission.INTERNET' "$M" || patch 's#<application#<uses-permission android:name="android.permission.INTERNET"/>\n    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>\n    <uses-permission android:name="android.permission.ACCESS_WIFI_STATE"/>\n    <uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE"/>\n    <uses-permission android:name="android.permission.WAKE_LOCK"/>\n    <uses-feature android:name="android.software.leanback" android:required="false"/>\n    <uses-feature android:name="android.hardware.touchscreen" android:required="false"/>\n    <application#' "$M"
  patch 's#android:label="vmpp"#android:label="VMPP"#' "$M"
  # Needed to talk to smart TVs over plain HTTP (DLNA) and play http:// streams.
  grep -q usesCleartextTraffic "$M" || patch 's#<application#<application\n        android:usesCleartextTraffic="true"#' "$M"
  # Android TV launcher entry.
  grep -q LEANBACK_LAUNCHER "$M" || patch 's#(<category android:name="android.intent.category.LAUNCHER"\s*/>)#$1\n                <category android:name="android.intent.category.LEANBACK_LAUNCHER"/>#' "$M"
  # libtorrent_flutter needs Android 7.0+ (API 24).
  perl -pi -e 's/minSdk\s*=\s*flutter\.minSdkVersion/minSdk = 24/; s/minSdkVersion\s+flutter\.minSdkVersion/minSdkVersion 24/' android/app/build.gradle*
  KT_DIR=android/app/src/main/kotlin/com/vmpp/vmpp
  mkdir -p "$KT_DIR"
  cp platform_overrides/android/MainActivity.kt "$KT_DIR/MainActivity.kt"
fi

# -------------------------------------------------------------------- iOS ----
if [ -d ios ]; then
  patch "s/^# platform :ios, .*/platform :ios, '13.0'/m" ios/Podfile
  P=ios/Runner/Info.plist
  patch 's#<string>Vmpp</string>#<string>VMPP</string>#g' "$P"
  grep -q NSLocalNetworkUsageDescription "$P" || patch 's#<dict>#<dict>\n\t<key>NSLocalNetworkUsageDescription</key>\n\t<string>VMPP uses the local network to find and cast to smart TVs.</string>\n\t<key>UIFileSharingEnabled</key>\n\t<true/>\n\t<key>LSSupportsOpeningDocumentsInPlace</key>\n\t<true/>\n\t<key>UIBackgroundModes</key>\n\t<array>\n\t\t<string>audio</string>\n\t</array>#' "$P"
fi

# ------------------------------------------------------------------ macOS ----
if [ -d macos ]; then
  for E in macos/Runner/DebugProfile.entitlements macos/Runner/Release.entitlements; do
    for KEY in com.apple.security.network.client com.apple.security.network.server com.apple.security.files.user-selected.read-only; do
      grep -q "$KEY" "$E" || patch "s#<dict>#<dict>\n\t<key>$KEY</key>\n\t<true/>#" "$E"
    done
  done
  patch 's#PRODUCT_NAME = vmpp#PRODUCT_NAME = VMPP#' macos/Runner/Configs/AppInfo.xcconfig
  # media_kit / wakelock_plus need macOS 10.15+.
  patch "s/platform :osx, '[0-9.]+'/platform :osx, '10.15'/" macos/Podfile
  patch 's/MACOSX_DEPLOYMENT_TARGET = 10\.1[0-4];/MACOSX_DEPLOYMENT_TARGET = 10.15;/g' macos/Runner.xcodeproj/project.pbxproj
fi

# ---------------------------------------------------------------- Windows ----
if [ -d windows ]; then
  patch 's#L"vmpp"#L"VMPP"#g' windows/runner/main.cpp
fi

# ------------------------------------------------------------------ Linux ----
if [ -d linux ]; then
  patch 's#"vmpp"#"VMPP"#g' linux/runner/my_application.cc 2>/dev/null || \
    patch 's#"vmpp"#"VMPP"#g' linux/my_application.cc 2>/dev/null || true
fi

echo "VMPP platforms ready: $PLATFORMS"
