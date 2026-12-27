<p align="center">
  <img src="docs/Paneo.png" width="104" alt="">
</p>
<h1 align="center">Paneo</h1>
<p align="center">
  Живые обои, профили оформления и управление окнами для macOS и Windows.
</p>
<p align="center">
  <a href="https://github.com/sholtiee/Paneo/actions/workflows/mac.yml"><img src="https://github.com/sholtiee/Paneo/actions/workflows/mac.yml/badge.svg?branch=release%2F0.2.0" alt="Проверки macOS"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-2477df" alt="macOS 14 и новее">
  <a href="WINDOWS-TESTING.md"><img src="https://img.shields.io/badge/Windows-x64%20preview-2477df" alt="Windows x64: требуется проверка"></a>
  <a href="docs/Verification.md"><img src="https://img.shields.io/badge/0.2.0-alpha.1-d97706" alt="Версия 0.2.0, альфа"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-238636" alt="Лицензия MIT"></a>
</p>
<p align="center">
  <a href="https://github.com/sholtiee/Paneo/releases/tag/v0.2.0-alpha.1">Скачать / Download</a> ·
  <a href="docs/Desktop.md">Обои / Wallpapers</a> ·
  <a href="#быстрый-старт">Быстрый старт</a> ·
  <a href="docs/Guide.md">Руководство</a> ·
  <a href="docs/Actions.csv">Команды</a> ·
  <a href="docs/Development.md">Разработка</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/Map-dark.png">
    <img src="docs/Map-light.png" width="486" alt="На карте двух дисплеев выбран Xcode. Пунктир показывает текущее окно, а синяя область — его положение после команды «Первые две трети».">
  </picture>
</p>

На Mac нажмите <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>Пробел</kbd> и введите **две трети**. Карта покажет, где окажется окно. Нажмите <kbd>Return</kbd>, чтобы переместить его, или <kbd>Esc</kbd>, чтобы оставить всё как есть. На иллюстрации — пример с двумя дисплеями.

## Быстрый старт

**[Paneo 0.2.0-alpha.1](https://github.com/sholtiee/Paneo/releases/tag/v0.2.0-alpha.1)** · [Что проверено](docs/Verification.md) · [Инструкция для тестирующего агента Windows](WINDOWS-TESTING.md)

| Платформа | Запуск |
|---|---|
| macOS 14+ · Apple Silicon и Intel | Откройте DMG и перенесите Paneo в «Программы». Сборка подписана ad hoc и не нотарифицирована. |
| Windows 10 22H2 и Windows 11 · x64 | Распакуйте весь ZIP в локальную папку и запустите Paneo.exe без повышения прав. Проверки Windows пока только синтетические. |

В разделе **Обои** выберите «Двойной рассвет», измените число планет или притяжение и нажмите «Применить». Для собственной сцены откройте меню добавления и скопируйте инструкцию агенту. [Руководство на русском и английском](docs/Desktop.md) · [Windows guide](windows/README.md).

<p align="center">
  <img src="Scenes/Examples/Orbits/preview.png" width="48%" alt="Двойной рассвет / Binary dawn">
  <img src="Scenes/Examples/Silk/preview.png" width="48%" alt="Шёлковые волны / Tidal silk">
</p>

### Локальная сборка для Mac

Понадобятся Mac с Apple Silicon или Intel, CMake 3.20+ и Xcode 27 с macOS SDK 27. Само приложение рассчитано на macOS 14 и новее. Публичного нотарифицированного установщика пока нет.

```sh
git clone --branch v0.2.0-alpha.1 https://github.com/sholtiee/Paneo.git
cd Paneo
./script/build_and_run.sh
```

1. Для управления окнами завершите Rectangle или Rectangle Pro. Обои работают независимо.
2. Нажмите **«Настроить доступ…»** и разрешите Paneo управлять окнами нужных приложений. Запись экрана нужна только для миниатюр.
3. Откройте окно Finder. На Mac нажмите <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>←</kbd> или <kbd>⌃</kbd> <kbd>⌥</kbd> <kbd>→</kbd>, чтобы занять левую или правую половину экрана.

Чтобы собрать локальный образ для «Программ», выполните `./script/package.sh --local`. Образ появится в `dist/Paneo.dmg`. Перед запуском этой копии завершите отладочную.

## Работа с окнами

| Задача | Как это сделать |
| --- | --- |
| Перенести окно на другой монитор | На карте нажмите ⇧← или ⇧→, выберите позицию и нажмите Return. |
| Вернуть рабочее место после подключения монитора | В разделе «Раскладки» сделайте снимок окон и выберите запуск при подключении дисплея. |
| Задать размер для одного окна | В «Раскладках» выберите «Позиции». Можно указать доли экрана, проценты или пункты. |
| Освободить место на время | Спрячьте окно за краем дисплея. Верните его наведением или вызовите `unstash-all` для всех окон. |
| Настроить управление | В «Командах» запишите сочетания клавиш и отметьте избранное. В «Жестах» задайте действия для мыши или трекпада. |

Для запуска из скрипта используйте [схему `paneo://`](docs/Guide.md#api). Например, чтобы переместить активное окно влево, пока Paneo запущен:

```sh
open -g "paneo://execute-action?name=left-half"
```

## Документация и проверка

- [Руководство](docs/Guide.md) — перенос настроек из Rectangle, жесты, профили iCloud Drive и URL-команды.
- [231 команда](docs/Actions.csv) и [143 параметра и сочетания](docs/Preferences.csv) — идентификаторы для поиска и автоматизации.
- [Проверка альфы](docs/Verification.md) и [сравнение с Rectangle и Rectangle Pro](docs/Parity.md) — результаты и ограничения. Перемещение окон сторонних приложений и работу с физическими мониторами ещё предстоит проверить.
- [Разработка](docs/Development.md) — Xcode, XCTest, проверка геометрии и сборка Universal 2. [Сообщить об ошибке](https://github.com/sholtiee/Paneo/issues/new/choose).

## Лицензия и авторы

Paneo основан на [Rectangle 2.0.7](https://github.com/rxhanson/Rectangle/tree/v2.0.7) Райана Хэнсона и [Spectacle](https://github.com/eczarny/spectacle) Эрика Черни. Код распространяется по [лицензии MIT](LICENSE). В проекте используются [MASShortcut и Sparkle](Rectangle/Notices/), [QuickJS-ng](Scenes/vendor/quickjs/LICENSE) и [Json.NET](windows/LICENSE-Newtonsoft.txt).

Имена каталогов [Rectangle](Rectangle/) и [RectangleTests](RectangleTests/) сохранены для сравнения с исходным проектом. Paneo не связан с разработчиками Rectangle Pro. Дополнительные сценарии реализованы самостоятельно по [публичному руководству](https://rectangleapp.com/pro/docs/). Для работы Paneo не нужны регистрация или подписка.
