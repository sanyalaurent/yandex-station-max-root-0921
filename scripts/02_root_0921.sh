#!/usr/bin/env bash
# 02_root_0921.sh <station-ip> — получить root и поставить постоянный /odm.
# Фазы: push -> esc-flip (SELinux Permissive) -> root-bridge esc-shell < setup_root.sh
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FILES="$HERE/../files"

IP="${1:?usage: $0 <station-ip>}"
S="${IP}:5555"
T=/data/local/tmp

adb connect "$S" >/dev/null 2>&1 || true
adb -s "$S" wait-for-device

BUILD=$(adb -s "$S" shell getprop ro.build.display.id | tr -d '\r')
case "$BUILD" in
  *5000000921*) ;;
  *) echo "!!! Прошивка $BUILD — не 0921. Стоп."; exit 1 ;;
esac

echo "[1/4] push files"
adb -s "$S" push "$FILES/permissive" "$T/permissive" >/dev/null
adb -s "$S" push "$FILES/root-bridge-0921-cred-trace-6000" "$T/root-bridge-0921-cred-trace-6000" >/dev/null
for f in rootd dropbearmulti audiosink bash neofetch mediaseeker.dex media-seek su led_brightness \
         fix-enforce.sh adbd-watchdog.sh enforce-watchdog.sh start-dropbear.sh start-mediadaemon.sh \
         start-airplay2.sh start-quasar.sh rootd.rc zz-adbd.rc zz-permissive.rc cmdin; do
  [ -f "$FILES/$f" ] && adb -s "$S" push "$FILES/$f" "$T/$f" >/dev/null
done
adb -s "$S" push "$HERE/setup_root.sh" "$T/setup_root.sh" >/dev/null

# Свой SSH-ключ: все ~/.ssh/*.pub
if ls "$HOME"/.ssh/*.pub >/dev/null 2>&1; then
  cat "$HOME"/.ssh/*.pub > /tmp/authorized_keys.$$
  adb -s "$S" push /tmp/authorized_keys.$$ "$T/authorized_keys" >/dev/null
  rm -f /tmp/authorized_keys.$$
else
  echo "!! нет ~/.ssh/*.pub — SSH-вход по ключу не настроится (сгенерируйте ssh-keygen -t ed25519)"
fi

adb -s "$S" shell "chmod 755 $T/permissive $T/root-bridge-0921-cred-trace-6000 $T/setup_root.sh"

echo "[2/4] permissive esc-flip 0x291352c"
PERM=0
for i in 1 2 3 4 5; do
  adb -s "$S" shell "$T/permissive esc-flip 0x291352c 1 0" 2>/dev/null | grep -E "RESULT|FLIP" | tail -2 || true
  if [ "$(adb -s "$S" shell cat /sys/fs/selinux/enforce 2>/dev/null | tr -d '\r')" = "0" ]; then PERM=1; break; fi
  sleep 2
done
if [ "$PERM" != 1 ]; then
  echo "[-] esc-flip не переключил SELinux. Можно попробовать ещё раз (иногда reader не поднимается с первого раза) или перезагрузить станцию и повторить. Продолжаю всё равно..."
fi

echo "[3/4] root-bridge esc-shell < setup_root.sh"
adb -s "$S" shell "cd $T && ./root-bridge-0921-cred-trace-6000 esc-shell < setup_root.sh" 2>&1 | tee /tmp/root-0921-install.log | tail -30

echo "[4/4] после установки: проверьте"
echo "  adb -s $S shell 'ls -l /odm/bin /odm/etc/init; cat /odm/.ota_blocked'"
echo "  adb -s $S shell reboot   # затем scripts/03_verify.sh $IP"
