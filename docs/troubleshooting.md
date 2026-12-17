# Грабли и их лечение

Собрано на реальных запусках 0921 (16–17 декабря 2026). Если симптом не описан — смотрите
`logcat -d | grep -iE 'avc|denied'` и `/data/root/rootd.log`.

---

## A. Эксплойт

### `esc-flip`: `reader bring-up failed` / `RESULT: ... FAILED`

Случается нерегулярно (состояние GPU/памяти после загрузки). Что делать:
1. Повторить `permissive esc-flip 0x291352c 1 0` 3–5 раз с паузой 2 с.
2. Перезагрузить станцию (`adb reboot`), подождать 3+ минуты, повторить.
3. Проверить, что `getprop ro.build.display.id` = `...5000000921` и `uname -a` = `4.9.113 ... Oct 16 2026`.

### `root-bridge`: `accepted=0` на таблице reader'а

```
reclaim diag: valid=1 first=2 last=2 contiguous=1 same_flags=1 range_ok=0 unique=1 accepted=0
```

Это состояние до нашего патча; в рабочем файле `root-bridge-0921-cred-trace-6000`
mmap переведён на `0x60000000` → `accepted=1`. Если у вас всё же `accepted=0`:
- убедитесь, что используете именно `files/root-bridge-0921-cred-trace-6000`
  (SHA-256 `9bfc4632…`, а не `root-bridge` с `f53c…`);
- ребут, 3 минуты, сначала успешный `esc-flip`, потом root-bridge;
- не запускайте подряд десятки раз — состояние GPU портится.

### `root-bridge` не находит `init_task` / `init_cred` / `own task not located`

Обычно плавающая нестабильность reader'а. Ребут → 3 минуты → `esc-flip` → `esc-shell`.
Лог сканирования: `scan: ... hit ...`, `init_cred PA ...`.

### После `esc-flip` `getenforce` всё ещё Enforcing

- Проверьте: `cat /sys/fs/selinux/enforce` — должен быть 0.
- Иногда нужен userspace-сброс: `/vendor/bin/setenforce 0` или `echo 0 > /sys/fs/selinux/enforce`.
- `esc-flip` мог не найти адрес — повторить.
- Убедитесь, что ядро 0921 (адрес 0x291352c); на 1119/20201111 адрес другой.

### `mount -o remount,rw /odm` → Permission denied

Вы не root (uid 2000) или SELinux Enforcing. Нужен успешный `esc-shell` (uid 0) и/или Permissive.
Проверьте `id`: должен быть `uid=0(root)`.

---

## B. После установки / после перезагрузки

### После ребута не поднялись rootd / Dropbear / Permissive

Почти всегда — **SELinux-метки** (или права). Симптомы в `logcat -d | grep avc`:

- `avc: denied { execute } ... scontext=u:r:shell:s0` на `/odm/bin/*.sh` — скрипты имеют
  `adbd_exec`, а должны `shell_exec`;
- `avc: denied { getattr } ... path="/data/root"` — `/data/root` не `shell_data_file`;
- `avc: denied ... /odm/etc/init/...` — проверьте `vendor_configs_file`.

Что сделать:
```sh
# через esc-shell / SSH root:
mount -o remount,rw /odm
sh /data/local/tmp/relabel_odm.sh        # или вручную chcon (см. persistence.md)
sync; mount -o remount,ro /odm
```
Проверить метки: `ls -lZ /odm/bin | head`.

**Итоговая раскладка:**
- `/odm/bin/rootd` → `adbd_exec:s0`;
- остальные `/odm/bin/*` → `shell_exec:s0`;
- `/data/root` и файлы → `shell_data_file:s0`;
- `/odm/etc/init/*` → `vendor_configs_file:s0`.

### После ребута Permissive не включается

Цепочка: init → `rootd` → `/data/root/cmdin` → `/odm/bin/fix-enforce.sh` → `permissive esc-flip`.
Проверьте:
1. `ps -A | grep rootd` — жив ли;
2. `cat /data/root/rootd.log` — доходит ли до `fix-enforce: ... final enforce=0`;
3. `/odm/bin/permissive` на месте, `chmod 755`;
4. `cmdin` — 4 строки, первая `/odm/bin/fix-enforce.sh &`.

Если rootd мёртв — чаще всего метка `/odm/bin/rootd` (должна быть `adbd_exec`) или сам
`/odm/bin/rootd` перезаписан не тем файлом. Положите `files/rootd` (SHA `0a8696…`).

### rootd не запускается: он читает старые пути /data/local/tmp

Значит взят штатный rootd (`9d7735…`), а не наш пропатченный (`0a8696…`).
Проверьте: `strings /odm/bin/rootd | grep data/` — должно быть `/data/root/...`.
`strings` на станции может не быть — `grep -a data/root /odm/bin/rootd`.

### SSH: `Bad public key options`

Dropbear не понимает опцию `from=` в строке authorized_keys (в нашей сборке 2024.85):
уберите `from="..."` из строки ключа (или добавьте простой ключ без опций). Формат:
`ssh-ed25519 AAAA... comment`. Права: `/data/dropbear/.ssh` 700,
`authorized_keys` 600, владелец root.

### SSH не пускает, ключа нет

Положить свой публичный ключ:
```sh
adb push ~/.ssh/id_ed25519.pub /data/local/tmp/authorized_keys
# через esc-shell (root):
cat /data/local/tmp/authorized_keys >> /data/dropbear/.ssh/authorized_keys
chmod 600 /data/dropbear/.ssh/authorized_keys
```
Или перегенерировать host-keys: удалить `/data/dropbear/dropbear_*_host_key`, запустить
`/odm/bin/start-dropbear.sh`.

### Порт 2222 не слушает

- `ps -A | grep dropbear`; `cat /data/dropbear/dropbear.log`.
- `start-dropbear.sh` ждёт Permissive до 60 с — если Permissive не поднялся, dropbear не стартует.
- Запустить вручную: `/odm/bin/start-dropbear.sh` (от root).

### ADB 5555 пропал после ребута

`adbd-watchdog.sh` должен поднять: `settings put global adb_enabled 1`,
`setprop service.adb.tcp.port 5555`, перезапуск `adbd`.
Проверьте `settings get global adb_enabled`, `getprop init.svc.adbd`, `getprop service.adb.tcp.port`.
С Mac: `adb kill-server; adb connect <IP>:5555`.
Если adb пишет `unauthorized` — ключ Mac не в `/data/misc/adb/adb_keys` (обычно ок после
подключения с подтверждением на экране ТВ).

### Странный/отсутствующий root после включения ADB-watchdog'а

`adbd-watchdog.sh` — не только watchdog: он раз в 10 с делает OTA-guard, яркость LED,
и следит за MediaDaemon. Если вы меняли яркость — она вернётся к `/odm/etc/led_brightness`
(40) при рестарте `com.yandex.io.sdk`.

---

## C. OTA / прочее

### `pm disable-user com.yandex.launcher.updaterapp` → SecurityException

Хотя у root'а есть права, пакет protected: `Cannot disable a protected package`. Это нормально.
OTA блокируем iptables (UID 10034) + чисткой кэша + watchdog'ами — см.
[ota-block.md](ota-block.md).

### После OTA станция на 1119, root пропал

`/odm` перезаписан стоком 1119 (`odm.new.dat.br`), `/system` 1119, hosts сброшен.
`/data` обычно выживает. На 1119 root мы не получили: `permissive esc-flip 0x291352c` →
`reader bring-up failed`; `esc-write \sid` → `sid window failed`; `/odm` ro.
Путь назад — откат 1119→0921: [downgrade-1119-to-0921.md](downgrade-1119-to-0921.md) (AliceBridge manual без сброса или сброс → заводская → lite-kit), затем заново по README.

### После правки cmdin сервисы задвоились

`rootd` перечитывает `cmdin` и снова выполняет все строки. Если строка запускает долгоживущий
процесс (watchdog/daemon) без защиты — получите два экземпляра. Делайте guard по pid-файлу:

```sh
[ -f /data/root/xxx.pid ] && kill -0 $(cat /data/root/xxx.pid) 2>/dev/null && exit 0
echo $$ > /data/root/xxx.pid
```

### Что НЕЛЬЗЯ делать

- `mount -o remount,rw /system` / править /system, /vendor, /boot, vbmeta — сломаете AVB/dm-verity.
- factory reset после установки — `/data/root` и `/data/dropbear` исчезнут.
- `svc wifi disable` — потеряете сеть (без неё нет и ADB/SSH).
- Снимать iptables-правило апдейтера.
