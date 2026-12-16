#!/bin/bash
# One-time setup so GitHub can send the iPhone/iPad app to TestFlight. Double-click to run.
#
# 1. registers the app's identifier with Apple, 2. creates the app in App Store Connect,
# 3. makes an App Store Connect API key and gives it to GitHub's encrypted secrets.
# Nothing secret is shown on screen or written into the project folder.
cd "$(dirname "$0")" || exit 1
NEW_SECRET="https://github.com/joaquindelcanto/clean-page/settings/secrets/actions/new"

pause() { echo ""; read -r -p "$1" _; }
add_secret() {  # name, value, what-it-is
    printf '%s' "$2" | pbcopy
    echo "   $3 is on your clipboard (not shown here)."
    echo "   On the GitHub page that opens:"
    echo "     1. In \"Name\", type:   $1"
    echo "     2. Click in \"Secret\" and paste (Command V)."
    echo "     3. Click \"Add secret\"."
    sleep 2
    open "$NEW_SECRET"
    pause "When you have clicked \"Add secret\", come back here and press Return."
    printf '' | pbcopy
}

echo "Setting up TestFlight for Clean Page"
echo "===================================="
echo "This takes about 10 minutes. Do not paste the key anywhere else, including the chat with Claude."

echo ""
echo "Step 1 of 4: the app's identifier."
echo "   Apple's developer website will open. On it:"
echo "     1. Choose \"App IDs\", click Continue, choose \"App\", click Continue."
echo "     2. Description:  Clean Page"
echo "     3. Bundle ID: choose \"Explicit\" and type   app.cleanpage.CleanPage"
echo "     4. Leave every capability off. Click Continue, then Register."
echo "   (If it says the identifier is already registered, that's fine: go on.)"
sleep 2
open "https://developer.apple.com/account/resources/identifiers/add/bundleId"
pause "   When it is registered, press Return."

echo ""
echo "Step 2 of 4: the app in App Store Connect."
echo "   App Store Connect will open. On it:"
echo "     1. Click the + button next to \"Apps\" and choose \"New App\"."
echo "     2. Platforms: iOS.   Name: Clean Page"
echo "        (if that name is taken, try \"Clean Page – Art Photos\"; it can change later)."
echo "     3. Primary Language: English (U.S.).   Bundle ID: app.cleanpage.CleanPage"
echo "     4. SKU:  cleanpage      User Access: Full Access.   Click Create."
sleep 2
open "https://appstoreconnect.apple.com/apps"
pause "   When the app is created, press Return."

echo ""
echo "Step 3 of 4: a key that lets GitHub upload builds."
echo "   App Store Connect's API keys page will open. On it:"
echo "     1. Choose \"Team Keys\". If you see \"Request Access\", click it and accept first."
echo "     2. Click + (Generate API Key).   Name: GitHub Clean Page    Access: Admin"
echo "        (Admin lets GitHub create the App Store signing certificate for you.)"
echo "     3. Click Generate, then \"Download\" on the new key. Apple lets you download it only once."
echo "     4. Leave the page open: you'll need the \"Issuer ID\" shown above the list of keys."
sleep 2
open "https://appstoreconnect.apple.com/access/integrations/api"
pause "   When AuthKey_….p8 is in your Downloads folder, press Return."

KEY="$(ls -t "$HOME"/Downloads/AuthKey_*.p8 2>/dev/null | head -n 1)"
while [ -z "$KEY" ]; do
    echo "   No AuthKey_….p8 file in Downloads yet. Download the key, or drag the file into this window."
    read -r -p "   Then press Return: " DROPPED
    DROPPED="${DROPPED%\'}"; DROPPED="${DROPPED#\'}"; DROPPED="${DROPPED% }"
    if [ -n "$DROPPED" ] && [ -f "$DROPPED" ]; then KEY="$DROPPED"; else KEY="$(ls -t "$HOME"/Downloads/AuthKey_*.p8 2>/dev/null | head -n 1)"; fi
done
KEY_ID="$(basename "$KEY" .p8)"; KEY_ID="${KEY_ID#AuthKey_}"
echo "   Found the key $KEY_ID."

ISSUER=""
while ! [[ "$ISSUER" =~ ^[0-9a-fA-F-]{36}$ ]]; do
    echo ""
    echo "   Copy the Issuer ID from the API keys page (it looks like 1a2b3c4d-1a2b-…)."
    read -r -p "   Paste it here and press Return: " ISSUER
    ISSUER="$(printf '%s' "$ISSUER" | tr -d '[:space:]')"
done

echo ""
echo "Step 4 of 4: three secrets on GitHub."
echo ""
echo "   Secret 1 of 3"
add_secret "ASC_KEY_ID" "$KEY_ID" "The key ID"
echo "   Secret 2 of 3"
add_secret "ASC_ISSUER_ID" "$ISSUER" "The Issuer ID"
echo "   Secret 3 of 3"
add_secret "ASC_KEY_P8" "$(base64 < "$KEY" | tr -d '\n')" "The key itself"

echo ""
echo "Keep a backup of the key: add $(basename "$KEY") to your password manager now (as an attachment)."
echo "Apple won't let you download it again; if it's lost, you can make a new key the same way."
pause "When it is saved in your password manager, press Return to delete it from Downloads."
rm -P "$KEY" 2>/dev/null || rm -f "$KEY"

echo ""
echo "Done. Tell Claude that TestFlight is set up."
pause "Press Return to close."
