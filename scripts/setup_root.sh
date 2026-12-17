#!/system/bin/sh
# setup_root.sh — выполняется НА СТАНЦИИ от root через esc-shell:
#
#   adb shell "cd /data/local/tmp && ./root-bridge-0921-cred-trace-6000 esc-shell < setup_root.sh"
#
# Раскладывает постоянный root: /odm (rootd + Dropbear + watchdog'и) и /data/root.
# Все файлы уже должны лежать в /data/local/tmp (их кладёт 02_root_0921.sh).
# Ничего не пишет в /system, /vendor, /boot, vbmeta.

PATH=/sbin:/system/sbin:/system/bin:/system/xbin:/vendor/bin:/vendor/xbin:/odm/bin:/data/local/tmp:$PATH
T=/data/local/tmp

say() { echo "[*] $*"; }
die() { echo "[-] $*"; exit 1; }

[ "$(id -u)" = "0" ] || die "setup_root.sh must run as root (uid=$(id -u))"
[ -f "$T/permissive" ] || die "missing $T/permissive (сначала 02_root_0921.sh)"
[ -f "$T/rootd" ] || die "missing $T/rootd"

say "remount /odm rw"
mount -o remount,rw /odm || die "cannot remount /odm rw"

# --- /data/root: приватное состояние rootd (не world-writable!) -----------------
say "/data/root (700 root, shell_data_file)"
mkdir -p /data/root
chown 0:0 /data/root
chmod 700 /data/root
chcon u:object_r:shell_data_file:s0 /data/root 2>/dev/null

# --- /odm/bin -------------------------------------------------------------------
say "copy /odm/bin"
mkdir -p /odm/bin /odm/etc/init
cp "$T/permissive"    /odm/bin/permissive
cp "$T/rootd"         /odm/bin/rootd
cp "$T/dropbearmulti" /odm/bin/dropbearmulti
ln -sf dropbearmulti /odm/bin/dropbear
ln -sf dropbearmulti /odm/bin/dropbearkey
ln -sf dropbearmulti /odm/bin/dbclient
ln -sf dropbearmulti /odm/bin/scp
cp "$T/audiosink" /odm/bin/audiosink
for f in fix-enforce.sh start-dropbear.sh adbd-watchdog.sh start-mediadaemon.sh su media-seek mediaseeker.dex; do
    [ -f "$T/$f" ] && cp "$T/$f" /odm/bin/$f
done
for f in bash neofetch start-airplay2.sh start-quasar.sh; do
    [ -f "$T/$f" ] && cp "$T/$f" /odm/bin/$f
done

# --- /odm/etc -------------------------------------------------------------------
say "copy /odm/etc/init + configs"
cp "$T/rootd.rc" "$T/zz-adbd.rc" "$T/zz-permissive.rc" /odm/etc/init/
cp "$T/enforce-watchdog.sh" /odm/etc/init/enforce-watchdog.sh
cp "$T/led_brightness" /odm/etc/led_brightness 2>/dev/null || echo 40 > /odm/etc/led_brightness
echo blocked > /odm/.ota_blocked

say "permissions"
chmod 755 /odm/bin/*
[ -f /odm/bin/mediaseeker.dex ] && chmod 644 /odm/bin/mediaseeker.dex
chmod 644 /odm/etc/init/*.rc /odm/etc/led_brightness
chmod 755 /odm/etc/init/*.sh

# --- SELinux labels (важно! см. docs/persistence.md) ---------------------------
say "SELinux labels"
# rootd запускает init как сервис -> ему нужен adbd_exec.
# Его sh-дети работают в u:r:shell:s0 -> остальным файлам в /odm/bin нужен shell_exec.
for f in /odm/bin/*; do
    b=${f##*/}
    if [ "$b" = "rootd" ]; then chcon u:object_r:adbd_exec:s0 "$f"
    else chcon u:object_r:shell_exec:s0 "$f"; fi
done
chcon u:object_r:vendor_configs_file:s0 /odm/etc/init/* /odm/etc/led_brightness 2>/dev/null

# --- /data/root/cmdin: что исполнит rootd при загрузке --------------------------
say "cmdin"
cp "$T/cmdin" /data/root/cmdin
: > /data/root/rootcmd
: > /data/root/rootd.log
: > /data/root/rout
chown 0:0 /data/root/cmdin /data/root/rootcmd /data/root/rootd.log /data/root/rout
chmod 600 /data/root/cmdin /data/root/rootcmd /data/root/rootd.log /data/root/rout
chcon u:object_r:shell_data_file:s0 /data/root/* 2>/dev/null

# --- Dropbear authorized_keys ---------------------------------------------------
say "Dropbear authorized_keys"
mkdir -p /data/dropbear/.ssh
chmod 755 /data/dropbear
chmod 700 /data/dropbear/.ssh
if [ -f "$T/authorized_keys" ]; then
    cat "$T/authorized_keys" >> /data/dropbear/.ssh/authorized_keys
    sort -u /data/dropbear/.ssh/authorized_keys -o /data/dropbear/.ssh/authorized_keys
    chmod 600 /data/dropbear/.ssh/authorized_keys
fi

# --- закончить ------------------------------------------------------------------
sync
mount -o remount,ro /odm 2>/dev/null

say "start services now (needed to test before reboot)"
/odm/bin/start-dropbear.sh
nohup /odm/bin/adbd-watchdog.sh </dev/null >/dev/null 2>&1 &
[ -x /odm/bin/start-mediadaemon.sh ] && nohup /odm/bin/start-mediadaemon.sh </dev/null >/dev/null 2>&1 &

echo "[+] setup_root.sh: done. Сделайте reboot и проверьте (03_verify.sh)."
