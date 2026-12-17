#!/bin/bash
pkill -x Heft
tccutil reset Accessibility pl.local.Heft
rm -rf /Applications/Heft.app
defaults delete pl.local.Heft 2>/dev/null || true