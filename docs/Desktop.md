# Живые обои и профили · Live wallpapers and profiles

[English](#english) · [Скачать / Download](https://github.com/sholtiee/Paneo/releases/tag/v0.2.0-alpha.1) · [Проверка Windows](../WINDOWS-TESTING.md)

## Русский

**Быстрый старт.** Откройте «Обои», выберите одну из четырёх сцен, затем дисплей и «Применить». На Windows группы настраиваются в «Мониторах». Чтобы выключить обои, верните исходный фон из меню Paneo или трея. Закрытие окна настроек не останавливает воспроизведение. На Mac разрешение управления окнами для обоев не требуется.

**Видео и GIF.** Добавьте локальный файл или папку с медиафайлами. Держите оригиналы на месте. Для обмена между платформами используйте MP4 с H.264/AAC или GIF. Остальные форматы зависят от декодеров ОС. Громкость изначально нулевая; предпросмотр без звука. Выберите скорость, участок, повтор, кадрирование, частоту и разрешение. Добавьте второй файл в плейлист и задайте интервал. Автопауза при полноэкранном режиме учитывает всю группу дисплеев. Звук других приложений можно учитывать с macOS 14.2; на Windows доступно отключение звука при полноэкранном режиме.

**Экраны.** Для независимых фонов создайте непересекающиеся назначения. Дублирование показывает один источник целиком с выбранным масштабированием. Панорама разрезает общий кадр по расположению экранов в ОС. Незанятые области между экранами остаются частью пространства. Если после перестановки кабелей проверка идентификатора не удалась, выберите монитор повторно.

**Своя сцена.** В меню добавления скопируйте задание агенту и дополните его, например: «Измени начальные скорости планет так, чтобы появились эллиптические орбиты. Добавь регулятор эксцентриситета и проверь устойчивость». Доступны [русское задание](../Scenes/Agent.ru.md), [SDK](../Scenes/README.md) и [пример](../Scenes/Examples/Orbits/scene.js). Импортируйте папку или плоский ZIP с расширением `.paneowallpaper`. В нём три файла: `manifest.json`, `scene.js`, `preview.png`. Произвольные HTML-страницы не поддерживаются.

Сделайте редактируемую копию или создайте сцену из шаблона, сохраните изменения во внешнем редакторе и проверьте предпросмотр. На Windows сохраните проверенный черновик как новые обои. Применяйте только готовую версию. Восстановление исходников требует подтверждения и оставляет резервную копию. Движок предоставляет фиксированный шаг, гравитацию, столкновения, пружины и поле курсора. Точность произвольных авторских моделей проверяет автор.

**Профили.** Сохраните оформление, выберите сочетание клавиш, время или подключение экрана. Оконная раскладка и изменение параметров ОС подключаются отдельно. Системные параметры зависят от версии ОС: часть открывается в системных настройках. Включайте эксперименты отдельно. Подтвердите результат за 15 секунд или дождитесь возврата. До удаления Paneo восстановите исходные настройки. Не все правки видны до следующего запуска Dock, Finder или Explorer.

## English

**Start.** Open Wallpapers, select one of the four supplied scenes, choose the target display and apply it. On Windows configure groups in Displays. Restore the original background from the Paneo menu or tray. Closing the settings window keeps the wallpaper running. On macOS, wallpapers do not need Accessibility permission.

**Media.** Add a local movie, GIF or media folder. Keep source files available. MP4 with H.264/AAC and GIF are the recommended common formats; other codecs depend on the OS. Volume defaults to zero. Previews are muted. Adjust rate, clip bounds, looping, crop, frame rate and quality. Add another item to a playlist and set the interval. Use separate assignments for independent wallpapers, duplicate one source, or span a single shared frame across the desktop. Gaps between screens are preserved. Reselect any disconnected display whose identity has changed.

**Create a scene.** Copy the [agent instructions](../Scenes/Agent.en.md) from the app and add the behavior you want. Start with the [template](../Scenes/Template/) or an editable copy. A folder or flat `.paneowallpaper` ZIP contains exactly `manifest.json`, `scene.js` and `preview.png`. This is a local JS API, not an HTML browser. Save the source in an external editor, review the automatic preview, then apply it. On Windows save the verified draft as a new wallpaper first. Source recovery asks for confirmation and creates a backup. See the [SDK and validator](../Scenes/README.md) for physics, rendering and package checks.

**Profiles.** Capture a setup and select a schedule, a display connection or a keyboard shortcut. Window layouts and system preferences are optional. Experimental desktop preferences require opt-in and revert unless confirmed within 15 seconds. Some changes only appear when the shell reloads. Restore managed preferences before removal. For Windows, see [platform instructions](../windows/README.md) and the [mandatory test runbook](../WINDOWS-TESTING.md).
