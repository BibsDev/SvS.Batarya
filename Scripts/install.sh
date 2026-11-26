#!/bin/bash
# SvS.Batarya kurulumu: sudo Scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/.."
[ "$(id -u)" = 0 ] || { echo "Lütfen sudo ile çalıştırın: sudo $0"; exit 1; }
USER_NAME="${SUDO_USER:?sudo ile normal kullanıcıdan çalıştırın}"
USER_ID=$(id -u "$USER_NAME")
USER_HOME=$(dscl . -read "/Users/$USER_NAME" NFSHomeDirectory | awk '{print $2}')

APP_NAME="SvS.Batarya"
SUP="/Library/Application Support/SvS.Batarya"
DAEMON_PLIST=/Library/LaunchDaemons/com.svs.batarya.daemon.plist
AGENT_PLIST="$USER_HOME/Library/LaunchAgents/com.svs.batarya.plist"

[ -x build/svsbataryad ] && [ -d "build/$APP_NAME.app" ] || sudo -u "$USER_NAME" Scripts/build.sh

# --- Eski "ChargeLimiter" kurulumundan geçiş ---
OLD_SUP="/Library/Application Support/ChargeLimiter"
if [ -f /Library/LaunchDaemons/com.chargelimiter.daemon.plist ] || [ -d "$OLD_SUP" ]; then
  echo "Eski ChargeLimiter kurulumu kaldırılıyor (ayarlar taşınacak)..."
  # bootout SIGTERM gönderir: eski servis şarj aletini açar ve uykuyu geri alır
  launchctl bootout system /Library/LaunchDaemons/com.chargelimiter.daemon.plist 2>/dev/null || true
  rm -f /Library/LaunchDaemons/com.chargelimiter.daemon.plist
  mkdir -p "$SUP"
  [ -f "$OLD_SUP/config.json" ] && [ ! -f "$SUP/config.json" ] && cp "$OLD_SUP/config.json" "$SUP/config.json"
  rm -rf "$OLD_SUP" /Library/Logs/ChargeLimiter.log
  launchctl bootout "gui/$USER_ID" "$USER_HOME/Library/LaunchAgents/com.chargelimiter.app.plist" 2>/dev/null || true
  rm -f "$USER_HOME/Library/LaunchAgents/com.chargelimiter.app.plist"
  pkill -x ChargeLimiter 2>/dev/null || true
  rm -rf /Applications/ChargeLimiter.app
fi

# --- Çakışan araçlar ---
if pgrep -f co.palokaj.battery >/dev/null || launchctl print "gui/$USER_ID/com.battery.app" >/dev/null 2>&1; then
  echo "UYARI: battery.app çalışıyor; şarj aletini kendi kendine açıp bu uygulamayla çakışır."
  echo "       Durdurmak için:  battery maintain stop  ve battery.app'i girişte açılmaktan çıkarın."
fi
pgrep -x AlDente >/dev/null && echo "UYARI: AlDente çalışıyor; aynı anda kullanmayın."

# --- Servis ---
launchctl bootout system "$DAEMON_PLIST" 2>/dev/null || true   # güncelleme durumunda
mkdir -p "$SUP"
install -o root -g wheel -m 755 build/svsbataryad build/smcctl "$SUP/"
chown root:admin "$SUP"; chmod 775 "$SUP"
if [ ! -f "$SUP/config.json" ]; then
  printf '{\n  "enabled" : true,\n  "keepAwakeLidClosed" : true,\n  "lower" : 20,\n  "upper" : 80\n}\n' > "$SUP/config.json"
fi
chown root:admin "$SUP/config.json"; chmod 664 "$SUP/config.json"
install -o root -g wheel -m 644 Resources/com.svs.batarya.daemon.plist "$DAEMON_PLIST"
launchctl bootstrap system "$DAEMON_PLIST"

# --- Uygulama + girişte başlatma ---
pkill -x "$APP_NAME" 2>/dev/null || true
rm -rf "/Applications/$APP_NAME.app"
cp -R "build/$APP_NAME.app" /Applications/
chown -R "$USER_NAME":admin "/Applications/$APP_NAME.app"
mkdir -p "$USER_HOME/Library/LaunchAgents"
install -o "$USER_NAME" -g staff -m 644 Resources/com.svs.batarya.plist "$AGENT_PLIST"
launchctl bootout "gui/$USER_ID" "$AGENT_PLIST" 2>/dev/null || true
launchctl bootstrap "gui/$USER_ID" "$AGENT_PLIST"

sleep 2
echo "--- servis günlüğü ---"; tail -5 /Library/Logs/SvS.Batarya.log 2>/dev/null || true
echo "--- durum ---"; cat "$SUP/state.json" 2>/dev/null || echo "(henüz yok)"
echo "Kurulum tamam. Menü çubuğunda SvS.Batarya simgesi görünmeli."
