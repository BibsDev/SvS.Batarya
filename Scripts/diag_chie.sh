#!/bin/bash
# Tanı: CHIE=08 iken güç gerçekten kesiliyor mu? sudo Scripts/diag_chie.sh
SMC="/Library/Application Support/SvS.Batarya/smcctl"
[ "$(id -u)" = 0 ] || { echo "sudo ile çalıştırın"; exit 1; }
olc() {
  ioreg -rn AppleSmartBattery | awk -v t="$1" '
    /"InstantAmperage" =/{a=$NF; if (a>9e18) a=a-18446744073709551616}
    /"ExternalConnected" =/{e=$NF}
    match($0,/"SystemPowerIn"=[0-9]+/){s=substr($0,RSTART+16,RLENGTH-16)}
    END{printf "%-28s pil=%+5d mA  adaptörden=%5.1f W  macOS harici=%s  ", t, a, s/1000, e}'
  "$SMC" CHIE
}
PLIST=/Library/LaunchDaemons/com.svs.batarya.daemon.plist
olc "0) servis çalışırken"
launchctl bootout system "$PLIST" 2>/dev/null   # test süresince servis CHIE'ye dokunmasın
trap 'launchctl bootstrap system "$PLIST" 2>/dev/null; echo "Servis yeniden başlatıldı."' EXIT
sleep 3
olc "1) servis durdu (CHIE=00)"
"$SMC" CHIE 08 >/dev/null; sleep 6; olc "2) 08 (kapalı)"
"$SMC" CHIE 00 >/dev/null; sleep 6; olc "3) 00 (açık)"
"$SMC" CHIE 08 >/dev/null; sleep 8; olc "4) 08 (kapalı)"
sleep 8;                          olc "5) 8 sn sonra"
"$SMC" CHIE 00 >/dev/null; sleep 2; "$SMC" CHIE 08 >/dev/null; sleep 8; olc "6) kısa 00→08"
