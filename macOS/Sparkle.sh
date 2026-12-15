# Sparkle: the framework that lets Clean Page update itself (https://sparkle-project.org).
# Used by "Build Clean Page.command", "Set Up Updates.command" and the GitHub release build.
# Run from the macOS folder. The download is checked against its known checksum and kept in build/.
SPARKLE_VERSION="2.11.0"
SPARKLE_SHA256="34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"
SPARKLE="build/Sparkle-$SPARKLE_VERSION"

# Downloads and unpacks Sparkle if it isn't there yet. Messages go to the file named in $1 (or the screen).
fetch_sparkle() {
    local out="${1:-/dev/stderr}"
    if [ -d "$SPARKLE/Sparkle.framework" ] && [ -x "$SPARKLE/bin/sign_update" ]; then return 0; fi
    echo "  • downloading Sparkle $SPARKLE_VERSION (for app updates; only the first time)"
    mkdir -p build
    local archive="build/Sparkle-$SPARKLE_VERSION.tar.xz"
    if ! curl -fsSL -o "$archive" \
            "https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz" >>"$out" 2>&1; then
        echo "Could not download Sparkle. Check the internet connection and try again." | tee -a "$out"
        return 1
    fi
    if [ "$(shasum -a 256 "$archive" | cut -d' ' -f1)" != "$SPARKLE_SHA256" ]; then
        echo "The Sparkle download did not match its expected checksum, so it was not used." | tee -a "$out"
        rm -f "$archive"
        return 1
    fi
    rm -rf "$SPARKLE"
    mkdir -p "$SPARKLE"
    tar -xJf "$archive" -C "$SPARKLE" >>"$out" 2>&1 || { echo "Could not unpack Sparkle." | tee -a "$out"; return 1; }
    rm -f "$archive"
}
