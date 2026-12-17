#!/system/bin/sh
# relabel_odm.sh — восстановить SELinux-метки /odm после ручных правок.
# Запускать на станции от root (по SSH или в esc-shell):
#   sh /data/local/tmp/relabel_odm.sh
mount -o remount,rw /odm
for f in /odm/bin/*; do
  b=${f##*/}
  if [ "$b" = "rootd" ]; then chcon u:object_r:adbd_exec:s0 "$f"
  else chcon u:object_r:shell_exec:s0 "$f"; fi
done
chcon u:object_r:vendor_configs_file:s0 /odm/etc/init/* /odm/etc/led_brightness 2>/dev/null
chmod 755 /odm/bin/*; chmod 644 /odm/bin/mediaseeker.dex 2>/dev/null
chmod 644 /odm/etc/init/*.rc /odm/etc/led_brightness; chmod 755 /odm/etc/init/*.sh
chcon -R u:object_r:shell_data_file:s0 /data/root 2>/dev/null
ls -lZ /odm/bin | head -24
echo RELABEL_DONE
