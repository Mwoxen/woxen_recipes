#!/bin/bash
# Vælger samme Xcode i alle workflows: den ønskede version ($1), ellers nyeste stabile på runneren.
set -euo pipefail
REQUESTED_XCODE="${1:-}"
if [ -n "$REQUESTED_XCODE" ]; then
  XCODE_APP="/Applications/Xcode_${REQUESTED_XCODE}.app"
  if [ ! -d "$XCODE_APP" ]; then
    echo "::error::$XCODE_APP is not installed. Available:"; ls -d /Applications/Xcode*.app
    exit 1
  fi
else
  XCODE_APP=$(ls -d /Applications/Xcode_*.app | python3 -I -c '
import re, sys
apps = [l.strip() for l in sys.stdin if re.fullmatch(r"/Applications/Xcode_\d+(\.\d+)*\.app", l.strip())]
key = lambda p: [int(x) for x in re.search(r"Xcode_([\d.]+)\.app", p).group(1).split(".")]
print(max(apps, key=key))
')
fi
echo "Using $XCODE_APP"
sudo xcode-select -s "$XCODE_APP/Contents/Developer"
xcodebuild -version
