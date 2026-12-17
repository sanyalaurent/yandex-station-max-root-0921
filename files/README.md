# Файлы: что это и куда ставится

Всё, что `scripts/02_root_0921.sh` кладёт в `/data/local/tmp`, а `scripts/setup_root.sh` —
раскладывает по `/odm` и `/data/root`.

## Бинарники

| Файл | SHA-256 | Куда | Что |
|---|---|---|---|
| `permissive` | `53d9aa32…baa74` | `/odm/bin/permissive` | esc-эксплойт: `esc-flip` (SELinux→Permissive), `esc-shell`, `esc-scan`, `esc-write`, `esc-bridge` |
| `root-bridge-0921-cred-trace-6000` | `9bfc4632…d245ec` | `/data/local/tmp` (запускается один раз) | патченный `root-bridge`: escalation через `init_cred`; mmap 0x60000000 (наш патч) |
| `rootd` | `0a86967b…38ac66` | `/odm/bin/rootd` | сервис-загрузчик: читает `/data/root/cmdin` (наш патч путей, 8400 байт) |
| `dropbearmulti` | `75dc6902…4eb0b` | `/odm/bin/dropbearmulti` + symlinks `dropbear`, `dropbearkey`, `dbclient`, `scp` | Dropbear SSH 2024.85 |
| `bash` | `8877ad33…ad54ca` | `/odm/bin/bash` | bash для интерактивного SSH (необязательно) |
| `neofetch` | `068236c4…311640` | `/odm/bin/neofetch` | красивая картинка при SSH-логине (необязательно) |
| `audiosink` | `7a4fa601…adf7a1` | `/odm/bin/audiosink` | аудио-утилита из qprots (необязательно) |
| `mediaseeker.dex` | `002372ed…9292b8` | `/odm/bin/mediaseeker.dex` | MediaDaemon (порт 4545) для медиа-поиска |
| `media-seek` | `7b219328…72a23c` | `/odm/bin/media-seek` | клиент MediaDaemon |
| `su` | `d8c69883…9a736e` | `/odm/bin/su` | обёртка: dbclient к 127.0.0.1 по ключу `/data/dropbear/id_su` |

## Конфиги и скрипты

| Файл | SHA-256 | Куда | Что |
|---|---|---|---|
| `rootd.rc` | `53b62dc1…2d80a` | `/odm/etc/init/rootd.rc` | init: `service rootd` + старт на `sys.boot_completed=1` |
| `zz-adbd.rc` | `4b362024…45d03` | `/odm/etc/init/zz-adbd.rc` | ADB: порт 5555, перезапуск adbd |
| `zz-permissive.rc` | `284cb432…aee45c` | `/odm/etc/init/zz-permissive.rc` | попытки enforce=0 + запуск `enforce-watchdog.sh` |
| `fix-enforce.sh` | `5b37120e…100491` | `/odm/bin/fix-enforce.sh` | boot: esc-flip до Permissive → `start-dropbear.sh` |
| `start-dropbear.sh` | `ea554cb9…667d8` | `/odm/bin/start-dropbear.sh` | Dropbear 2222, ключи, bind-mount `/data/dropbear/etc` → `/system/etc` |
| `adbd-watchdog.sh` | `5de39edf…ba4234` | `/odm/bin/adbd-watchdog.sh` | watchdog (10 с): OTA guard, enforce, ADB, MediaDaemon, LED-яркость |
| `enforce-watchdog.sh` | `9a2fccb8…60f00` | `/odm/etc/init/enforce-watchdog.sh` | watchdog из init (5 с): enforce, ADB, OTA guard, dropbear/watchdog |
| `start-mediadaemon.sh` | `c5d99498…b3c44` | `/odm/bin/start-mediadaemon.sh` | MediaDaemon :4545 |
| `start-airplay2.sh` | `5c857656…be4c56` | `/odm/bin/start-airplay2.sh` | опционально: AirPlay 2 (если установлен `/data/local/tmp/ya-airplay`) |
| `start-quasar.sh` | `deb156f1…15ee51` | `/odm/bin/start-quasar.sh` | опционально: Quasar Bridge |
| `led_brightness` | `1b9703cf…fd629` | `/odm/etc/led_brightness` | яркость LED-экрана по умолчанию: `40` (0…200) |
| `cmdin` | `2917cb0c…579886` | `/data/root/cmdin` | 4 строки, что выполнить на загрузке (`fix-enforce`, `start-dropbear`, `adbd-watchdog`, `start-mediadaemon`) |


## Откат с 1119 (`files/downgrade/`)

- `downgrade/yandexstation_2.manifest.json` — манифест прошивки `5000000921` для lite-kit
  (version 5000000921, size 883745882, crc32 416534935,
  sha256 `8bb2df2f34ab09b81017b56c511e4fd32178cd30248f92a1c2fc0f389ae13eee`).
  Кладётся в `lite-kit/firmware/yandexstation_2/manifest.json` рядом с `5000000921.zip`.
  Подробно — [../docs/downgrade-1119-to-0921.md](../docs/downgrade-1119-to-0921.md).

## Происхождение

- `permissive`, `dropbearmulti`, `bash`, `neofetch`, `audiosink`, `mediaseeker.dex`,
  `media-seek`, `su`, `rootd` (до патча), `*.rc`, `start-*.sh`, `led_brightness` —
  из проекта [`qprots/station-max`](https://github.com/qprots/station-max).
- `root-bridge-0921-cred-trace-6000` — наш патч (mmap 0x60000000) над
  `root-bridge-0921-cred-trace` (`6a21d2a4…`), собранным `tools/build_root_bridge.py`.
- `rootd` (пропатченные пути → `/data/root`), `fix-enforce.sh`, `adbd-watchdog.sh`,
  `enforce-watchdog.sh`, `start-mediadaemon.sh`, `start-dropbear.sh` — наши правки
  (в том числе для SELinux-меток и `/data/root`).

## Замечания

- `cmdin` в репозитории — базовые 4 строки. В рабочей станции позже добавилась 5-я строка
  для LED-команды (`/data/root/ledcmd/ledcmd.sh &`) — это отдельная фича, не часть root'а.
- `start-airplay2.sh`/`start-quasar.sh` безопасны, если соответствующих бинарников нет:
  они просто тихо выходят.
- Ничего из `files/` не кладётся в `/system`; весь `/odm` — до OTA.
