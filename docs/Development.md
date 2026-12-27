# Разработка Paneo

Откройте [Paneo.xcodeproj](../Paneo.xcodeproj) в Xcode и выберите схему **Paneo**. Для запуска из терминала перейдите в корень репозитория.

## Сборка и тестирование

Для сборки нужен Xcode 27 с macOS SDK 27 (локально проверено на Xcode 27.3). По умолчанию скрипты используют `/Applications/Xcode.app`. Для другой установки задайте `DEVELOPER_DIR` в текущей оболочке. При первой сборке SwiftPM загрузит [зафиксированные версии зависимостей](../Paneo.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved). Для проверки каталогов нужен Python 3.

```sh
./script/build_and_run.sh --verify
./script/test.sh
python3 script/refresh_matrix.py --check
./script/package.sh --local
```

Для отладки у `build_and_run.sh` есть режимы `--debug`, `--logs` и `--telemetry`. Релизный и отладочный домены разделены. Итоги тестов сохраняются в DerivedData, визуальные снимки — в `work/screens`. Не публикуйте локальные снимки: на них могут быть видны значки запущенных программ.

Если добавили команду или настройку, обновите [каталоги](Parity.md) командой `python3 script/refresh_matrix.py`. Проверьте изменения в `docs/Actions.csv` и `docs/Preferences.csv` и включите их в тот же коммит.

## Проверка с отдельным окном

Скрипт открывает одно пустое окно Paneo Window Probe и сравнивает его положение с ожидаемым на горизонтальном экране без дополнительных отступов.

1. Запустите только Rectangle и выполните `./script/probe.sh rectangle`. Затем завершите Rectangle.
2. Откройте `dist/Paneo.app`, созданное командой `./script/package.sh --local`. Проверка ищет приложение по идентификатору `io.github.sholtiee.Paneo`, поэтому отладочная сборка с суффиксом `.debug` не подойдёт.
3. Выполните `./script/probe.sh paneo`. Сравните `work/probe-rectangle.txt` и `work/probe-paneo.txt`.

Разрешите проверяемому менеджеру управлять Paneo Window Probe. Не меняйте фокус во время прогона. Статус `BLOCKED` означает, что сравнение не завершилось.

## Выпуск

Команда `./script/package.sh --local` создаёт `dist/Paneo.app`, `dist/Paneo.dmg` и `dist/SHA256SUMS`. Проверить образ можно из корня проекта: `shasum -a 256 -c dist/SHA256SUMS`. Локальный пакет подписан ad hoc.

Для распространения через Developer ID нужны `PANEO_DEVELOPER_ID`, `PANEO_NOTARY_PROFILE`, `PANEO_FEED_URL` и `PANEO_SPARKLE_KEY`, а также утилита `generate_appcast` с ключом издателя в Keychain.

Вызов `./script/package.sh --release` собирает Universal 2 с Hardened Runtime, подписывает, отправляет на нотарификацию, прикрепляет подтверждение, проверяет Gatekeeper и готовит подписанный appcast. Публикация канала обновлений выполняется отдельно. Никогда не используйте ключи или канал Rectangle. В локальной сборке сетевой обновлятор не запускается.
