# files/downgrade — манифест прошивки 0921 для lite-kit

Здесь лежит `yandexstation_2.manifest.json` — то, что lite-kit кладёт рядом с ZIP:

```
lite-kit/firmware/yandexstation_2/5000000921.zip
lite-kit/firmware/yandexstation_2/manifest.json
```

(переименуйте `yandexstation_2.manifest.json` → `manifest.json`).

Сам `5000000921.zip` (883 745 882 байт) в репозиторий не входит — образы Яндекс не раздаёт.
Проверьте файл перед использованием:

```
sha256: 8bb2df2f34ab09b81017b56c511e4fd32178cd30248f92a1c2fc0f389ae13eee
crc32:  416534935
size:   883745882
```

Инструкция по откату с 1119: [../../docs/downgrade-1119-to-0921.md](../../docs/downgrade-1119-to-0921.md).
