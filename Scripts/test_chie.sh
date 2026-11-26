#!/bin/bash
# CHIE testini yapar: şarj aletini 15 sn devre dışı bırakır, durumu kaydeder, geri alır.
set -u
SMC="$(cd "$(dirname "$0")/.." && pwd)/build/smcctl"
[ "$(id -u)" = 0 ] || { echo "sudo ile çalıştırın"; exit 1; }
trap '"$SMC" CHIE 00 >/dev/null; echo "[geri alındı] CHIE=$("$SMC" CHIE)"' EXIT
snap() {
  echo "== $1"; pmset -g batt | sed -n '1,2p'
  ioreg -rn AppleSmartBattery | grep -E '"(ExternalConnected|AppleRawExternalConnected|IsCharging|InstantAmperage|Amperage)" =' | sed 's/^[ |]*//'
  ioreg -rn AppleSmartBattery | grep -oE '"NotChargingReason"=[0-9]+'
  "$SMC" AC-W; "$SMC" CHIE
}
snap "ÖNCE"
"$SMC" CHIE 08 || exit 1
sleep 15
snap "CHIE=08 (adaptör kapalı)"
"$SMC" CHIE 00
sleep 8
snap "SONRA (CHIE=00)"
