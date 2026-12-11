#!/bin/bash
# UI smoke test for the installed /Applications/Twinly.app, driven through the real menu bar.
# It only opens and closes windows; it never adds, changes or deletes twins.
#
# Needs: Accessibility and Screen Recording permission for the terminal that runs it.
# Usage: scripts/ui-smoke.sh
set -u
cd "$(dirname "$0")/ui"

build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
swiftc -O click.swift -o "$build/click" 2>/dev/null || { echo "Couldn't compile click.swift"; exit 1; }
swiftc -O windows.swift -o "$build/windows" 2>/dev/null || { echo "Couldn't compile windows.swift"; exit 1; }

failures=0
check() { # check "description" command...
  if "${@:2}"; then echo "✔ $1"; else echo "✘ $1"; failures=$((failures + 1)); fi
}
quiet() { "$@" >/dev/null; }
ax() { osascript -e "tell application \"System Events\" to tell process \"Twinly\" to $1" 2>/dev/null; }
frontmost() { osascript -e 'tell application "System Events" to get name of first process whose frontmost is true'; }
center_of() { # center_of "AX element" -> "x y"
  local f; f=$(ax "get {position, size} of $1" | tr -d ' ')
  IFS=, read -r x y w h <<< "$f"; echo "$((x + w / 2)) $((y + h / 2))"
}
panel_open() { ax 'get window 1' >/dev/null; }
open_panel() {
  for _ in 1 2 3; do
    panel_open && return 0
    read -r x y <<< "$(center_of 'menu bar item 1 of menu bar 2')"
    "$build/click" "$x" "$y"; sleep 1.2
  done
  panel_open
}
add_window_shown() { "$build/windows" | grep -q "^Add a Twin	0$"; }
add_window_hidden() { ! add_window_shown; }
twinly_in_front() { [ "$(frontmost)" = Twinly ]; }
menu_bar_only() { [ "$(osascript -e 'tell application "System Events" to get background only of process "Twinly"')" = true ]; }

pgrep -x Twinly >/dev/null || { open /Applications/Twinly.app; sleep 3; }
open -a Finder; sleep 1  # Start with another app in front, as a user would.

check "Menu bar icon opens the panel" open_panel
check "Panel shows the Open at login checkbox" quiet ax 'get checkbox 1 of group 1 of window 1'

if ax 'get button "Add a Twin…" of group 1 of window 1' >/dev/null; then add='button "Add a Twin…" of group 1 of window 1'
else add='button 1 of group 1 of window 1'; fi  # The + button when twins exist.
read -r x y <<< "$(center_of "$add")"; "$build/click" "$x" "$y"; sleep 2.5
check "Add a Twin window appears" add_window_shown
check "Twinly is the active app, so the window takes typing" twinly_in_front
check "Window lists installed apps" quiet ax 'get row 1 of outline 1 of scroll area 1 of group 1 of window "Add a Twin"'

osascript -e 'tell application "System Events" to key code 53'; sleep 1.5  # Escape
check "Escape closes the window" add_window_hidden
sleep 1
check "Twinly goes back to menu-bar-only" menu_bar_only

echo
[ "$failures" -eq 0 ] && echo "All checks passed." || echo "$failures check(s) failed."
exit "$failures"
