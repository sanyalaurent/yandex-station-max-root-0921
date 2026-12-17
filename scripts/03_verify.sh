#!/usr/bin/env bash
# 03_verify.sh <station-ip> — проверить состояние после перезагрузки.
set -uo pipefail
IP="${1:?usage: $0 <station-ip>}"
S="${IP}:5555"
adb connect "$S" >/dev/null 2>&1 || true
adb -s "$S" wait-for-device

echo "== identity =="
adb -s "$S" shell 'getprop ro.build.display.id; getenforce; id; uname -a'
echo "== helpers =="
adb -s "$S" shell 'ps -A | grep -E "rootd|dropbear|adbd" | head -12'
adb -s "$S" shell 'settings get global adb_enabled; getprop service.adb.tcp.port; netstat -ltn 2>/dev/null | grep -E ":2222|:5555" | head -4'
echo "== /odm =="
adb -s "$S" shell 'ls -lZ /odm/bin | head -24; echo ---; cat /odm/.ota_blocked; echo ---; ls -lZ /odm/etc/init'
echo "== /data/root =="
adb -s "$S" shell 'ls -lZ /data/root; echo ---; cat /data/root/cmdin'
echo "== OTA block =="
adb -s "$S" shell 'iptables -L OUTPUT -n -v | head -5; echo ---; ls /cache/ota_package 2>/dev/null | head -3'
echo "== ssh (нужен ключ) =="
if command -v ssh >/dev/null; then
  ssh -o StrictHostKeyChecking=no -o ConnectTimeout=5 -p 2222 root@"$IP" 'id; getenforce' 2>&1 | head -3 || true
fi
