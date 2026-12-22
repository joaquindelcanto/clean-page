#!/bin/bash
# One-time setup: lets Claude read feedback reports from your Mac. Double-click to run.
#
# Makes a key for Claude on the feedback server: it can list reports and see their pictures, set their status, add
# notes and mark them replied, but can't delete anything. The key is kept in two places only: your Mac's Keychain, and the file .feedback/read-key in this
# project folder, which git ignores, so it is never uploaded to GitHub. Claude reads reports with it through the
# Claude app's connection to this folder (tools/fetch-feedback.sh). It also goes into GitHub's encrypted secrets,
# so the server can recognise it.
cd "$(dirname "$0")/.." || exit 1

pause() { echo ""; read -r -p "$1" _; }

echo "Letting Claude read feedback reports"
echo "===================================="
SERVICE="Clean Page feedback read key"
KEY="$(security find-generic-password -s "$SERVICE" -w 2>/dev/null)"
if [ -z "$KEY" ]; then
    KEY="$(openssl rand -hex 32)"
    security add-generic-password -s "$SERVICE" -a "$USER" -w "$KEY" -U >/dev/null 2>&1 || {
        echo "The key couldn't be saved in your Keychain. Tell Claude."; pause "Press Return to close."; exit 1; }
    echo "A new key for Claude was made and saved in your Keychain as \"$SERVICE\"."
else
    echo "Using the key for Claude already in your Keychain (\"$SERVICE\")."
fi
mkdir -p .feedback
( umask 077; printf '%s' "$KEY" > .feedback/read-key )
if git check-ignore -q .feedback/read-key; then
    echo "Saved for Claude in .feedback/read-key (git ignores this folder, so it never goes to GitHub)."
else
    rm -f .feedback/read-key
    echo "Stopped: git would not ignore .feedback/. Sync the project with GitHub Desktop first, then run this again."
    pause "Press Return to close."; exit 1
fi

echo ""
echo "Now into GitHub's secrets. The key is on your clipboard (not shown here on purpose)."
printf '%s' "$KEY" | pbcopy
KEY=""
echo "   On the GitHub page:"
echo "     1. In \"Name\", type:   FEEDBACK_READ_TOKEN"
echo "     2. Click in \"Secret\" and paste (Command V)."
echo "     3. Click \"Add secret\"."
sleep 2
open "https://github.com/joaquindelcanto/clean-page/settings/secrets/actions/new"
pause "When you've clicked \"Add secret\", press Return."
printf '' | pbcopy
echo "   The clipboard has been cleared."
echo ""
echo "Last step, in a web browser: let Claude's connection reach the feedback server."
echo "   On claude.ai (it opens now), go to Capabilities, and add this to the allowed domains:"
echo "     clean-page-feedback.joaquin-delcanto.workers.dev"
sleep 2
open "https://claude.ai/settings"
echo ""
echo "Then tell Claude it's done."
pause "Press Return to close."
