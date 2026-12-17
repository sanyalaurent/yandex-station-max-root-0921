# Как это работает: esc-эксплойт и root-bridge

Коротко: оба шага (Permissive и root) используют один и тот же примитив — **чтение/запись
физической памяти ядра через GPU Mali**. В сообществе это называют «esc»-эксплойтом
(бинарник `permissive` из `qprots/station-max`).

## 1. Платформа

| | |
|---|---|
| Устройство | Яндекс Станция Макс, `yandexstation_2` (YNDX-0008/00052/00053), SoC Amlogic, GPU Mali (UK 11.13) |
| ОС | Android 9 (YaOS), ядро `4.9.113 #1 SMP PREEMPT Fri Oct 16 15:04:15 MSK 2026 aarch64` |
| Защита | Android Verified Boot (avb 1.1), dm-verity, SELinux Enforcing |
| Прошивка | `PPR1.180610.011.5000000921` |
| Доступ | ADB 5555, `uid=2000(shell)`, домен `u:r:shell:s0` |

`/system` — read-only (`/dev/root`), `/vendor` — dm-verity, `/odm` — отдельный ext4 (по умолчанию ro),
`/data` — rw. **Мы не трогаем /system, /vendor, /boot, vbmeta** — только `/odm` и `/data`.

## 2. Примитив: esc

`files/permissive` умеет:

```
permissive esc-flip  <pa> <old> <new>     # записать new по физическому адресу pa, если там old
permissive esc-shell                      # выполнить shell от root (после escalation)
permissive esc-scan | esc-write | esc-bridge
```

Внутри — работа с GPU-драйвером Mali: драйверу отдаются задания, которые манипулируют
страницами/таблицами (page table reclaim), в результате процесс получает окно чтения/записи
физической памяти ядра. В логах это видно как:

```
cycle 1: table governed by block 2, pa0=0x746c6000
cycle 1: selftest ok (0x5244435900000103)
...
RESULT: FLIP OK pa=0x291352c old=1 new=0 readback=0 enforce=0
```

Константы для 0921:

| Что | Значение |
|---|---|
| `selinux_enforcing` (PA) | **`0x291352c`** (для 20201111 — `0x2a5052c`) |
| База образа ядра (PA) | `0x1080000` (text_offset 0x1080000, image_size 0x193a000) |
| `init_task` (comm) | `0x26b8f98`; список задач `tasks@0x26b8cd8` (D_tasks=0x2c0) |
| `init_cred` (PA) | `0x26cb268` (uid_off=0x4) |
| Наш `cred` (PA) | `0x4f688840`, tss `0xf08c000`, osid/sid `822` |

### `esc-flip`: SELinux → Permissive

`permissive esc-flip 0x291352c 1 0` — читает `u32` по физическому адресу `0x291352c`
(переменная `selinux_enforcing`), ожидает `1`, пишет `0` и проверяет чтением обратно.
После этого `getenforce` → `Permissive` (нужно ещё сбросить userspace-кэш: `setenforce 0` /
`/vendor/bin/setenforce 0`; проще — `echo 0 > /sys/fs/selinux/enforce`).

SELinux Permissive нужен, чтобы можно было монтировать `/odm` на запись и раскладывать файлы
из `u:r:shell:s0` (в Enforcing это запрещено: `Permission denied`).

### `root-bridge`: uid=0

`files/root-bridge-0921-cred-trace-6000` — это «credentials trace»-сборка `root-bridge`.
Она:

1. Сканирует физическую память: ищет `init_task` (по структуре списка задач), затем
   `init_cred` (кандидат, у которого 8 подряд uid/gid = 0), запоминает `cred` нашего процесса.
2. Переписывает наш `cred`: `uid=gid=suid=sgid=euid=egid=fsuid=fsgid=0`,
   `cap_permitted=cap_effective=cap_bset=0x3fffffffff`, `securebits=0`.
3. **SELinux-домен не меняет** — остаёмся в `u:r:shell:s0`, но с uid=0 и полными capability
   (этого достаточно при Permissive).
4. Запускает `/system/bin/sh` (режим `esc-shell`, stdin — скрипт) либо интерактивный worker
   (`esc-bridge`, команды `\sid`, `\cat`, `\ls`, `\write`, ...).

Из нашего лога (`docs/logs/root-bridge-run-0921.log`):

```
scan: 1121 pages, 1 hits -> init_task tasks@0x26b8cd8 comm@0x26b8f98 ...
init_cred PA 0x26cb268 (cand 2): caps permitted=0x3fffffffff ...
bridge: writing ids=0 caps=0x3fffffffff securebits=0 (init)
bridge: worker READY - type commands, 'exit' to end
```

## 3. Что именно мы пропатчили и почему

На 0921 штатный `root-bridge` стабильно падал на проверке таблицы reader'а:

```
reclaim diag: valid=1 first=2 last=2 contiguous=1 same_flags=1 range_ok=0 unique=1 accepted=0
```

При этом `permissive esc-flip` на том же ядре **проходил** таблицу (`table governed`,
`selftest ok`) — разбор показал, что единственное системное отличие в пути `esc-flip` от
`main` у `root-bridge` — **адрес mmap**: `esc-flip`/`mode_permissive` использует
`mmap(0x60000000)`, а `root-bridge` `main` — `0x40200000`.

Патч: в 4 местах `main` (`0x23530`, `0x235c0`, `0x236b0`, `0x237f8`; file offsets
`0x3530`, `0x35c0`, `0x36b0`, `0x37f8`) заменён `movt r1,#0x4020` → `movt r1,#0x6000`
(остальные байты не менялись).

Результат: `accepted=1`, `table governed`, `selftest ok`, скан нашёл `init_cred` — и root получен.
SHA-256: `9bfc4632059f56e06bc726490ef53d33692511f2c6e90f51ebf4ee5183d245ec`.

Предыстория патча:

| Файл | SHA-256 | Что |
|---|---|---|
| `root-bridge` (оригинал) | `f53c3e12…` | от сообщества, `esc-bridge` падает на таблице |
| `root-bridge-0921-cred-trace` | `6a21d2a4…` | + `--scan-retry --resume-pa 0x2258000 --cred-trace` (наш, `tools/build_root_bridge.py`) |
| **`root-bridge-0921-cred-trace-6000`** | **`9bfc4632…`** | + mmap 0x60000000 — **рабочий** |

`tools/build_root_bridge.py` — скрипт, которым собирались промежуточные варианты
(диагностика, `--scan-retry`, `--resume-pa`, `--cred-trace`). Патч `movt 0x4020 → 0x6000`
делался поверх результата отдельно (4 байта, видно через `cmp -l`).

## 4. Последовательность (почему именно так)

1. `esc-flip` → Permissive. (После этого `echo 0 > /sys/fs/selinux/enforce` и
   `/vendor/bin/setenforce 0` уже проходят.)
2. `root-bridge esc-shell < setup_root.sh` — на этом же буте, без перезагрузки. Скрипт получает
   root, монтирует `/odm` rw, раскладывает `/odm` и `/data/root`.
3. Ребут. Дальше всё держится на `/odm`: `rootd` → `cmdin` → `fix-enforce.sh` (`esc-flip` заново,
   уже без человека) → `start-dropbear.sh` → SSH.

## 5. Ограничения и риски

- Все адреса/смещения привязаны к ядру **0921** (16.10.2026). На другой прошивке их надо
  пересчитывать (для 1119 этот путь не работает — см. [ota-block.md](ota-block.md)).
- Эксплойт не детерминирован: бывают `reader bring-up failed`, `accepted=0` → помогает ребут
  и повтор после успешного `esc-flip`.
- Мы не меняем SELinux-домен и не трогаем /system; AVB остаётся `green`.
- `esc-shell`-процесс живёт в `u:r:shell:s0` с uid=0. Полноценный «init-контекст» не нужен:
  Permissive снимает ограничения.
