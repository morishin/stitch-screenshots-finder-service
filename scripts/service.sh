#!/bin/bash
set -uo pipefail

# Finder runs Services in a non-login shell that does not source ~/.zshrc etc.,
# so add the locations `make install` may put the binary in.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"

notify() {
  local title=$1 message=$2
  message=$(printf '%s' "$message" | sed 's/\\/\\\\/g; s/"/\\"/g')
  osascript -e "display notification \"${message}\" with title \"${title}\""
}

BIN=$(command -v screenshot-stitch) || {
  notify "Stitch Screenshots" "screenshot-stitch not found. Run make install in the repository."
  exit 1
}

if [ "$#" -lt 2 ]; then
  notify "Stitch Screenshots" "Select two or more images."
  exit 0
fi

ERR=$(mktemp)
if OUT=$("$BIN" "$@" 2>"$ERR"); then
  notify "Stitch Screenshots" "Saved $(basename "$OUT")"
  open -R "$OUT"
else
  notify "Stitch Screenshots failed" "$(sed 's/^screenshot-stitch: //' "$ERR")"
fi
rm -f "$ERR"
