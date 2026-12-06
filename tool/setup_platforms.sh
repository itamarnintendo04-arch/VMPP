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
  # Impeller renders media_kit video as a black picture on many Android TV
  # GPUs; use the Skia renderer instead.
  grep -q EnableImpeller "$M" || patch 's#</application>#    <meta-data android:name="io.flutter.embedding.android.EnableImpeller" android:value="false"/>\n    </application>#' "$M"
  grep -q usesCleartextTraffic "$M" || patch 's#<application#<application\n        android:usesCleartextTraffic="true"#' "$M"
  # Android TV launcher entry.
  grep -q LEANBACK_LAUNCHER "$M" || patch 's#(<category android:name="android.intent.category.LAUNCHER"\s*/>)#$1\n                <category android:name="android.intent.category.LEANBACK_LAUNCHER"/>#' "$M"
  # Android 7.0+ (API 24).
  perl -pi -e 's/minSdk\s*=\s*flutter\.minSdkVersion/minSdk = 24/; s/minSdkVersion\s+flutter\.minSdkVersion/minSdkVersion 24/' android/app/build.gradle*
  # Retry dependency downloads (Maven Central can rate-limit CI machines).
  grep -q 'repository.max.retries' android/gradle.properties || cat >> android/gradle.properties <<'PROPS'
systemProp.org.gradle.internal.repository.max.retries=6
systemProp.org.gradle.internal.repository.initial.backoff=2000
systemProp.org.gradle.internal.http.connectionTimeout=120000
systemProp.org.gradle.internal.http.socketTimeout=120000
PROPS
  # Resolve Maven Central artifacts through Google's mirror first (Maven Central
  # rate-limits shared CI machines with 429 Too Many Requests).
  mkdir -p "$HOME/.gradle/init.d"
  cat > "$HOME/.gradle/init.d/vmpp-mirror.gradle" <<'GRADLE'
def mirror = 'https://maven-central.storage-download.googleapis.com/maven2/'
beforeSettings { settings ->
  settings.pluginManagement.repositories {
    maven { url mirror }
    google()
    gradlePluginPortal()
  }
}
GRADLE
  perl -0pi -e 's/(allprojects\s*\{\s*repositories\s*\{)/$1\n        maven { url = uri("https:\/\/maven-central.storage-download.googleapis.com\/maven2\/") }/' android/build.gradle.kts
  # Flutter's own Gradle plugin build also downloads from Maven Central.
  FLUTTER_GRADLE="$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")/packages/flutter_tools/gradle"
  for f in "$FLUTTER_GRADLE"/*.gradle.kts; do
    [ -f "$f" ] || continue
    grep -q 'storage-download.googleapis.com' "$f" && continue
    perl -pi -e 's/^(\s*)mavenCentral\(\)/$1maven { url = uri("https:\/\/maven-central.storage-download.googleapis.com\/maven2\/") }\n$1mavenCentral()/' "$f"
  done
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

# ------------------------------------------------------------------ Icons ----
# Each app has its own icon: VMPP_APP = vmpp (default) | tv | torrents.
APP_ICON="${VMPP_APP:-vmpp}"
case "$APP_ICON" in
  tv) ICON_BG="#163A8C" ;;
  torrents) ICON_BG="#1F1B55" ;;
  *) APP_ICON=vmpp; ICON_BG="#F26A12" ;;
esac
CFG=.dart_tool/vmpp_launcher_icons.yaml
mkdir -p .dart_tool
{
  echo "flutter_launcher_icons:"
  echo "  image_path: \"assets/icons/$APP_ICON.png\""
  if [ -d android ]; then
    echo "  android: \"launcher_icon\""
    echo "  adaptive_icon_background: \"$ICON_BG\""
    echo "  adaptive_icon_foreground: \"assets/icons/${APP_ICON}_fg.png\""
  else
    echo "  android: false"
  fi
  if [ -d ios ]; then
    echo "  ios: true"
    echo "  remove_alpha_ios: true"
  else
    echo "  ios: false"
  fi
  if [ -d windows ]; then
    printf '  windows:\n    generate: true\n    image_path: "assets/icons/%s_rounded.png"\n    icon_size: 256\n' "$APP_ICON"
  fi
  if [ -d macos ]; then
    printf '  macos:\n    generate: true\n    image_path: "assets/icons/%s_rounded.png"\n' "$APP_ICON"
  fi
} > "$CFG"
if [ -d android ] || [ -d ios ] || [ -d windows ] || [ -d macos ]; then
  flutter pub get
  dart run flutter_launcher_icons -f "$CFG"
fi

# ---- iOS / macOS: use the "full" libmpv build (every decoder and demuxer,
# e.g. Dolby AC-3/E-AC-3 "A52" audio in MKV files) instead of "default".
use_full_libmpv() { # $1 = package, $2 = os, $3 = sha256 of the full archive
  local dir
  dir=$(python3 -c "import json,sys,urllib.parse as u
for p in json.load(open('.dart_tool/package_config.json'))['packages']:
    if p['name']==sys.argv[1]: print(u.unquote(p['rootUri'].replace('file://','')))" "$1")
  [ -n "$dir" ] && [ -f "$dir/$2/Makefile" ] || { echo "WARN: $1 not found"; return 0; }
  perl -pi -e "s/^MPV_XCFRAMEWORKS_VERSION=.*/MPV_XCFRAMEWORKS_VERSION=v0.6.0/; s/-video-default\.tar\.gz/-video-full.tar.gz/; s/^MPV_XCFRAMEWORKS_SHA256SUM=.*/MPV_XCFRAMEWORKS_SHA256SUM=$3/" "$dir/$2/Makefile"
  rm -rf "$dir/$2/.cache" "$dir/$2/Frameworks"
  echo "libmpv full build: $1"
  grep -n "video-full\|SHA256SUM=" "$dir/$2/Makefile"
}
if [ -d ios ] || [ -d macos ]; then
  flutter pub get
  [ -d ios ] && use_full_libmpv media_kit_libs_ios_video ios 652047297624170bfd172ef25a99e49603c032d189a1761335edcb36db55b7ee
  [ -d macos ] && use_full_libmpv media_kit_libs_macos_video macos 20c5add312f4cdb2a9cbf589fcf4495973575db3d90a140747c331690156364e
fi

echo "VMPP platforms ready: $PLATFORMS (icon: $APP_ICON)"
