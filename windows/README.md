# Paneo for Windows · 0.2.0

Цель: Windows 10 22H2 и Windows 11 x64, .NET Framework 4.8 или новее. Распакуйте весь архив, запустите Paneo.exe без повышения прав. Закрытие окна сворачивает приложение в область уведомлений. Выход — через меню значка. Настройки: %LOCALAPPDATA%\Paneo. Для диагностики сохраните версию ОС, состав мониторов и сообщение Paneo.

Target: Windows 10 22H2 and Windows 11 x64, .NET Framework 4.8 or later. Extract the entire archive and run Paneo.exe as the current user. Closing the window keeps the app in the system tray; use Exit to quit. Settings are in %LOCALAPPDATA%\Paneo.

**NOT RUN — обязательно проверить на настоящем ПК / physical verification required.** Only synthetic tests are run in CI. Check startup without elevation, tray, RU/EN language switching, resizing at 100–200% DPI, Explorer restart and clean exit on both Windows versions.

Build: .NET 10 SDK, Windows x64, Visual Studio 2022 C++ desktop tools with Windows SDK. Run `dotnet run --project windows/Paneo.Tests -c Release` then `./windows/scripts/package.ps1` from the repository root in PowerShell.

Paneo is distributed under the included MIT license. Json.NET (Newtonsoft.Json): Copyright (c) 2007 James Newton-King. Distributed under the same MIT terms.
