#!/bin/bash
# One-time setup for signing Clean Page with your Apple Developer ID. Double-click to run.
#
# Gives GitHub's release build what it needs to sign the app and have Apple notarize it, so macOS
# opens it without warnings. Everything goes straight from your Mac to GitHub's encrypted secrets:
#  - nothing is written into the project folder, and nothing secret is shown on screen;
#  - the exported certificate file is deleted again at the end (the certificate stays in your Keychain).
cd "$(dirname "$0")" || exit 1
NEW_SECRET="https://github.com/joaquindelcanto/clean-page/settings/secrets/actions/new"
EXPORT="$HOME/Desktop/CleanPageSigning.p12"

pause() { echo ""; read -r -p "$1" _; }
quit() { printf '' | pbcopy; rm -P "$EXPORT" 2>/dev/null; pause "Press Return to close."; exit 1; }
# Puts a value on the clipboard, opens GitHub's new-secret page and waits for the user.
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
find_identity() {
    security find-identity -v -p codesigning | grep -o '"Developer ID Application: [^"]*"' | head -n 1 | tr -d '"'
}

echo "Setting up Apple signing for Clean Page"
echo "======================================="
echo "This takes about 10 minutes and adds five secrets on GitHub."
echo "Do not paste any of them anywhere else, including the chat with Claude."

echo ""
echo "Step 1 of 5: your Developer ID certificate."
IDENTITY="$(find_identity)"
CSR="$HOME/Desktop/CleanPageSigning.certSigningRequest"
while [ -z "$IDENTITY" ]; do
    echo "   This Mac doesn't have a Developer ID Application certificate yet."
    echo "   (Xcode's Manage Certificates can wrongly refuse with \"only the Account Holder\","
    echo "   so this uses Apple's developer website instead.)"
    echo ""
    echo "   A. Make a certificate request. Keychain Access will open. In it:"
    echo "      1. Choose Keychain Access > Certificate Assistant >"
    echo "         \"Request a Certificate From a Certificate Authority…\" (in the menu bar)."
    echo "      2. User Email Address: your Apple ID email.   Common Name: Clean Page Developer ID"
    echo "         CA Email Address: leave empty.   Choose \"Saved to disk\", then Continue."
    echo "      3. Save As:  CleanPageSigning      Where:  Desktop      Click Save, then Done."
    sleep 2
    open -a "Keychain Access" 2>/dev/null || open "/System/Library/CoreServices/Applications/Keychain Access.app"
    pause "   When CleanPageSigning.certSigningRequest is on your Desktop, press Return."
    echo ""
    echo "   B. Create the certificate. Apple's developer website will open. On it:"
    echo "      1. Sign in if asked. Choose \"Developer ID Application\" and click Continue."
    echo "      2. If asked for a Profile Type, choose \"G2 Sub-CA (Xcode 11.4.1 or later)\"."
    echo "      3. Click \"Choose File\", pick CleanPageSigning.certSigningRequest on your"
    echo "         Desktop, and click Continue."
    echo "      4. Click Download. Then double-click the downloaded file"
    echo "         (developerID_application.cer, in Downloads) to add it to your Keychain."
    echo "         If asked which keychain, choose \"login\"."
    sleep 2
    open "https://developer.apple.com/account/resources/certificates/add"
    pause "   When you have double-clicked the downloaded certificate, press Return to check."
    IDENTITY="$(find_identity)"
    if [ -n "$IDENTITY" ]; then
        rm -f "$CSR"   # only the request; the certificate and its private key are in the Keychain
    else
        echo ""
        echo "   The certificate isn't in your Keychain yet (or isn't paired with its key)."
        echo "   Check that you double-clicked the downloaded .cer file on this same Mac, and add"
        echo "   Apple's intermediate certificate: double-click DeveloperIDG2CA.cer from"
        echo "   https://www.apple.com/certificateauthority/DeveloperIDG2CA.cer (choose login)."
        echo "   If it keeps failing, tell Claude."
        pause "   Press Return to check again."
        IDENTITY="$(find_identity)"   # it may have been fixed meanwhile (e.g. Apple's intermediate certificate added)
    fi
done
rm -f "$CSR"   # only the request; the certificate and its private key are in the Keychain
TEAM_ID="$(printf '%s' "$IDENTITY" | sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p')"
echo "   Found: $IDENTITY"
if [ -z "$TEAM_ID" ]; then echo "   Could not read the Team ID from it. Tell Claude."; quit; fi

echo ""
echo "Step 2 of 5: exporting the certificate from Keychain Access."
PASSWORD="$(openssl rand -base64 18 | tr -d '/+=' | cut -c1-20)"
printf '%s' "$PASSWORD" | pbcopy
rm -P "$EXPORT" 2>/dev/null
echo "   A password for the exported file has been made up and put on your clipboard."
echo "   Keychain Access will open. In it:"
echo "     1. Choose \"login\" on the left, then the \"My Certificates\" tab at the top."
echo "     2. Right-click \"$IDENTITY\""
echo "        and choose Export."
echo "     3. Save As:  CleanPageSigning      Where:  Desktop"
echo "        File Format:  Personal Information Exchange (.p12)     Click Save."
echo "     4. Paste (Command V) into Password and again into Verify. Click OK."
echo "     5. If it asks for your Mac's login password to allow the export, enter it"
echo "        and click Allow."
sleep 2
open -a "Keychain Access" 2>/dev/null || open "/System/Library/CoreServices/Applications/Keychain Access.app"
pause "When CleanPageSigning.p12 is on your Desktop, press Return."
while [ ! -s "$EXPORT" ]; do
    pause "CleanPageSigning.p12 isn't on the Desktop yet. Export it as above, then press Return."
done
printf '' | pbcopy

echo ""
echo "Step 3 of 5: the certificate and its password."
add_secret MACOS_CERTIFICATE_P12 "$(base64 -i "$EXPORT" | tr -d '\n')" "The certificate"
rm -P "$EXPORT" 2>/dev/null || rm -f "$EXPORT"
echo "   CleanPageSigning.p12 has been deleted from the Desktop (the certificate stays in your Keychain)."
echo ""
add_secret MACOS_CERTIFICATE_PASSWORD "$PASSWORD" "The certificate's password"
PASSWORD=""

echo ""
echo "Step 4 of 5: your Team ID and Apple ID."
add_secret APPLE_TEAM_ID "$TEAM_ID" "Your Team ID ($TEAM_ID)"
echo ""
echo "   Next, the Apple ID (email address) of your developer membership."
echo "   On the GitHub page that opens:"
echo "     1. In \"Name\", type:   APPLE_ID"
echo "     2. In \"Secret\", type your Apple ID email address."
echo "     3. Click \"Add secret\"."
sleep 2
open "$NEW_SECRET"
pause "When you have clicked \"Add secret\", come back here and press Return."

echo ""
echo "Step 5 of 5: a password that lets GitHub send the app to Apple for checking."
echo "   An app-specific password works only for this; it can't be used to sign in to"
echo "   your Apple account, and you can revoke it at any time."
echo "   Apple's account page will open. On it:"
echo "     1. Sign in, then choose \"Sign-In and Security\" > \"App-Specific Passwords\"."
echo "     2. Click + (or \"Generate an app-specific password\") and name it"
echo "        \"Clean Page on GitHub\". Apple may ask for your Apple ID password again."
echo "     3. Copy the password it shows (xxxx-xxxx-xxxx-xxxx)."
sleep 2
open "https://account.apple.com/account/manage"
pause "When you have copied it, press Return (a GitHub page will open)."
echo "   On the GitHub page:"
echo "     1. In \"Name\", type:   APPLE_APP_PASSWORD"
echo "     2. Click in \"Secret\" and paste (Command V)."
echo "     3. Click \"Add secret\"."
open "$NEW_SECRET"
pause "When you have clicked \"Add secret\", come back here and press Return."
printf '' | pbcopy

echo ""
echo "All done. Your clipboard has been cleared."
echo "Tell Claude that Apple signing is set up. The next release will be signed and"
echo "notarized; if anything is wrong, the release build stops and says which secret to fix."
pause "Press Return to close."
