#!/bin/bash
# One-time setup for app updates. Double-click to run.
#
# Creates the key that signs Clean Page updates, so friends' copies only ever install updates from you.
#  - The private key is kept in your Mac's Keychain (as a backup) and goes to GitHub's encrypted secrets.
#    It is never written into the project folder and never shown on screen.
#  - The matching public key is written into Info.plist, which is fine to share.
cd "$(dirname "$0")" || exit 1
. ./Sparkle.sh

pause() { echo ""; read -r -p "$1" _; }

echo "Setting up app updates for Clean Page"
echo "====================================="
fetch_sparkle || { pause "Press Return to close."; exit 1; }
BIN="$SPARKLE/bin"

echo ""
echo "Step 1 of 3: creating the update key (or finding the one you already have)."
echo "If macOS asks whether generate_keys may use your Keychain, click Allow (or Always Allow)."
"$BIN/generate_keys" >/dev/null 2>&1
PUB="$("$BIN/generate_keys" -p 2>/dev/null | tail -n 1 | tr -d '[:space:]')"
if [ "$(printf '%s' "$PUB" | base64 -D 2>/dev/null | wc -c | tr -d ' ')" != "32" ]; then
    echo "The key could not be created or read from the Keychain."
    echo "Tell Claude what happened (a screenshot of this window helps)."
    pause "Press Return to close."; exit 1
fi

CURRENT="$(plutil -extract SUPublicEDKey raw Info.plist 2>/dev/null)"
if [ "$CURRENT" = "SET-UP-UPDATES-FIRST" ]; then
    sed -i '' "s|SET-UP-UPDATES-FIRST|$PUB|" Info.plist
    echo "   Done. The public key was added to Info.plist."
elif [ "$CURRENT" = "$PUB" ]; then
    echo "   Done. Info.plist already has this key."
else
    echo "Info.plist already has a DIFFERENT update key than the one in this Mac's Keychain."
    echo "Nothing was changed. Tell Claude about this before going further:"
    echo "releasing with the wrong key would stop friends' copies from updating."
    pause "Press Return to close."; exit 1
fi

echo ""
echo "Step 2 of 3: copying the private key to GitHub."
TMP="$(mktemp -d)"
( umask 077; "$BIN/generate_keys" -x "$TMP/key" >/dev/null 2>&1 )
if [ ! -s "$TMP/key" ]; then
    rm -rf "$TMP"
    echo "The private key could not be read from the Keychain. Tell Claude."
    pause "Press Return to close."; exit 1
fi
pbcopy < "$TMP/key"
rm -P "$TMP/key" 2>/dev/null || rm -f "$TMP/key"
rmdir "$TMP"
echo "   The private key is now on your clipboard (it is not shown here on purpose)."
echo "   A GitHub page will open. On it:"
echo "     1. In \"Name\", type:   SPARKLE_PRIVATE_KEY"
echo "     2. Click in \"Secret\" and paste (Command V)."
echo "     3. Click \"Add secret\"."
echo "   Do not paste it anywhere else, including the chat with Claude."
sleep 2
open "https://github.com/joaquindelcanto/clean-page/settings/secrets/actions/new"
pause "When you have clicked \"Add secret\", come back here and press Return."
printf '' | pbcopy
echo "   The clipboard has been cleared."

echo ""
echo "Step 3 of 3: tell Claude that updates are set up."
echo "Claude will save the change to Info.plist and publish the first version with updates."
echo ""
echo "Keep the key in your Keychain (Keychain Access calls it \"Private key for signing"
echo "Sparkle updates\"). It is your backup: without it, future versions can't be signed."
pause "Press Return to close."
