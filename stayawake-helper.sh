#!/bin/sh
# Stay Awake helper. Installed root-owned at
# /Library/PrivilegedHelperTools/com.alfonsokim.stayawake.sh and allowed to run
# without a password (only with "on" or "off") via /etc/sudoers.d/stayawake.
#   on:  no sleep even with the lid closed, screen never turns off
#   off: sleep normally again and restore the previous screen-off timer
STATE=/Library/Preferences/com.alfonsokim.stayawake.displaysleep
PMSET=/usr/bin/pmset
get() { "$PMSET" -g | /usr/bin/awk -v k="$1" '$1==k {print $2; exit}'; }
case "$1" in
  on)
    # Only remember the timer when coming from "off", so pressing on twice keeps it.
    if [ "$(get SleepDisabled)" != "1" ]; then
      cur=$(get displaysleep)
      case "$cur" in ''|*[!0-9]*) cur=10 ;; esac
      [ "$cur" = "0" ] && cur=10
      echo "$cur" > "$STATE"
    fi
    "$PMSET" -a disablesleep 1 && "$PMSET" -a displaysleep 0
    ;;
  off)
    prev=$(/bin/cat "$STATE" 2>/dev/null)
    case "$prev" in ''|*[!0-9]*) prev=10 ;; esac
    "$PMSET" -a disablesleep 0 && "$PMSET" -a displaysleep "$prev"
    ;;
  *)
    echo "usage: $0 on|off" >&2
    exit 2
    ;;
esac
