#!/usr/bin/env bash
# Creates the full Flutter project in ./build_project from the files in this folder.
# Usage: ORG=com.yourname ./setup.sh      (needs Flutter installed)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ORG="${ORG:-com.yourname}"
APP_ID="$ORG.screenlive"
OUT="$HERE/build_project"

[ -e "$OUT" ] && { echo "$OUT already exists. Rename or delete it first."; exit 1; }

flutter create --org "$ORG" --project-name screenlive --platforms android,ios "$OUT"
cp "$HERE"/app/lib/*.dart "$OUT/lib/"
rm -rf "$OUT/test"
(cd "$OUT" && flutter pub add image_picker shared_preferences)

# Android
KOTLIN_DIR="$OUT/android/app/src/main/kotlin/$(echo "$APP_ID" | tr . /)"
cp "$HERE/native/android/AndroidManifest.xml" "$OUT/android/app/src/main/AndroidManifest.xml"
for f in MainActivity.kt StreamService.kt; do
  sed "s/__PACKAGE__/$APP_ID/g" "$HERE/native/android/$f" > "$KOTLIN_DIR/$f"
done
cat >> "$OUT/android/build.gradle.kts" <<'GRADLE'

allprojects {
    repositories {
        maven(url = "https://jitpack.io")
    }
}
GRADLE
cat >> "$OUT/android/app/build.gradle.kts" <<'GRADLE'

dependencies {
    implementation("com.github.pedroSG94.RootEncoder:library:2.8.2")
}
GRADLE

# Stops the release build failing on an optional logging class used by a dependency.
echo '-dontwarn org.slf4j.**' >> "$OUT/android/app/proguard-rules.pro"

# iOS
IOS="$OUT/ios"
sed "s/__APP_ID__/$APP_ID/g" "$HERE/native/ios/AppDelegate.swift" > "$IOS/Runner/AppDelegate.swift"
mkdir -p "$IOS/Broadcast"
for f in SampleHandler.swift Compositor.swift Info.plist; do
  sed "s/__APP_ID__/$APP_ID/g" "$HERE/native/ios/Broadcast/$f" > "$IOS/Broadcast/$f"
done
sed "s/__APP_ID__/$APP_ID/g" "$HERE/native/ios/app.entitlements" > "$IOS/Runner/Runner.entitlements"
cp "$IOS/Runner/Runner.entitlements" "$IOS/Broadcast/Broadcast.entitlements"

# Photo access text, needed to pick a logo.
python3 - "$IOS/Runner/Info.plist" <<'PY'
import sys, plistlib
path = sys.argv[1]
with open(path, 'rb') as f:
    data = plistlib.load(f)
data['NSPhotoLibraryUsageDescription'] = 'Choose a logo to show on your stream.'
with open(path, 'wb') as f:
    plistlib.dump(data, f)
PY

# The Xcode project can only be edited where the Ruby "xcodeproj" gem exists (a Mac with CocoaPods).
if ruby -e "require 'xcodeproj'" 2>/dev/null; then
  ruby "$HERE/native/ios/add_extension.rb" "$IOS" "$APP_ID"
else
  echo "Skipped iOS extension setup: run 'gem install xcodeproj' on your Mac, then run this script again."
fi

echo
echo "Done. Next:  cd build_project && flutter run"
