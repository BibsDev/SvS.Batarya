#!/bin/bash
# SvS.Batarya kaldırma: sudo Scripts/uninstall.sh   (şarj aletini ve uykuyu mutlaka normale döndürür)
set -u
[ "$(id -u)" = 0 ] || { echo "Lütfen sudo ile çalıştırın: sudo $0"; exit 1; }
USER_NAME="${SUDO_USER:-}"
SUP="/Library/Application Support/SvS.Batarya"

launchctl bootout system /Library/LaunchDaemons/com.svs.batarya.daemon.plist 2>/dev/null
[ -x "$SUP/smcctl" ] && "$SUP/smcctl" CHIE 00   # emniyet: şarj aleti açık kalsın
if grep -q '"sleepDisabledByUs" : true' "$SUP/state.json" 2>/dev/null; then
  # macOS prizi görmeden uyku serbest kalırsa kapağı kapalı Mac uyur: önce prizi görmesini bekle.
  for i in $(seq 1 15); do pmset -g batt | grep -q "AC Power" && break; sleep 1; done
  sleep 3
  pmset -a disablesleep 0
fi
rm -f /Library/LaunchDaemons/com.svs.batarya.daemon.plist
# macOS'un kendi şarj sınırını kaldır (önce %100 = sınırsız, sonra kapalı).
MCL=com.apple.smartcharging.topoffprotection
defaults write $MCL MCLFeatureState -int 1; defaults write $MCL mclLimitValue -int 100
notifyutil -p com.apple.smartcharging.defaultschanged; sleep 2
defaults write $MCL MCLFeatureState -int 0
notifyutil -p com.apple.smartcharging.defaultschanged

if [ -n "$USER_NAME" ]; then
  UID_=$(id -u "$USER_NAME"); HOME_=$(dscl . -read "/Users/$USER_NAME" NFSHomeDirectory | awk '{print $2}')
  launchctl bootout "gui/$UID_" "$HOME_/Library/LaunchAgents/com.svs.batarya.plist" 2>/dev/null
  rm -f "$HOME_/Library/LaunchAgents/com.svs.batarya.plist"
fi
pkill -x SvS.Batarya 2>/dev/null
rm -rf /Applications/SvS.Batarya.app "$SUP" /Library/Logs/SvS.Batarya.log
echo "SvS.Batarya kaldırıldı. Şarj ve uyku normale döndü."
