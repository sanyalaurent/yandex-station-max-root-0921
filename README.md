# Яндекс Станция Макс — root на прошивке 0921

**Связанный проект** · [LED-матрица 25×16 и GIF-анимации](https://github.com/sanyalaurent/yandex-station-max-led) · [Скачать комплект](https://github.com/sanyalaurent/yandex-station-max-led/releases/latest/download/Station-Max-LED.zip) · [Параметры экрана](docs/led-matrix.md)

**Проверено на:** Яндекс Станция Макс (YNDX-00053, rev5, платформа `yandexstation_2`),
Android 9 (YaOS), прошивка **`PPR1.180610.011.5000000921`** — та самая, что стояла на станции
изначально (до OTA на 1119)
(`ro.build.fingerprint`: `Yandex/yandexstation_2/yandexstation_2:9/PPR1.180610.011/5000000921:user/release-keys`),
ядро `4.9.113 #1 SMP PREEMPT Fri Oct 16 15:04:15 MSK 2026 aarch64`.

**Что получаем:** root-шелл (uid 0) → постоянный `/odm` с Dropbear SSH (2222), ADB 5555,
SELinux Permissive после каждой перезагрузки и блокировку OTA.
`/system`, `/vendor`, `/boot`, `vbmeta` не трогаем — AVB / dm-verity остаются целыми.

> **Стоп-факторы.** Инструкция только для **0921**. Не обновляйте станцию: 1119 закрывает
> этот путь (другое ядро, eMudhra выпилен, ADB закрыт, root на 1119 не получен), а любой OTA
> перезаписывает `/odm` вместе с root'ом. Не делайте factory reset после установки.
> **Если у вас уже 1119 — сначала откат на 0921, см. раздел 0.**

---

## Содержание

0. [Если у вас 1119: откат на 0921](#0-если-у-вас-1119-откат-на-0921)
1. [Коротко: что как работает](#1-коротко-что-как-работает)
2. [Что нужно](#2-что-нужно)
3. [Шаг 0 — проверка и бэкап](#3-шаг-0--проверка-и-бэкап)
4. [Шаг 1 — SELinux Permissive (`esc-flip`)](#4-шаг-1--selinux-permissive-esc-flip)
5. [Шаг 2 — root (`root-bridge esc-shell`)](#5-шаг-2--root-root-bridge-esc-shell)
6. [Шаг 3 — что делает установка и как проверить](#6-шаг-3--что-делает-установка-и-как-проверить)
7. [Шаг 4 — перезагрузка и проверка](#7-шаг-4--перезагрузка-и-проверка)
8. [Шаг 5 — OTA-блок](#8-шаг-5--ota-блок)
9. [Обслуживание: что где лежит](#9-обслуживание-что-где-лежит)
10. [Грабли и лечение](#10-грабли-и-лечение)
11. [Почему 1119 — это конец root'а](#11-почему-1119--это-конец-rootа)
12. [Структура репозитория и источники](#12-структура-репозитория-и-источники)

---

## 0. Если у вас 1119: откат на 0921

1119 не рутуется — сначала нужен откат. Полностью (два проверенных пути, шаги, грабли) —
[docs/downgrade-1119-to-0921.md](docs/downgrade-1119-to-0921.md). Коротко:

- **Путь A — AliceBridge на Android-телефоне, без сброса** (так сделали 16.12.2026):
  телефон с AliceBridge (1.0.21+, root/KernelSU или Shizuku) поднимает точку `AliceBridge`;
  в приложении «Ручная настройка прошивки» → «Станция Макс» → ZIP `5000000921.zip` →
  «Загрузить и включить ручной режим»; в «Дом с Алисой» подключить станцию к этой точке;
  станция скачивает 0921 и перезагружается в неё.
- **Путь B — сброс → заводская прошивка → lite-kit** (так сделали 17.12.2026): сброс кнопкой
  Алисы (~5 с) → заводская сборка (в ней ещё жив старый CA) → `lite-kit` с `--downgrade` и
  `firmware/yandexstation_2/5000000921.zip` (манифест — `files/downgrade/`) → DNS станции =
  IP компьютера → станция сама скачивает и ставит 0921.

Почему просто «фейковый сервер» на 1119 не работает: в 1119 выпилен CA eMudhra
(`TLSV1_ALERT_UNKNOWN_CA`), а старый триггер `am startservice …CHECK_UPDATES` удалён.
После отката — сразу шаги 1–2 (esc-flip → root) и OTA-блок, иначе станция снова уедет на 1119.

---

## 1. Коротко: что как работает

| Шаг | Инструмент | Что делает |
|---|---|---|
| 1 | `permissive esc-flip 0x291352c 1 0` | Эксплойт через Mali GPU («esc») получает доступ к физической памяти ядра и обнуляет `selinux_enforcing` → SELinux **Permissive** |
| 2 | `root-bridge-0921-cred-trace-6000 esc-shell < setup_root.sh` | Тот же класс примитива: находит в памяти ядра `init_task`/`init_cred`, переписывает наш `cred` (uid=0, все capabilities) → **root-шелл** в домене `u:r:shell:s0` |
| 3 | `setup_root.sh` (от root) | Ставит `/odm` (rootd, Dropbear, watchdog'и, rc) и `/data/root`; после этого root переживает перезагрузку |
| 4 | watchdog'и | Держат: Permissive, ADB 5555, Dropbear 2222, **блокировку OTA** (iptables UID 10034 + чистка кэша) |

**Ключевая деталь нашего запуска:** обычный `root-bridge` стабильно падал на проверке таблицы reader'а
(`accepted=0`), а `permissive esc-flip` — проходил. Мы пропатчили в `root-bridge` 4 инструкции
`movt r1,#0x4020` → `movt r1,#0x6000` (mmap по адресу `0x60000000`, как в `esc-flip`) — после этого
`root-bridge esc-shell` прошёл и дал root. Это и есть файл
`files/root-bridge-0921-cred-trace-6000`. Подробности — [docs/architecture.md](docs/architecture.md).

---

## 2. Что нужно

- Станция Макс на **0921**, включённый **ADB** (порт 5555). На 0921 обычно уже
  `settings get global adb_enabled` = 1 и `service.adb.tcp.port` = 5555 — проверьте
  `adb connect <IP>:5555`. Если ADB выключен — включите отладку в настройках ТВ (или
  сервисным синк-конфигом с `adbd.remoteActivation`, как в qprots-station-max).
- Компьютер с `adb` (Linux/macOS) и `bash`.
- ~5 МБ свободного места на компьютере; на станции файлы кладутся в `/data/local/tmp`
  (это единственный каталог, доступный shell-пользователю на запись).
- **Свежий `/odm`-бэкап** (см. ниже) — до любых изменений.
- Понимание рисков: это эксплойт ядра, он может падать/подвешивать станцию; всё на ваш страх и риск.

Проверьте, что после загрузки станция проработала **не меньше 3 минут** (сразу после старта
reader бывает нестабилен).

### Что в репозитории

```
README.md                  этот файл
docs/architecture.md       как устроены esc-flip и root-bridge (для интересующихся)
docs/persistence.md        /odm, rootd, cmdin, watchdog'и, SELinux-метки
docs/ota-block.md          почему и как заблокирован OTA; чем опасен 1119
docs/troubleshooting.md    грабли, которые мы собрали, и их лечение
docs/downgrade-1119-to-0921.md  как откатиться с 1119 на 0921 (AliceBridge / сброс + lite-kit)
docs/logs/                 наши логи успешного запуска (reader/root/install)
scripts/01_check.sh        проверки до старта
scripts/02_root_0921.sh    push + esc-flip + root-bridge esc-shell
scripts/03_verify.sh       проверить всё после перезагрузки
scripts/setup_root.sh      payload, который выполняется от root'а (ставит /odm)
scripts/relabel_odm.sh     восстановить SELinux-метки /odm после правок
files/                     бинарники и конфиги, которые ставятся в /odm (см. files/README.md)
files/downgrade/           manifest.json для lite-kit (прошивка 5000000921)
tools/build_root_bridge.py как собирался патченный root-bridge
```

---

## 3. Шаг 0 — проверка и бэкап

```sh
adb connect 192.168.1.50:5555
bash scripts/01_check.sh 192.168.1.50
```

Должно быть: `5000000921`, `yandexstation_2`, `getenforce` → `Enforcing`,
`id` → `uid=2000(shell)`, `adb_enabled=1`, `service.adb.tcp.port=5555`.

Бэкап `/odm` до изменений (shell-пользователь обычно может читать `/odm`):

```sh
adb shell 'tar cf - /odm' > odm-stock-backup.tar
```

Если не читается — пропустите; после получения root можно снять архив из root-шелла:
`tar cf /data/local/tmp/odm-stock.tar /odm && adb pull /data/local/tmp/odm-stock.tar`.

---

## 4. Шаг 1 — SELinux Permissive (`esc-flip`)

Сначала раскладываем файлы и делаем `esc-flip` (всё это делает `scripts/02_root_0921.sh`):

```sh
adb push files/permissive /data/local/tmp/
adb shell chmod 755 /data/local/tmp/permissive
adb shell '/data/local/tmp/permissive esc-flip 0x291352c 1 0'
```

В выводе будет что-то вроде:

```
cycle 1: table governed by block 2, ...
cycle 1: selftest ok (...)
RESULT: FLIP OK pa=0x291352c old=1 new=0 readback=0 enforce=0
```

`getenforce` после этого должен показать **`Permissive`**.

- `0x291352c` — физический адрес переменной `selinux_enforcing` в ядре 0921. На другой
  прошивке (например 20201111) смещение другое; для 1119 — не подходит.
- Эксплойт может «не подняться» с первого раза (`reader bring-up failed`) — повторите
  3–5 раз с паузой 2 с. Если всё равно нет — перезагрузите станцию, дайте ей 3+ минуты и повторите.
- Permissive держится до перезагрузки. На постоянку это делает `fix-enforce.sh` после установки.

---

## 5. Шаг 2 — root (`root-bridge esc-shell`)

```sh
adb push files/root-bridge-0921-cred-trace-6000 /data/local/tmp/
adb push files/*.sh files/*.rc files/cmdin /data/local/tmp/     # см. 02_root_0921.sh — там всё
adb shell chmod 755 /data/local/tmp/root-bridge-0921-cred-trace-6000

# свой SSH-ключ (или ssh-keygen -t ed25519, если нет)
cat ~/.ssh/*.pub > /tmp/authorized_keys
adb push /tmp/authorized_keys /data/local/tmp/authorized_keys

cd /data/local/tmp
adb shell "cd /data/local/tmp && ./root-bridge-0921-cred-trace-6000 esc-shell < setup_root.sh"
```

(Именно эту последовательность делает `scripts/02_root_0921.sh <IP>` — рекомендую его.)

Что произойдёт: `root-bridge` отсканирует память ядра, найдёт `init_task` → `init_cred`,
перепишет наш `cred` (uid=0, все caps) и запустит `sh` от root. В выводе — примерно:

```
scan: 1121 pages, 1 hits -> init_task tasks@0x26b8cd8 comm@0x26b8f98 ...
init_cred PA 0x26cb268 (cand 2): caps permitted=0x3fffffffff ...
bridge: writing ids=0 caps=0x3fffffffff securebits=0 ...
shell: getuid=0 geteuid=0 getgid=0
shell: exec /system/bin/sh (root, u:r:shell:s0, stdio inherited)
[*] (root) ...
```

**Почему такой файл:** исходный `root-bridge` падал на проверке таблицы reader'а
(`reclaim diag: ... accepted=0`). В `permissive` тот же reader использует mmap по
`0x60000000` и проходит. Мы поменяли в 4 местах `main` у `root-bridge` старший разряд
адреса mmap (`movt r1,#0x4020` → `#0x6000`) — и `accepted` стал 1, сканирование нашло
`init_cred` по адресу `0x26cb268`. Проверено: SHA-256 файла
`9bfc4632059f56e06bc726490ef53d33692511f2c6e90f51ebf4ee5183d245ec`.

> **Важно:** запускать `esc-shell` имеет смысл после успешного `esc-flip` (шаг 1).
> Если root-bridge упал — см. [docs/troubleshooting.md](docs/troubleshooting.md).

---

## 6. Шаг 3 — что делает установка и как проверить

`setup_root.sh` (выполняется уже от root) делает:

1. `mount -o remount,rw /odm`.
2. `/data/root` — приватный каталог состояния (root:root, **700**).
3. Каталог `/odm/bin`: `permissive`, `rootd`, `dropbearmulti` (+ symlinks `dropbear`, `dropbearkey`,
   `dbclient`, `scp`), `audiosink`, `bash` (необязательно), `neofetch` (необязательно),
   `fix-enforce.sh`, `start-dropbear.sh`, `adbd-watchdog.sh`, `start-mediadaemon.sh`,
   `media-seek`, `mediaseeker.dex`, `su`, `start-airplay2.sh`/`start-quasar.sh` (опционально).
4. `/odm/etc/init`: `rootd.rc`, `zz-adbd.rc`, `zz-permissive.rc`, `enforce-watchdog.sh`;
   `/odm/etc/led_brightness`; маркер `/odm/.ota_blocked`.
5. **SELinux-метки** (`chcon`) — см. [docs/persistence.md](docs/persistence.md):
   - `/odm/bin/rootd` → `adbd_exec` (его запускает init как сервис),
   - остальные `/odm/bin/*` → `shell_exec` (их `sh`-дети работают как `u:r:shell:s0`),
   - `/data/root` и файлы → `shell_data_file`,
   - `/odm/etc/init/*.rc`, `led_brightness` → `vendor_configs_file`.
6. `/data/root/cmdin` — список команд, которые rootd выполнит на загрузке
   (fix-enforce, start-dropbear, adbd-watchdog, start-mediadaemon).
7. Права на `/data/dropbear/.ssh/authorized_keys` (сюда дописывается ваш `~/.ssh/*.pub`).
8. Запускает Dropbear и watchdog'и прямо сейчас (чтобы проверить до перезагрузки).

После скрипта проверьте:

```sh
adb shell 'ls -lZ /odm/bin /odm/etc/init'
adb shell 'cat /odm/.ota_blocked; cat /data/root/cmdin'
ssh -p 2222 root@192.168.1.50 'id; getenforce'   # должен быть uid=0, Permissive
```

Если SSH не пускает — почитайте [docs/troubleshooting.md](docs/troubleshooting.md)
(частые причины: забыли authorized_keys, Dropbear не стартовал, откат меток).

---

## 7. Шаг 4 — перезагрузка и проверка

```sh
adb -s 192.168.1.50:5555 shell reboot
# подождать ~40-60 c
bash scripts/03_verify.sh 192.168.1.50
```

После перезагрузки должно быть:

- `getenforce` → **Permissive** (цепочка: init → rootd → `/data/root/cmdin` → `fix-enforce.sh`
  → esc-flip → Permissive → `start-dropbear.sh`);
- `id` по SSH → `uid=0(root)`;
- слушают 2222 (Dropbear) и 5555 (adbd);
- `ps -A` показывает `rootd`, `dropbear`, `adbd`, watchdog'и;
- `/odm/bin`, `/odm/etc/init` на месте, `.ota_blocked`,
- в `iptables -L OUTPUT` есть правило `REJECT ... owner UID match 10034`.

Если после ребута что-то не поднялось — это почти всегда **метки/права**: см.
[docs/troubleshooting.md](docs/troubleshooting.md) («После ребута не стартует rootd/Dropbear»).

---

## 8. Шаг 5 — OTA-блок

Это уже сделано watchdog'ами (`ota_guard` в `adbd-watchdog.sh` и `enforce-watchdog.sh`):

- `iptables -I OUTPUT 1 -m owner --uid-owner 10034 -j REJECT` — блокирует сетевые запросы
  апдейтера `com.yandex.launcher.updaterapp` (UID 10034) — проверка обновлений V4 и скачивание;
- каждые 5–10 с: `rm -f /cache/ota_package/* /data/ota_package/* /cache/update_*.zip /bkupgrade/update_*.img`;
- удаление `shared_prefs/rom_update.xml` и `downloads.xml` апдейтера;
- `/odm/.ota_blocked` — маркер (qprots-условность).

Проверить:

```sh
adb shell 'iptables -L OUTPUT -n -v | head -5'
adb shell 'ls -la /cache/ota_package /data/ota_package 2>/dev/null'
```

**Не отключайте эти правила и не запускайте обновление руками.** Даже если очень хочется
новую прошивку — 1119 убивает root (см. ниже). Подробности: [docs/ota-block.md](docs/ota-block.md).

---

## 9. Обслуживание: что где лежит

| Путь | Что |
|---|---|
| `/odm/bin/rootd` | Сервис-загрузчик: читает `/data/root/cmdin` и выполняет строки |
| `/odm/bin/permissive` | Эксплойт (`esc-flip`) — делает Permissive |
| `/odm/bin/fix-enforce.sh` | При загрузке: esc-flip до `enforce=0`, потом `start-dropbear.sh` |
| `/odm/bin/start-dropbear.sh` | Dropbear 2222 (ключи, `/data/dropbear/.ssh/authorized_keys`) + bind-mount `/data/dropbear/etc` на `/system/etc` |
| `/odm/bin/adbd-watchdog.sh` | Каждые 10 с: OTA-блок, Permissive, `adb_enabled=1`, ADB 5555, MediaDaemon, яркость LED |
| `/odm/bin/start-mediadaemon.sh` | MediaDaemon:4545 (`mediaseeker.dex`) |
| `/odm/etc/init/enforce-watchdog.sh` | Watchdog из init (каждые 5 с): enforce, ADB, OTA guard, поднятие dropbear/watchdog |
| `/odm/etc/init/*.rc` | `rootd.rc` (старт rootd), `zz-adbd.rc` (ADB 5555), `zz-permissive.rc` |
| `/data/root/cmdin` | Что выполнить при загрузке (4 строки) |
| `/data/root/rootd.log` | Лог rootd / fix-enforce / watchdog'ов |
| `/data/dropbear/.ssh/authorized_keys` | Ваши SSH-ключи (600) |
| `/data/dropbear/etc` | Копия `/system/etc` + passwd/shadow/shells; bind-mount на `/system/etc` (это делает start-dropbear.sh) |
| `/odm/.ota_blocked` | Маркер «OTA заблокирован» (qprots) |

Правка `/odm` вручную (от root!):

```sh
mount -o remount,rw /odm
# ... правки ...
sh relabel_odm.sh     # chcon'ы + chmod'ы
sync; mount -o remount,ro /odm
```

`rootd` следит за `/data/root/cmdin`: **после изменения файла он перезапускает команды из него**
(поэтому при правке cmdin сервисы стартуют заново — в своих скриптах делайте guard'ы от дублей).
Логи: `tail /data/root/rootd.log`, `/data/dropbear/dropbear.log`.

---

## 10. Грабли и лечение

Коротко; подробно — [docs/troubleshooting.md](docs/troubleshooting.md).

- **`esc-flip` не срабатывает** (`reader bring-up failed`): повторить 3–5 раз; ребут + подождать 3 мин.
- **root-bridge падает `accepted=0`** на таблице: это обычно состояние GPU/памяти; ребут; пробовать после успешного esc-flip. Патч mmap 0x60000000 — то, что решило проблему у нас.
- **После ребута нет rootd/Dropbear/Permissive**: сбились SELinux-метки (`/odm/bin/*` должны быть `shell_exec`, а `rootd` — `adbd_exec`; `/data/root` — `shell_data_file`) → `relabel_odm.sh` → ребут.
- **SSH не пускает**: `authorized_keys` 600, без `from=` (Dropbear ругается «Bad public key options»); ключ Ed25519/RSA.
- **ADB пропал после ребута**: `adbd-watchdog` сам поднимает; проверьте `settings get global adb_enabled`.
- **`pm disable-user com.yandex.launcher.updaterapp` не работает**: `Cannot disable a protected package` — используем iptables, не pm.
- **После OTA / factory reset всё пропало**: `/odm` перезаписан. Возврата к 0921 — только откат с 1119 (сложно, отдельная история).

---

## 11. Почему 1119 — это конец root'а

- 1119 (`PPR1.180610.011.5000001119`, ядро от 18.11.2026) — экстренный патч безопасности Яндекса:
  убран CA eMudhra, исправлены «дыры», ADB закрыт, настройки разработчика скрыты.
- Наши попытки на 1119: `permissive esc-flip 0x291352c` → `reader bring-up failed` (другое ядро);
  `root-bridge` иногда даёт uid=0, но **SELinux остаётся Enforcing** и домен `u:r:shell:s0`, а
  записать в `/odm` (ro) нельзя; постоянного пути не нашли.
- Любой OTA на Станции Макс перезаписывает `/odm` (`odm.new.dat.br`) — даже если бы root был,
  он бы стёрся.
- Если у вас уже 1119 — нужен откат на 0921: **описан полностью** в
  [docs/downgrade-1119-to-0921.md](docs/downgrade-1119-to-0921.md) (два пути: AliceBridge без
  сброса и сброс → заводская → lite-kit).

---

## 12. Структура репозитория и источники

- `docs/logs/root-bridge-run-0921.log` — вывод успешного `esc-bridge` (reader, reclaim, init_cred...)
- `docs/logs/root-bridge-install-0921.log` — вывод успешного `esc-shell < setup_root.sh` (установка /odm)
- `docs/architecture.md`, `docs/persistence.md`, `docs/ota-block.md`, `docs/troubleshooting.md`, `docs/downgrade-1119-to-0921.md`
- `files/README.md` — инвентарь файлов и SHA-256

Базируется на материалах сообщества:
[`qprots/station-max`](https://github.com/qprots/station-max) (бинарники `permissive`, `rootd`,
`dropbearmulti`, скрипты `/odm`), [Marker284/yandex-station-extended](https://github.com/Marker284/yandex-station-extended)
(вики по станциям) и [amirilivice/yandex-station-2-s905x2-root](https://github.com/amirilivice/yandex-station-2-s905x2-root)
(ранняя версия reader4 для Макса). Патч `root-bridge` (mmap 0x60000000), скрипты
`setup_root.sh`/`relabel_odm.sh`, проверка и этот текст — наши.

**Проверенная конфигурация:** Яндекс Станция Макс YNDX-00053 (Макс с Zigbee, rev5),
0921, 17 декабря 2026. После нескольких холодных перезагрузок: root, SSH 2222, ADB 5555,
Permissive, OTA-блок — на месте.

*Скрипты в `scripts/` — автоматизация того, что делалось на станции вручную (по шагам из этого
документа). Если какой-то шаг не проходит — смотрите [docs/troubleshooting.md](docs/troubleshooting.md)
и делайте руками по инструкции выше.*
