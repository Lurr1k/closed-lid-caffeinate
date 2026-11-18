#!/bin/sh
set -eu
if [ "$(/usr/bin/id -u)" -ne 0 ]; then
    echo "Run with sudo after quitting Closed Lid Caffeinate."
    exit 1
fi
label=local.closed-lid-caffeinate.sleep
plist="/Library/LaunchDaemons/$label.plist"
helper="/Library/PrivilegedHelperTools/$label"
state='/Library/Application Support/Closed Lid Caffeinate'
if /bin/launchctl print "system/$label" >/dev/null 2>&1; then
    /bin/launchctl bootout "system/$label"
fi
if [ -e "$state/restore-sleep" ] && ! "$helper" --restore-only; then
    /bin/launchctl bootstrap system "$plist"
    echo "Sleep recovery is pending. The helper will retry."
    exit 1
fi
/bin/rm -f "$plist" "$helper"
if [ -d "$state" ]; then /bin/rmdir "$state"; fi
/bin/rm -rf '/Applications/Closed Lid Caffeinate.app'
/usr/sbin/pkgutil --forget local.closed-lid-caffeinate.pkg >/dev/null 2>&1 || true
