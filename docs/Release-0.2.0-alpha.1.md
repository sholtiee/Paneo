## Paneo 0.2.0-alpha.1 · Живые обои и персонализация

**Windows 10 22H2 и Windows 11 x64: NOT RUN — ОБЯЗАТЕЛЬНО ПРОВЕРИТЬ НА WINDOWS.** Собраны исполняемые файлы, выполнены только синтетические проверки. Запуск в рабочем сеансе Windows, поведение Explorer и поддержка конкретной версии ОС не подтверждены.

**Задание следующему агенту:** скачайте ZIP и контрольные суммы, используйте [инструкцию WINDOWS-TESTING.md](https://github.com/sholtiee/Paneo/blob/v0.2.0-alpha.1/WINDOWS-TESTING.md). Выполните W01–W12 отдельно на каждой ОС. В отчёте укажите SHA-256, сборку ОС, GPU, DPI, шаги, результат PASS / FAIL / BLOCKED, доказательства и восстановление параметров. Передайте отчёт в [PR #4](https://github.com/sholtiee/Paneo/pull/4). До проверки PR остаётся открытым.

| Обязательные проверки Windows | Статус |
|---|---|
| W01–W03: чистый запуск, MP4/GIF и аудио, фон за значками, Win+D | NOT RUN |
| W04–W05: перезапуск Explorer, блокировка, сон и питание, панорама, DPI и GPU | NOT RUN |
| W06–W07: правки JS, физика, курсор, IPC и изоляция AppContainer | NOT RUN |
| W08–W09: панель задач, оформление и откат, карта, горячие клавиши и раскладки | NOT RUN |
| W10–W12: языки и Narrator, нагрузка, выход и удаление | NOT RUN |

### Что попробовать

- Откройте «Обои», выберите «Двойной рассвет», измените число планет или силу притяжения. Проверьте результат в предпросмотре и примените к выбранному экрану.
- Воспроизводите локальные видео и GIF, настраивайте скорость, звук, кадрирование и плейлисты. Дублируйте фон или растяните общую панораму.
- Создайте сцену с помощью [задания агенту](https://github.com/sholtiee/Paneo/blob/v0.2.0-alpha.1/Scenes/Agent.ru.md). В комплект входят четыре примера с гравитацией, столкновениями, пружинами и частицами.
- Переключайте профили вручную и по расписанию. Экспериментальные параметры Dock, Finder, панели задач и Проводника включаются отдельно. На подтверждение изменения отводится 15 секунд.
- На Windows доступен основной набор управления окнами: карта, привязка, горячие клавиши, раскладки, отмена и повтор. На Mac обои работают независимо от прав управления окнами.

### Сборки

- **macOS 14+ · Universal 2:** DMG подписан ad hoc на уровне приложения, без нотарификации. Для локальной сборки см. [руководство](https://github.com/sholtiee/Paneo/blob/v0.2.0-alpha.1/docs/Development.md).
- **Windows x64:** распакуйте ZIP целиком и запустите Paneo.exe без повышения прав. Подписи издателя нет. Для Windows N может понадобиться Media Feature Pack.
- **Scenes Starter Kit:** четыре готовых пакета, шаблон, инструкции RU/EN, исходники SDK и валидатор для авторов.

[Результаты и ограничения](https://github.com/sholtiee/Paneo/blob/v0.2.0-alpha.1/docs/Verification.md) · [Руководство](https://github.com/sholtiee/Paneo/blob/v0.2.0-alpha.1/docs/Desktop.md)

## English

**Windows 10 22H2 and Windows 11 x64 are test targets only. Mandatory on-device testing has NOT RUN.** The Windows workflow compiles and packages the desktop application and runs synthetic checks without launching its UI. Follow W01–W12 in the attached Windows runbook on each system. Do not treat successful compilation as Explorer or graphics validation.

Play local movies, GIFs and original JS scenes on individual displays or a shared panorama. Adjust playback, audio, cropping and frame rate. Try the four physical simulations, copy [instructions for a coding agent](https://github.com/sholtiee/Paneo/blob/v0.2.0-alpha.1/Scenes/Agent.en.md) or edit a template offline. Switch profiles by schedule, hotkey or display connection. Experimental shell preferences have a 15-second confirmation window. Windows includes a core subset of the Mac window manager.

The Mac build is ad-hoc signed, not notarized. The Windows ZIP is unsigned: extract it completely and run Paneo.exe as an ordinary user. Verify asset hashes with SHA256SUMS. The starter kit contains editable sources, a validator and four ready-to-import packages.

**Verification:** 937 macOS XCTest cases passed, including live JS, GIF and H.264 playback, pause and resume on a Mac. System preference writes were simulated. The portable Windows suite passed 1,304 synthetic assertions. Physical mixed-DPI displays, audio output, accessibility and shell integration need separate checks. [Quick start](https://github.com/sholtiee/Paneo/blob/v0.2.0-alpha.1/docs/Desktop.md#english) · [Windows guide](https://github.com/sholtiee/Paneo/blob/v0.2.0-alpha.1/windows/README.md)
