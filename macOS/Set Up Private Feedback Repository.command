#!/bin/bash
# One-time setup: lets Claude read and keep track of feedback reports without your Mac. Double-click to run.
#
# Claude's key (made by "Let Claude Read Feedback.command") goes into a PRIVATE GitHub repository,
# clean-page-feedback, as an encrypted secret. Claude then works with reports through that repository's own jobs,
# from any chat and with this Mac off. It's private because what people send, and the notes about it, must not be
# public; this project's repository is public. The key is never shown here, and the clipboard is cleared afterwards.
cd "$(dirname "$0")/.." || exit 1

pause() { echo ""; read -r -p "$1" _; }

echo "Private repository for feedback"
echo "==============================="
SERVICE="Clean Page feedback read key"
KEY="$(security find-generic-password -s "$SERVICE" -w 2>/dev/null)"
if [ -z "$KEY" ]; then
    echo "There's no key for Claude yet. Run \"Let Claude Read Feedback.command\" first, then this again."
    pause "Press Return to close."; exit 1
fi

echo ""
echo "1. Make the repository. On the GitHub page that opens:"
echo "     - the name is filled in: clean-page-feedback"
echo "     - make sure \"Private\" is chosen"
echo "     - leave everything else as it is, and click \"Create repository\"."
sleep 2
open "https://github.com/new?name=clean-page-feedback&visibility=private&description=Clean%20Page%20feedback%20tools%20(private)"
pause "When the repository is made, press Return."

echo ""
echo "2. Give it Claude's key. The key is on your clipboard (not shown here on purpose)."
printf '%s' "$KEY" | pbcopy
KEY=""
echo "   On the GitHub page that opens:"
echo "     1. In \"Name\", type:   FEEDBACK_READ_TOKEN"
echo "     2. Click in \"Secret\" and paste (Command V)."
echo "     3. Click \"Add secret\"."
sleep 2
open "https://github.com/joaquindelcanto/clean-page-feedback/settings/secrets/actions/new"
pause "When you've clicked \"Add secret\", press Return."
printf '' | pbcopy
echo "   The clipboard has been cleared."
echo ""
echo "Done. Tell Claude, and Claude will add what goes in the repository."
pause "Press Return to close."
