#!/bin/bash
# macOS yerel şarj sınırı (Manual Charge Limit) testi: sudo Scripts/test_mcl.sh
# Kablo takılı olmalı. Servis test boyunca durdurulur, sonunda eski haline döner.
set -u
[ "$(id -u)" = 0 ] || { echo "sudo ile çalıştırın"; exit 1; }
DOM=com.apple.smartcharging.topoffprotection
PL=/Library/LaunchDaemons/com.svs.batarya.daemon.plist
SMC="/Library/Application Support/SvS.Batarya/smcctl"

show() {
  echo "  battlimit : $(pmset -g battlimit | tr '\n' ' ')"
  echo "  batt      : $(pmset -g batt | tr '\n' ' ' | sed 's/  */ /g')"
  ioreg -rn AppleSmartBattery | grep -oE '"(IsCharging|ExternalConnected|NotChargingReason|AppleRawCurrentCapacity)"( = |=)[A-Za-z0-9]+' | tr '\n' ' '; echo
}
wait_update() { echo "  (pil verisi ~60 sn'de bir yenilenir, bekleniyor...)"; sleep 65; }

echo "== Önceki tercih değerleri"
defaults read $DOM 2>/dev/null || echo "  (yok)"
BK_STATE=$(defaults read $DOM MCLFeatureState 2>/dev/null || echo "")
BK_LIMIT=$(defaults read $DOM mclLimitValue 2>/dev/null || echo "")

echo "== Servis durduruluyor (şarj aleti açılır)"
launchctl bootout system "$PL" 2>/dev/null; sleep 1
"$SMC" CHIE 00
sleep 5; show

apply() {
  defaults write $DOM MCLFeatureState -int 1
  defaults write $DOM mclLimitValue -int "$1"
  notifyutil -p com.apple.smartcharging.defaultschanged
}

echo "== Sınır %80 uygulanıyor (pil %80 üstünde: şarj olmamalı, Mac prizden çalışmalı)"
apply 80; sleep 3; show
wait_update; show

echo "== Sınır %50 deneniyor (80 altı kabul ediliyor mu?)"
apply 50; sleep 3; show

echo "== Eski haline döndürülüyor"
if [ -n "$BK_STATE" ]; then defaults write $DOM MCLFeatureState -int "$BK_STATE"; else defaults delete $DOM MCLFeatureState 2>/dev/null; fi
if [ -n "$BK_LIMIT" ]; then defaults write $DOM mclLimitValue -int "$BK_LIMIT"; else defaults delete $DOM mclLimitValue 2>/dev/null; fi
notifyutil -p com.apple.smartcharging.defaultschanged
launchctl bootstrap system "$PL"
sleep 3; show
echo "== Bitti. Bu çıktının tamamını gönderin."
