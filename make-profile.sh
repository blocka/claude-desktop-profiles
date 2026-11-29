#!/bin/bash
# Create a Dock launcher that runs Claude Desktop on its own profile.
# Usage: ./make-profile.sh <name>     e.g. ./make-profile.sh work
set -euo pipefail

name="${1:-}"
if [[ ! "$name" =~ ^[A-Za-z0-9_-]+$ ]]; then
  echo "usage: $0 <name>   (letters, digits, - and _ only)" >&2
  exit 1
fi

claude=/Applications/Claude.app
[[ -d "$claude" ]] || { echo "Claude Desktop not found at $claude" >&2; exit 1; }

app="$HOME/Applications/Claude ($name).app"
mkdir -p "$HOME/Applications"

# Starts Claude with --user-data-dir if this profile isn't running yet;
# otherwise focuses the running window (two copies on one profile corrupt it).
osacompile -o "$app" -e "set d to POSIX path of (path to home folder) & \"Library/Application Support/Claude-accounts/$name\"
set p to do shell script \"pgrep -f \" & quoted form of (\"[M]acOS/Claude --user-data-dir=\" & d & \"\$\") & \" | head -1; true\"
if p is \"\" then
	do shell script \"mkdir -p \" & quoted form of d & \" && open -n -a Claude --args --user-data-dir=\" & quoted form of d
else
	try
		tell application \"System Events\" to set frontmost of (first process whose unix id is (p as integer)) to true
	end try
end if"

cp "$claude/Contents/Resources/electron.icns" "$app/Contents/Resources/applet.icns"
codesign --force -s - "$app" 2>/dev/null
touch "$app"

echo "Created: $app"
echo "Profile: ~/Library/Application Support/Claude-accounts/$name"
