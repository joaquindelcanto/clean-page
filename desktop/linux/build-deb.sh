#!/bin/bash
# Builds the Ubuntu package: desktop/out/clean-page_<version>_<arch>.deb
#   desktop/linux/build-deb.sh 1.2 [amd64|arm64]
# Needs the .NET SDK, gcc and dpkg-deb (all present on GitHub's Ubuntu machines).
set -euo pipefail
VERSION="${1:?version, e.g. 1.2}"
ARCH="${2:-amd64}"
case "$ARCH" in amd64) RID=linux-x64 ;; arm64) RID=linux-arm64 ;; *) echo "unknown arch $ARCH"; exit 1 ;; esac
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
OUT="$ROOT/desktop/out"
PKG="$OUT/pkg-$ARCH"
rm -rf "$PKG"
mkdir -p "$PKG/DEBIAN" "$PKG/usr/lib/clean-page" "$PKG/usr/bin" "$PKG/usr/share/applications" "$PKG/usr/share/doc/clean-page"

# The app, with its own copy of .NET so nothing else needs installing.
dotnet publish "$ROOT/desktop/CleanPage.Linux/CleanPage.Linux.csproj" -c Release -r "$RID" --self-contained true \
    -p:Version="$VERSION" -p:InvariantGlobalization=true -p:DebugType=none -o "$PKG/usr/lib/clean-page"
ln -s ../lib/clean-page/clean-page "$PKG/usr/bin/clean-page"

cp "$HERE/app.cleanpage.CleanPage.desktop" "$PKG/usr/share/applications/"
mkdir -p "$PKG/usr/share/mime/packages"                  # book files (.cleanbook) open in Clean Page
cp "$HERE/app.cleanpage.CleanPage.mime.xml" "$PKG/usr/share/mime/packages/app.cleanpage.CleanPage.xml"
for s in 16 32 128 256 512; do
    d="$PKG/usr/share/icons/hicolor/${s}x${s}/apps"
    mkdir -p "$d"
    cp "$ROOT/macOS/AppIcon.iconset/icon_${s}x${s}.png" "$d/app.cleanpage.CleanPage.png"
done
cp "$HERE/README.txt" "$PKG/usr/share/doc/clean-page/README.txt"

SIZE=$(du -sk "$PKG/usr" | cut -f1)
cat > "$PKG/DEBIAN/control" <<CONTROL
Package: clean-page
Version: $VERSION
Architecture: $ARCH
Maintainer: Joaquin del Canto <joaquin@users.noreply.github.com>
Installed-Size: $SIZE
Depends: libgtk-4-1 (>= 4.14), libadwaita-1-0 (>= 1.5), libgdk-pixbuf-2.0-0, libssl3t64 | libssl3, libc6 (>= 2.35)
Recommends: heif-gdk-pixbuf, librsvg2-common
Section: graphics
Priority: optional
Homepage: https://github.com/joaquindelcanto/clean-page
Description: Turn phone photos of drawings into clean, bright images
 Clean Page straightens the page, whitens the paper, evens out the
 light and frames the artwork, then saves a clean copy, a 3:4 version
 for Instagram, a transparent PNG and print-size files.
 It works offline: your photos never leave your computer.
CONTROL
find "$PKG" -type d -exec chmod 755 {} +
dpkg-deb --root-owner-group --build "$PKG" "$OUT/clean-page_${VERSION}_${ARCH}.deb"
rm -rf "$PKG"
echo "Built $OUT/clean-page_${VERSION}_${ARCH}.deb"
