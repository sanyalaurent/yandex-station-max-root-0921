# OTA-блок: почему это обязательно и как сделано

## 1. Почему без OTA-блока нельзя

Станция сама обновляется по воздуху. **Любой OTA перезаписывает `/odm`**
(`block_image_update("/dev/block/odm", "odm.transfer.list", "odm.new.dat.br", ...)`) — а весь
наш root (rootd, Dropbear, watchdog'и, rc, ключи) лежит именно там. Проверено на практике:
в ночь с 16 на 17 декабря станция с 0921 обновилась до 1119 и root просто исчез.

Прошивка **1119** (`PPR1.180610.011.5000001119`, ядро от 18.11.2026) — патч безопасности:
- убран корневой CA eMudhra (а с ним — доверие к «сервисному» синку/сайту);
- закрыты holes, ADB закрыт, настройки разработчика скрыты;
- наше смещение `selinux_enforcing` = 0x291352c не подходит (`reader bring-up failed`);
- `root-bridge` иногда даёт uid=0, но остаётся Enforcing и `u:r:shell:s0`; `/odm` — read-only.

**Итог: 1119 = потеря root/SSH/ADB без известного пути восстановления.**
(Откат 1119→0921 технически возможен через ручной режим AliceBridge / lite-kit fake sync,
но это отдельная и многошаговая история — не часть этой инструкции.)

## 2. Что блокирует OTA у нас

Апдейтер — **`com.yandex.launcher.updaterapp`** (`/system/priv-app/YandexUpdater`), UID **10034**.
`pm disable-user` от root не проходит: `SecurityException: Cannot disable a protected package`.
Поэтому блокируем сеть и кэш.

`ota_guard` (в `adbd-watchdog.sh` каждые 10 с и в `enforce-watchdog.sh` каждые 5 с):

```sh
iptables -C OUTPUT -m owner --uid-owner 10034 -j REJECT 2>/dev/null || \
    iptables -I OUTPUT 1 -m owner --uid-owner 10034 -j REJECT 2>/dev/null

rm -f /cache/ota_package/* /data/ota_package/* /cache/update_*.zip /bkupgrade/update_*.img
rm -f /data/data/com.yandex.launcher.updaterapp/shared_prefs/rom_update.xml
rm -f /data/data/com.yandex.launcher.updaterapp/shared_prefs/downloads.xml
```

- правило iptables режется по владельцу процесса (owner match), поэтому не ломает
  остальные приложения — только апдейтер (его проверки V4 и скачивание);
- чистка кэша не даёт установить уже скачанный ZIP (в `/cache/ota_package` он ~876 МБ);
- удаление `rom_update.xml` / `downloads.xml` убирает состояние «обновление найдено/скачано»;
- `/odm/.ota_blocked` — просто маркер (наш скрипт пишет `blocked`), на апдейтер не влияет.
- На всякий случай: `zz-adbd.rc`/watchdog'и держат `adb_enabled=1` и порт 5555, чтобы доступ
  не пропал.

## 3. Что было в первой версии (можно добавить как доп. слой)

В декабре 2026 мы дополнительно:
- правили `shared_prefs/configuration.xml` апдейтера (`allowFirmwareUpdate*`, `autoCheckEnabled`,
  `confirmFirmwareUpdate*` → false);
- обнуляли `downloads.xml`;
- добавляли в `/system/etc/hosts` (через bind-mount `/data/dropbear/etc`) строку
  `127.0.0.1 cdnragrcyui4owdlxwfs.svc.cdn.yandex.net`.

В итоговой конфигурации **этого нет**: хватает iptables + чистки кэша. Правка hosts/настроек —
необязательный дополнительный уровень.

## 4. Проверка

```sh
adb shell 'iptables -L OUTPUT -n -v | head -5'      # REJECT ... owner UID match 10034
adb shell 'ls -la /cache/ota_package /data/ota_package 2>/dev/null'
adb shell 'cat /odm/.ota_blocked'
```

Правило должно стоять в верхней части цепочки OUTPUT. Если его нет — проверьте, что
`adbd-watchdog.sh` жив (`ps -A | grep adbd-watchdog`) и `iptables` вообще есть.

После перезагрузки iptables обнуляется — правило пересоздаёт watchdog (сразу после boot).
Поэтому важно, чтобы watchdog'и стартовали **до** того, как апдейтер успеет что-то скачать.
В нашей практике (после установки) всё успевало.

## 5. Чего делать НЕЛЬЗЯ

- Снимать правило iptables и удалять watchdog'и «для проверки».
- Запускать обновление из настроек ТВ / `am broadcast`-ами апдейтера.
- Делать factory reset: `/odm` и `/data/root` сбросятся.
- Ставить 1119 «а потом посмотрим».
- Оставлять станцию без OTA-блока на ночь (именно так мы потеряли root 16→17 декабря).

## 6. Бэкап и восстановление

Сделайте бэкап `/odm` после успешной установки (по SSH):

```sh
ssh -p 2222 root@<IP> 'tar cf - /odm' > odm-root-0921.tar
ssh -p 2222 root@<IP> 'tar cf - /data/root /data/dropbear' > data-root-backup.tar
```

Восстановление (если что-то сломали, а 0921 осталась): получить root заново (шаги 1–2 из README),
`mount -o remount,rw /odm`, распаковать архив, выставить метки (`relabel_odm.sh`), ребут.

Если установился 1119 — `/odm` уже стоковый 1119, `/data` мог выжить; для возврата нужен
откат на 0921 через AliceBridge (в этом репозитории не описан).

## 7. Другие угрозы root'у

- **Сброс настроек** — стирает `/data` (в т.ч. `/data/root`), `/odm` может остаться.
- **Ручное обновление прошивки** — см. выше.
- **Перезапись `/odm`** любым установщиком/обновлением.
- **Правки без меток** — см. [persistence.md](persistence.md).
