# Постоянный root: /odm, rootd, watchdog'и, SELinux-метки

Цель: после перезагрузки всё поднимается само — Permissive, Dropbear SSH (2222), ADB 5555,
OTA-блок. Достигается это тем, что наши файлы лежат в `/odm` (его init читает) и `/data/root`.

## 1. Цепочка загрузки

```
Android init
 ├─ /odm/etc/init/rootd.rc
 │     service rootd /odm/bin/rootd  (user root, group root shell, disabled)
 │     on property:sys.boot_completed=1 → start rootd
 │        └─ rootd читает /data/root/cmdin (4 строки) и выполняет каждую:
 │             /odm/bin/fix-enforce.sh &      → esc-flip → Permissive → start-dropbear.sh
 │             /odm/bin/start-dropbear.sh &   → Dropbear :2222
 │             /odm/bin/adbd-watchdog.sh &    → ADB 5555, OTA guard, LED, MediaDaemon
 │             /odm/bin/start-mediadaemon.sh &→ MediaDaemon :4545
 ├─ /odm/etc/init/zz-adbd.rc
 │     on boot_completed: service.adb.tcp.port=5555 → stop adbd; start adbd
 └─ /odm/etc/init/zz-permissive.rc
       write enforce 0; ...; exec sh -c "nohup enforce-watchdog.sh &"
```

### `rootd` и `/data/root/cmdin`

`/odm/bin/rootd` (8 400 байт) — небольшой сервис-загрузчик: читает файл-список команд
`/data/root/cmdin` (по строке на команду), выполняет их через `sh -c` и пишет лог в
`/data/root/rootd.log`.

`/data/root/cmdin`:

```
/odm/bin/fix-enforce.sh &
/odm/bin/start-dropbear.sh &
/odm/bin/adbd-watchdog.sh &
/odm/bin/start-mediadaemon.sh &
```

- `rootd` реагирует на **изменение** файла: после правки `cmdin` команды из него выполняются заново.
  Поэтому, редактируя `cmdin`, помните, что сервисы запустятся повторно — у нас так однажды
  получился дубль демона (лечится pid-файлом/guard'ом в скрипте).
- Рядом лежат `rootcmd` (пустой), `rootd.log`, `rout` (stdout выполненных команд).

### Что делает `fix-enforce.sh`

```
echo 0 > /sys/fs/selinux/enforce; /vendor/bin/setenforce 0
OFFSET=0x291352c  (или 0x2a5052c для 20201111)
while [ "$(cat /sys/fs/selinux/enforce)" = "1" ]; do
    /odm/bin/permissive esc-flip $OFFSET 1 0
    sleep 3
done
echo "fix-enforce: ... final enforce=$ENF" >> /data/root/rootd.log
/odm/bin/start-dropbear.sh &
```

То есть после каждой загрузки SELinux снова переводится в Permissive (в Enforcing запись в
`/sys/fs/selinux/enforce` не проходит — помогает именно `esc-flip`).

### `start-dropbear.sh`

- ждёт Permissive (до 60 с), затем ещё раз `setenforce 0`;
- готовит `/data/dropbear/.ssh/authorized_keys` (600),
- **bind-mount `/data/dropbear/etc` → `/system/etc`**:
  на Android нет `/etc/passwd`, а Dropbear (собран с PAM-free логином) без него не пускает.
  Скрипт копирует `/system/etc/*` в `/data/dropbear/etc`, дописывает `passwd`, `shadow`,
  `shells`, `mkshrc`, `.bashrc`; потом `mount --bind /data/dropbear/etc /system/etc`
  (файлы: dirs 755, files 644, `chcon u:object_r:system_file:s0` — **нельзя chmod -R 644**:
  каталоги должны оставаться исполняемыми, иначе `permission denied`).
- генерирует host keys (`dropbear_ed25519_host_key`, `dropbear_rsa_host_key`) и `id_su`
  (ключ для `/odm/bin/su`, кладётся в authorized_keys с `from="127.0.0.1"`);
- запускает `dropbear -e -s -g -j -k -r <keys> -p 2222 -E` (фоновый лог
  `/data/dropbear/dropbear.log`).

### `adbd-watchdog.sh` (цикл 10 с)

- `ota_guard`: `iptables -I OUTPUT 1 -m owner --uid-owner 10034 -j REJECT`,
  чистка `/cache/ota_package/*`, `/data/ota_package/*`, `/cache/update_*.zip`,
  `/bkupgrade/update_*.img`, `rom_update.xml`, `downloads.xml`;
- `enforce` = 0; `settings put global adb_enabled 1`; `service.adb.tcp.port=5555`;
- если 5555 не слушает — перезапускает `adbd`;
- следит за MediaDaemon (`start-mediadaemon.sh`);
- выставляет яркость LED (`/sys/class/backlight/fb4/brightness`, значение из
  `/odm/etc/led_brightness` = 40) при старте/рестарте `com.yandex.io.sdk`.

### `enforce-watchdog.sh` (из `/odm/etc/init`, цикл 5 с)

Запасной watchdog: `enforce=0`, `service.adb.tcp.port=5555`, `start adbd`, ota_guard,
поднимает `adbd-watchdog.sh` и `start-dropbear.sh`, если они пропали.

### `zz-adbd.rc`, `zz-permissive.rc`

- `zz-adbd.rc`: на `sys.boot_completed=1` — port 5555 и перезапуск adbd.
- `zz-permissive.rc`: попытки `write /sys/fs/selinux/enforce 0` (в Enforcing обычная запись может
  не пройти — тогда срабатывает `fix-enforce.sh` через rootd), подгрузка `precompiled_sepolicy`
  и запуск `enforce-watchdog.sh`.

## 2. SELinux-метки и права (критично!)

Мы наступали на это несколько раз: при неверных метках после **холодной** загрузки
rootd/Dropbear падают, хотя «на горячую» всё работало. Итоговая конфигурация:

| Объект | Метка | Права |
|---|---|---|
| `/odm/bin/rootd` | `u:object_r:adbd_exec:s0` | 755 |
| `/odm/bin/*` (все остальные) | `u:object_r:shell_exec:s0` | 755 (mediaseeker.dex → 644) |
| `/odm/etc/init/*.rc`, `/odm/etc/led_brightness` | `u:object_r:vendor_configs_file:s0` | 644 |
| `/odm/etc/init/*.sh` | `u:object_r:vendor_configs_file:s0` | 755 |
| `/data/root` (каталог и файлы) | `u:object_r:shell_data_file:s0` | каталог 700 root, файлы 600 root |
| `/data/dropbear` | как есть | 755; `.ssh` 700; `authorized_keys` 600 |
| `/data/dropbear/etc` | `u:object_r:system_file:s0` | dirs 755, files 644 |

Почему так:

- `rootd` запускается init как сервис с `user root` → домен `u:r:adbd:s0` (отсюда `adbd_exec`).
- `rootd` выполняет `sh -c` для строк `cmdin` → дочерние процессы получают `u:r:shell:s0`.
  Поэтому **все** скрипты/бинарники в `/odm/bin` должны иметь `shell_exec` — с `adbd_exec`
  мы получали `avc: denied { execute } ... scontext=u:r:shell:s0`.
- `/data/root` — с меткой `shell_data_file` (с `system_data_file` был `avc denied getattr` и
  холодная загрузка ломалась). Каталог 700 root — чтобы никто под uid shell не мог подменить cmdin.
- `/odm/etc/init/*` — `vendor_configs_file` (как принято для /odm).

Быстро поправить после ручных правок: `sh relabel_odm.sh` (см. `scripts/relabel_odm.sh`).

## 3. Что мы поменяли в rootd (и зачем)

Штатный `rootd` из qprots читал `/data/local/tmp/cmdin`, `/data/local/tmp/rootcmd`,
`/data/local/tmp/rootd.log`, `/data/local/tmp/rout`. Но `/data/local/tmp` **доступен на запись
любому shell-приложению** — то есть любое приложение могло дописать туда команду и получить root.

Поэтому `files/rootd` пропатчен: строки путей заменены на `/data/root/...` (длина ELF не
изменилась, 8 400 байт; патч — замена строк в `.rodata`). Каталог `/data/root` — 700 root.
Сравнить: штатный `rootd` — SHA-256 `9d7735311659a54c689172c2fc3452e7c7e3886d698823ac1da60d03cd7970f0`,
наш — `0a86967b270942d01236c4a4662eecfbfa80dcffdf0e49ae6241499a8838ac66`.

`/data/local/tmp` после установки мы чистим (там остаётся только необходимое).

## 4. Как вносить изменения

```sh
ssh -p 2222 root@<IP>
mount -o remount,rw /odm
vi /odm/bin/...            # или scp
sh /data/local/tmp/relabel_odm.sh   # chcon/chmod
sync; mount -o remount,ro /odm
```

- Правка `cmdin` → rootd тут же перезапустит команды из него (сервисы стартуют повторно).
- `adbd-watchdog` раз в 10 с переустанавливает iptables-правило, так что если случайно
  удалили — вернётся; чтобы убрать OTA-блок — придётся отключить/удалить watchdog.

## 5. Откат

- Удалить `/odm/bin/*`, `/odm/etc/init/*`, `/odm/.ota_blocked`; вернуть стоковый `/odm`
  из бэкапа (если есть) → ребут. rootd/Dropbear пропадут.
- `rm -rf /data/root /data/dropbear` — состояние/ключи.
- После отката/после OTA: `/odm` снова стоковый; ADB остаётся, пока его не выключит
  обновление/настройки.

## 6. Логи и диагностика

```sh
tail -40 /data/root/rootd.log            # rootd/fix-enforce/watchdog
cat /data/dropbear/dropbear.log
logcat -d | grep -iE 'avc|denied'         # SELinux-отказы
ls -lZ /odm/bin /odm/etc/init /data/root  # метки
ps -A | grep -E 'rootd|dropbear|adbd'
```
