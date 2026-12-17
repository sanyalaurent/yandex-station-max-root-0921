#!/system/bin/sh
# Watchdog: SELinux Permissive, ADB 5555, Dropbear, adbd-watchdog, OTA guard
PATH=/system/bin:/system/xbin:/vendor/bin:/vendor/xbin:/odm/bin:$PATH
ota_guard() {
    # OTA block: reject updater UID 10034 network (V4/check_updates/download), wipe 1119 offer/cache
    iptables -C OUTPUT -m owner --uid-owner 10034 -j REJECT 2>/dev/null || \
        iptables -I OUTPUT 1 -m owner --uid-owner 10034 -j REJECT 2>/dev/null
    rm -f /cache/ota_package/* /data/ota_package/* /cache/update_*.zip /bkupgrade/update_*.img 2>/dev/null
    rm -f /data/data/com.yandex.launcher.updaterapp/shared_prefs/rom_update.xml 2>/dev/null
    rm -f /data/data/com.yandex.launcher.updaterapp/shared_prefs/downloads.xml 2>/dev/null
}

while true; do
    echo 0 > /sys/fs/selinux/enforce 2>/dev/null
    if [ "$(getprop service.adb.tcp.port)" != "5555" ]; then
        setprop service.adb.tcp.port 5555
        setprop persist.adb.tcp.port 5555
    fi
    if [ "$(getprop init.svc.adbd)" != "running" ]; then
        start adbd
    fi
    ota_guard
    pgrep -f '/odm/bin/adbd-watchdog.sh' >/dev/null 2>&1 || /odm/bin/adbd-watchdog.sh >/dev/null 2>&1 &
    pgrep -f 'dropbear.*2222' >/dev/null 2>&1 || /odm/bin/start-dropbear.sh >/dev/null 2>&1 &
    sleep 5
done
