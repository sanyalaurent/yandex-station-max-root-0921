#!/usr/bin/env bash
# 01_check.sh <station-ip> — проверки до старта.
set -euo pipefail
IP="${1:?usage: $0 <station-ip>}"
S="${IP}:5555"
adb connect "$S" >/dev/null 2>&1 || true
adb -s "$S" wait-for-device

echo "== build =="
BUILD=$(adb -s "$S" shell getprop ro.build.display.id | tr -d '\r')
echo "ro.build.display.id = $BUILD"
case "$BUILD" in
  *5000000921*) echo "OK: прошивка 0921" ;;
  *) echo "!!! Это НЕ 0921. Инструкция только для 5000000921 — СТОП."; exit 1 ;;
esac

echo "== platform =="
adb -s "$S" shell 'getprop ro.product.device; uname -a; getenforce; id'

echo "== adb =="
adb -s "$S" shell 'settings get global adb_enabled; getprop service.adb.tcp.port; getprop init.svc.adbd'

echo "== uptime (для стабильного читателя нужно >= 3 минут) =="
adb -s "$S" shell uptime

echo "== /odm =="
adb -s "$S" shell 'ls -la /odm 2>/dev/null | head'
