#!/bin/bash
# Builds the Mac app: Clean Page.app and Clean Page.dmg. Double-click to run. Needs Xcode.
# Uses the shared engine in ../Core and ../Shared (also used by the iPhone/iPad app).
# With CP_FLAVOR=dev it builds the development app instead, "Clean Page Dev" (mac-dev.yml): its own app ID,
# pages, settings, save folder and update channel, and an icon marked DEV, so it installs beside the real one.
cd "$(dirname "$0")" || exit 1
APP="Clean Page"
if [ "$CP_FLAVOR" = "dev" ]; then APP="Clean Page Dev"; fi
BUILD="build"
LOG="$BUILD/build-log.txt"
mkdir -p "$BUILD"
: > "$LOG"

say_fail() {
    echo ""
    echo "=============================================="
    echo "  The build did not finish."
    echo "  Details were saved to: macOS/$LOG"
    echo "  Tell Claude the build failed and it can read that file."
    echo "=============================================="
    if [ -n "$CI" ]; then cat "$LOG"; fi   # on GitHub, show the details in the build log
    exit 1
}

echo "Building $APP…  (about a minute)"
if ! xcrun --sdk macosx --show-sdk-path >/dev/null 2>>"$LOG"; then
    if grep -qi "license" "$LOG"; then
        echo ""
        echo "Xcode is installed, but its license has not been accepted yet."
        echo "To fix this, do ONE of the following, then run this build again:"
        echo "  1. Open the Xcode app and click Agree when it asks, or"
        echo "  2. Paste this line here and press Return (it asks for your Mac password):"
        echo "       sudo xcodebuild -license accept"
        exit 1
    fi
    echo "Xcode's build tools were not found." | tee -a "$LOG"
    echo "Open Xcode once so it can finish installing, then run this again." | tee -a "$LOG"
    say_fail
fi
SDK="$(xcrun --sdk macosx --show-sdk-path)"
. ./Sparkle.sh
fetch_sparkle "$LOG" || say_fail
{ echo "SDK: $SDK"; xcrun swiftc --version; sw_vers; uname -m; } >>"$LOG" 2>&1

BINARIES=()
for ARCH in arm64 x86_64; do
    echo "  • compiling for $ARCH"
    if xcrun clang -O2 -c -arch "$ARCH" -mmacosx-version-min=13.0 -isysroot "$SDK" \
            ../Core/cleanpage_core.c -o "$BUILD/core-$ARCH.o" >>"$LOG" 2>&1 \
       && xcrun swiftc -O -parse-as-library -target "$ARCH-apple-macos13.0" -sdk "$SDK" \
            -import-objc-header ../Core/cleanpage_core.h \
            -F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
            Sources/*.swift ../Shared/*.swift "$BUILD/core-$ARCH.o" -o "$BUILD/CleanPage-$ARCH" >>"$LOG" 2>&1; then
        BINARIES+=("$BUILD/CleanPage-$ARCH")
    else
        echo "    ($ARCH build failed; see the log)" | tee -a "$LOG"
    fi
done
if [ ! -f "$BUILD/CleanPage-$(uname -m)" ]; then say_fail; fi

echo "  • assembling the app"
BUNDLE="$BUILD/$APP.app"
rm -rf "$BUNDLE" 2>>"$LOG"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources" "$BUNDLE/Contents/Frameworks"
if [ "${#BINARIES[@]}" -gt 1 ]; then
    xcrun lipo -create "${BINARIES[@]}" -output "$BUNDLE/Contents/MacOS/CleanPage" >>"$LOG" 2>&1 || say_fail
else
    cp "${BINARIES[0]}" "$BUNDLE/Contents/MacOS/CleanPage" || say_fail
    echo "Note: built for this Mac's processor type only." | tee -a "$LOG"
fi
cp Info.plist "$BUNDLE/Contents/Info.plist"
# The build number is the number of commits, so every new version has a higher one (updates compare it).
# Release builds on GitHub also pass the version name (from the release tag, e.g. v1.2 -> 1.2).
CP_BUILD="${CP_BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
plutil -replace CFBundleVersion -string "$CP_BUILD" "$BUNDLE/Contents/Info.plist" >>"$LOG" 2>&1 || say_fail
if [ -n "$CP_VERSION" ]; then
    plutil -replace CFBundleShortVersionString -string "$CP_VERSION" "$BUNDLE/Contents/Info.plist" >>"$LOG" 2>&1 || say_fail
fi
if [ "$CP_FLAVOR" = "dev" ]; then
    PL="$BUNDLE/Contents/Info.plist"
    { plutil -replace CFBundleName -string "$APP" "$PL" \
      && plutil -replace CFBundleDisplayName -string "$APP" "$PL" \
      && plutil -replace CFBundleIdentifier -string "app.cleanpage.CleanPage.dev" "$PL" \
      && plutil -replace CleanPageDataFolder -string "$APP" "$PL" \
      && plutil -replace SUFeedURL -string "https://github.com/joaquindelcanto/clean-page/releases/download/dev/appcast-dev.xml" "$PL"; } >>"$LOG" 2>&1 || say_fail
fi
echo "Version ${CP_VERSION:-(from Info.plist)}, build $CP_BUILD" >>"$LOG"
if [ -d Resources ]; then cp Resources/* "$BUNDLE/Contents/Resources/" 2>>"$LOG"; fi
ICONSET="AppIcon.iconset"
if [ "$CP_FLAVOR" = "dev" ]; then
    rm -rf "$BUILD/AppIconDev.iconset"
    if xcrun swift dev-icon.swift AppIcon.iconset "$BUILD/AppIconDev.iconset" >>"$LOG" 2>&1; then ICONSET="$BUILD/AppIconDev.iconset"
    else echo "DEV icon step failed; using the normal icon" >>"$LOG"; fi
fi
if iconutil -c icns "$ICONSET" -o "$BUNDLE/Contents/Resources/AppIcon.icns" >>"$LOG" 2>&1; then :; else echo "icon step skipped" >>"$LOG"; fi
ditto "$SPARKLE/Sparkle.framework" "$BUNDLE/Contents/Frameworks/Sparkle.framework" >>"$LOG" 2>&1 || say_fail
xattr -cr "$BUNDLE" >>"$LOG" 2>&1
if [ -n "$SIGN_IDENTITY" ]; then
    # Release builds on GitHub: sign with the Developer ID certificate, inside out, with the
    # hardened runtime and a secure timestamp, as Apple's notarization requires.
    echo "  • signing with $SIGN_IDENTITY"
    sign() { codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$@" >>"$LOG" 2>&1; }
    FW="$BUNDLE/Contents/Frameworks/Sparkle.framework"
    sign "$FW/Versions/B/XPCServices/Installer.xpc" \
        && sign --preserve-metadata=entitlements "$FW/Versions/B/XPCServices/Downloader.xpc" \
        && sign "$FW/Versions/B/Autoupdate" \
        && sign "$FW/Versions/B/Updater.app" \
        && sign "$FW" \
        && sign "$BUNDLE" \
        || { echo "Signing with the Developer ID certificate failed." | tee -a "$LOG"; say_fail; }
else
    # Everyday builds: sign the app itself ad hoc (no Apple certificate). Sparkle keeps its own signature.
    codesign --force --sign - "$BUNDLE" >>"$LOG" 2>&1 || say_fail
fi
codesign --verify --deep --strict "$BUNDLE" >>"$LOG" 2>&1 || { echo "The finished app did not pass the signature check." | tee -a "$LOG"; say_fail; }

echo "  • creating the disk image"
STAGE="$BUILD/dmg"
rm -rf "$STAGE" 2>>"$LOG"
mkdir -p "$STAGE"
cp -R "$BUNDLE" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp "Read Me First.txt" "$STAGE/" 2>>"$LOG"
rm -f "$APP.dmg"
# hdiutil occasionally reports "resource busy"; one retry after a pause usually fixes it.
hdiutil create -volname "$APP" -srcfolder "$STAGE" -ov -format UDZO "$APP.dmg" >>"$LOG" 2>&1 \
    || { sleep 5; hdiutil create -volname "$APP" -srcfolder "$STAGE" -ov -format UDZO "$APP.dmg" >>"$LOG" 2>&1; } \
    || say_fail

echo ""
echo "=============================================="
echo "  Done."
echo "  App:        macOS/$BUNDLE"
echo "  Disk image: macOS/$APP.dmg"
echo "=============================================="
# On GitHub's build machines there is nobody to open the app for.
if [ -n "$CI" ]; then exit 0; fi
# Close any copy of Clean Page that is still running (it would be the old version), then open the new one.
if pkill -x CleanPage 2>/dev/null; then
    echo "  (Closed the copy of Clean Page that was still open, so the new version can start.)"
    sleep 1
fi
open "$BUNDLE"
