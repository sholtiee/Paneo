namespace Paneo;

internal sealed partial class Shell
{
    // Localize our renderer's diagnostics. Keep external codec, JS and file error
    // details intact so user-authored names and source locations remain useful.
    string Detail(string error)
    {
        if (!state.Russian) return error;
        return error switch
        {
            "Preview HWND" => "Не удалось создать окно предпросмотра",
            "Playlist" => "Плейлист пуст или файл удалён",
            "Display" => "Проверьте выбранные группы мониторов",
            "Start / End" => "Конец фрагмента должен быть позже начала",
            "parameters" => "Проверьте параметры сцены",
            "Scene ID" => "Некорректный идентификатор сцены",
            "Scene version" => "Нет сохранённой версии сцены",
            "Media Feature Pack required" => "Для видео нужен компонент Media Feature Pack",
            "Cannot decode video" => "Не удалось декодировать видео. Проверьте формат и кодеки",
            "Video start outside duration" => "Начало фрагмента выходит за пределы видео",
            "Video size" => "Неподдерживаемый размер видео",
            "GIF bounds" or "GIF rectangle" => "Некорректный размер кадра GIF",
            "Invalid GIF trim interval" => "Интервал выходит за границы GIF",
            "Bad input size" => "Некорректный размер файла",
            "Invalid input" => "Не удалось прочитать файл",
            "AppContainer unavailable" => "Изолированный запуск сцены недоступен",
            "Unexpected worker image" or "Worker image must be a regular, unlinked local file" =>
                "Проверьте локальный файл Paneo.Scene.exe",
            "Worker requires a valid DACL" or "AppContainer image access denied" =>
                "Доступ к Paneo.Scene.exe из изолированной среды запрещён",
            "Worker job failed" or "Worker launch failed" => "Не удалось запустить изолированный процесс сцены",
            "Worker stopped" => "Процесс сцены завершился",
            "Too many parameters" => "Слишком много параметров сцены",
            "Explorer unavailable" => "Проводник недоступен",
            "No safe desktop layer; use preview" => "Слой за значками недоступен. Используйте предпросмотр",
            "Scene opacity outside 0..1" => "Непрозрачность должна быть от 0 до 1",
            "Scene command count" => "Превышено ограничение команд сцены",
            "Scene bounds" => "Координаты сцены выходят за допустимые пределы",
            "Scene opcode" => "Неизвестная команда сцены",
            "Invalid scene radius, extent or stroke" => "Недопустимый размер фигуры или толщина линии",
            "Media unavailable" => "Файл обоев недоступен",
            "Source type" => "Неподдерживаемый формат обоев",
            "No wallpaper frame after 20 seconds" => "Не удалось получить первый кадр за 20 секунд",
            "Too many groups" => "Слишком много групп мониторов",
            _ => error
        };
    }
}
