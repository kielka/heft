#!/bin/bash
pkill -x Heft
tccutil reset Accessibility pl.local.Heft
rm -rf /Applications/Heft.app
defaults delete pl.local.Heft 2>/dev/null || true
# signing certificate made by install.sh
security delete-keychain "$HOME/Library/Application Support/Heft/signing.keychain-db" 2>/dev/null || true
rm -rf "$HOME/Library/Application Support/Heft"
