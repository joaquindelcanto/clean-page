#!/bin/bash
# One-time setup for Send Feedback. Double-click to run.
#
# Clean Page's feedback reports go to a small program and database in YOUR Cloudflare account. This script walks
# you through giving GitHub what it needs to put them there. Nothing secret is written into the project folder,
# shown in this window, or pasted into a chat:
#  - Your Cloudflare account ID and a limited Cloudflare key go straight from Cloudflare into GitHub's encrypted
#    secrets (you copy and paste them yourself).
#  - Your feedback key (for reading reports) is made here, kept in your Mac's Keychain, and copied to GitHub.
cd "$(dirname "$0")" || exit 1

pause() { echo ""; read -r -p "$1" _; }
secret_page() { open "https://github.com/joaquindelcanto/clean-page/settings/secrets/actions/new"; }

echo "Setting up Send Feedback for Clean Page"
echo "======================================="
echo ""
echo "Step 1 of 5: your Cloudflare account."
echo "   A Cloudflare page will open. If you don't have an account yet, sign up (the free plan is enough)."
echo "   Then, in your profile, turn on two-step verification (My Profile > Authentication)."
sleep 2
open "https://dash.cloudflare.com/sign-up"
pause "When you're signed in, press Return."

echo ""
echo "Step 2 of 5: your workers.dev name."
echo "   A page will open. Click \"Workers & Pages\" if it isn't already open. If Cloudflare asks you to"
echo "   choose a workers.dev subdomain, pick one (for example your name). It becomes part of the server's"
echo "   web address, e.g. clean-page-feedback.YOURNAME.workers.dev. If it doesn't ask, it's already set."
sleep 2
open "https://dash.cloudflare.com/?to=/:account/workers-and-pages"
pause "When that's done, press Return."

echo ""
echo "Step 3 of 5: your account ID, into GitHub."
echo "   On the Workers & Pages page, find \"Account ID\" (on the right, or under Account details) and copy it."
echo "   A GitHub page will open. On it:"
echo "     1. In \"Name\", type:   CLOUDFLARE_ACCOUNT_ID"
echo "     2. Click in \"Secret\" and paste (Command V)."
echo "     3. Click \"Add secret\"."
pause "When you've copied the account ID, press Return to open GitHub."
secret_page
pause "When you've clicked \"Add secret\", press Return."

echo ""
echo "Step 4 of 5: a limited Cloudflare key, into GitHub."
echo "   A Cloudflare page will open with the key's permissions already filled in. On it:"
echo "     1. Check the name is \"Clean Page feedback server\" and it lists three permissions:"
echo "        Workers Scripts: Edit, D1: Edit, Account Settings: Read."
echo "     2. Leave Token expiration on \"No expiration\" and IP address filtering empty."
echo "     3. Click \"Continue to summary\", then \"Create Token\", then copy the token."
echo "   Cloudflare shows it only once. Don't paste it anywhere except GitHub (not in the chat with Claude)."
echo "   (If the page shows no permissions, Cloudflare has changed it: tell Claude, with a screenshot.)"
sleep 2
# Cloudflare's "template URL": the permissions this key needs, nothing more
open "https://dash.cloudflare.com/profile/api-tokens?permissionGroupKeys=%5B%7B%22key%22%3A%22workers_scripts%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22d1%22%2C%22type%22%3A%22edit%22%7D%2C%7B%22key%22%3A%22account_settings%22%2C%22type%22%3A%22read%22%7D%5D&accountId=%2A&zoneId=all&name=Clean%20Page%20feedback%20server"
pause "When you've copied the token, press Return to open GitHub."
echo "   On the GitHub page:"
echo "     1. In \"Name\", type:   CLOUDFLARE_API_TOKEN"
echo "     2. Click in \"Secret\" and paste (Command V)."
echo "     3. Click \"Add secret\"."
secret_page
pause "When you've clicked \"Add secret\", press Return."
printf '' | pbcopy

echo ""
echo "Step 5 of 5: your feedback key (for reading reports), into GitHub and your Keychain."
SERVICE="Clean Page feedback key"
KEY="$(security find-generic-password -s "$SERVICE" -w 2>/dev/null)"
if [ -z "$KEY" ]; then
    KEY="$(openssl rand -hex 32)"
    security add-generic-password -s "$SERVICE" -a "$USER" -w "$KEY" -U >/dev/null 2>&1 || {
        echo "   The key couldn't be saved in your Keychain. Tell Claude."; pause "Press Return to close."; exit 1; }
    echo "   A new key was made and saved in your Keychain as \"$SERVICE\"."
else
    echo "   Using the key already in your Keychain (\"$SERVICE\")."
fi
printf '%s' "$KEY" | pbcopy
KEY=""
echo "   The key is now on your clipboard (not shown here on purpose). On the GitHub page:"
echo "     1. In \"Name\", type:   FEEDBACK_ADMIN_TOKEN"
echo "     2. Click in \"Secret\" and paste (Command V)."
echo "     3. Click \"Add secret\"."
sleep 2
secret_page
pause "When you've clicked \"Add secret\", press Return."
printf '' | pbcopy
echo "   The clipboard has been cleared."

echo ""
echo "All set. Tell Claude that feedback is set up; Claude will put the server on Cloudflare and give you"
echo "the address of your reports page. To read reports there, you'll paste the feedback key once:"
echo "open Keychain Access, find \"$SERVICE\", double-click it and tick \"Show password\" to copy it."
pause "Press Return to close."
