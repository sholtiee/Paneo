# Paneo for Windows · 0.2.0

Цель: Windows 10 22H2 и Windows 11 x64, .NET Framework 4.8 или новее. Распакуйте весь архив, запустите Paneo.exe без повышения прав. Закрытие окна сворачивает приложение в область уведомлений. Выход — через меню значка. Настройки: %LOCALAPPDATA%\Paneo. Для диагностики сохраните версию ОС, состав мониторов и сообщение Paneo.

Target: Windows 10 22H2 and Windows 11 x64, .NET Framework 4.8 or later. Extract the entire archive and run Paneo.exe as the current user. Closing the window keeps the app in the system tray; use Exit to quit. Settings are in %LOCALAPPDATA%\Paneo.

**NOT RUN — обязательно проверить на настоящем ПК / physical verification required.** Only synthetic tests are run in CI. Check startup without elevation, tray, RU/EN language switching, resizing at 100–200% DPI, Explorer restart and clean exit on both Windows versions.

- Обои: добавьте локальное видео, GIF или папку сцены. Режимы одного дисплея, дублирования и панорамы доступны в разделе «Мониторы». Пустой выбор экранов означает все мониторы. Привязка использует текущие имена дисплеев Windows, которые могут поменяться при перестановке кабелей. Миниатюры видео и декодирование зависят от Windows и кодеков. В редакциях N для видео может понадобиться Media Feature Pack.
- Сцены: поддерживается собственный API JavaScript, а не произвольные веб-страницы. Файлы manifest.json, scene.js и preview.png должны находиться в корне папки или ZIP/.paneowallpaper. Инструкции: Scenes/Agent.ru.md. Редактор открывает копию; повторно импортируйте папку для установки новой версии.
- Окна: Ctrl+Alt+Space открывает карту. Ctrl+Alt+←/→ — половины экрана. Снимки сопоставляются по имени приложения и порядку окон. Минимальный размер окна, DPI и привилегии других приложений могут ограничить перенос.
- Оформление: экспериментальные параметры отключены до явного включения. Подтвердите результат за 15 секунд. Настройки оболочки зависят от сборки Windows, часть изменений видна после повторного входа. Перед удалением выберите «Вернуть исходные параметры» и «Вернуть фон Windows», затем выйдите через трей.
- Проверки: см. WINDOWS-TESTING.md. Проверенной совместимости с конкретной сборкой Windows пока нет.

Add local video, GIF, or a scene from a folder, ZIP or .paneowallpaper file. Scenes use the Paneo JavaScript API (Scenes/Agent.en.md); no HTML or browser runtime. Video decoding depends on installed Windows codecs, and N editions may require the Media Feature Pack. Choose display groups, duplication, or panorama in Displays; an empty selection means all displays. Windows display identifiers can change when displays reconnect. Ctrl+Alt+Space opens the window map. Ctrl+Alt+Left/Right places the active window in the corresponding half. Confirm experimental Windows changes within 15 seconds. Before deleting the application, restore personalization and the Windows background, then exit via the tray.

Build: .NET 10 SDK, Windows x64, Visual Studio 2022 C++ desktop tools with Windows SDK. Run `dotnet run --project windows/Paneo.Tests -c Release` then `./windows/scripts/package.ps1` from the repository root in PowerShell.

Paneo is distributed under the included MIT license. Json.NET (Newtonsoft.Json): Copyright (c) 2007 James Newton-King. Distributed under the same MIT terms.
