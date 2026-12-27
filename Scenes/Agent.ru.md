# Создай оригинальные обои для Paneo

Реализуй мою идею как редактируемую локальную **сцену Paneo v1**. Отдай
пакет, краткое описание регуляторов и результаты проверок. Если доступен
репозиторий, скопируй `Scenes/Template` в новую папку и смени ID. Примеры
API есть в `Scenes/Examples`. Сохрани приложение и исходный шаблон без
изменений. Не загружай код, шрифты или медиа из сети.

Нужны ровно три обычных файла в корне папки или ZIP с расширением
`.paneowallpaper`. Не добавляй ссылки, вложенные папки и служебные файлы:

- `manifest.json`: UTF-8, до 64 КиБ, уникальный ID `[a-z][a-z0-9._-]{0,63}`.
- `scene.js`: UTF-8, до 512 КиБ, без нулевых байтов, импорта и сборки.
- `preview.png`: характерный кадр сцены. Статический RGB/RGBA 8 бит без
  чересстрочной развёртки, до 2048×2048 и 2 МиБ. Желательно 960×540.

Предусмотри до 32 понятных регуляторов. Уникальный ID параметра начинается
с латинской буквы и содержит до 32 латинских букв, цифр или подчёркиваний.
Не используй `constructor` и `prototype`. Названия и подписи до 80 символов,
описания до 512. Для чисел укажи положительный шаг и конечные границы
в пределах ±1 000 000. Проверь начальные значения. Добавь русские и
английские подписи.

```json
{"schemaVersion":1,"id":"my.studio.pulse","name":"Pulse","nameRu":"Пульс",
 "entry":"scene.js","preview":"preview.png",
 "parameters":[
   {"id":"speed","type":"number","label":"Speed","labelRu":"Скорость","min":0.1,"max":3,"step":0.1,"default":1},
   {"id":"follow","type":"boolean","label":"Follow pointer","labelRu":"За курсором","default":true},
   {"id":"tint","type":"color","label":"Tint","labelRu":"Цвет","default":"#64E2CD"}]}
```

Определи одну синхронную глобальную функцию. Состояние храни в переменных
верхнего уровня. Paneo передаёт значения настроек и вызывает функцию
один раз для всей группы дисплеев. Рисуй во всей логической области:
начало слева сверху, Y направлена вниз, время и dt в секундах. Сначала
и после длинной паузы dt=0. Изменение настроек может пересоздать сцену.
Последовательность Math.random() воспроизводится по seed.

```js
function frame({width,height,time,dt,params,cursor,seed}) {
    background('#10182D');
    const follow = params.follow && cursor.active;
    const x = follow ? cursor.x : width / 2;
    const y = follow ? cursor.y : height / 2;
    const r = Math.min(width,height) * (0.12 + 0.02 * Math.sin(time * params.speed));
    circle(x,y,r,params.tint,0.9);
}
```

Команды отрисовки: `background(rgb)`, `circle(x,y,r,rgb,opacity)`,
`rect(x,y,w,h,rgb,opacity)`, `line(x1,y1,x2,y2,width,rgb,opacity)`.
Цвет #RRGGBB, необязательная непрозрачность 0…1. Координаты в пределах
±1 000 000, размеры неотрицательны. Ничего не возвращай. DOM, Canvas,
таймеры, async, eval, файлы, сеть, доступ к ОС и сторонние библиотеки
недоступны. Ограничивай рост массивов. Лимиты: 32 МиБ памяти JS, 150 мс
на загрузку, 50 мс на кадр, до 4096 команд и 512 КиБ JSON за кадр.
Оставь запас для плавного воспроизведения.

Физика 2D по желанию, вызовы только внутри frame:

- `physics.configure({gravity:0, softening:1, theta:0, drag:0, restitution:1, friction:0, walls:false, collisions:false, cursorStrength:0, cursorRadius:100, ax:0, ay:0})`.
  Пропущенные поля сбрасываются к этим значениям. Притяжение обратно
  пропорционально квадрату расстояния со смягчением. theta=0 даёт прямой
  расчёт до 256 тел, theta=0.25 включает Barnes–Hut до 1024 тел.
  Положительная сила курсора притягивает, отрицательная отталкивает.
  Радиус и смягчение ≥0.001, упругость 0…1, трение и сопротивление ≥0.
- Создавай тела один раз: `const id=physics.add(x,y,vx=0,vy=0,mass=1,radius=1,fixed=false,life=0)`.
  Здесь показаны значения позиционных аргументов по умолчанию. Масса
  ≥0.0001, радиус ≥0.001, life=0 означает бессрочное существование.
  Закреплённому телу задай нулевые скорость и life. До 128 дисков при столкновениях.
- `physics.spring(idA,idB,restLength,stiffness,damping=0)` соединяет два
  бессрочных тела. До 2048 пружин. Согласуй единицы измерения, избегай
  чрезмерной жёсткости и почти нулевых расстояний при притяжении.
- Один раз за кадр вызови `physics.advance()`, затем `physics.read(id)`
  вернёт `{x,y,vx,vy,mass,radius,spin,life}` или null для исчезнувших
  частиц. Удали устаревшие ID до добавления новых: номера используются
  повторно. `physics.clear()` сбрасывает мир.

Проверь свой исходный код через CLI репозитория (Python 3.8+, сборка
CMake описана в Scenes/README.md). Из корня репозитория выполни команды
ниже, заменив MyScene на рабочую папку. В Windows укажи путь
`.build/scenes/Release/paneo_scene_runner.exe`.

```sh
python3 Scenes/check.py MyScene --runner .build/scenes/paneo_scene_runner --preview
python3 Scenes/check.py MyScene --runner .build/scenes/paneo_scene_runner --size 4800 1440 --cursor 900 600
python3 Scenes/check.py MyScene --runner .build/scenes/paneo_scene_runner --size 480 960 --pack MyScene.paneowallpaper
```

Только для `--preview` нужен Pillow ≥9.1. Без `--runner` проверяется лишь
структура. Испытай крайние значения регуляторов. Посмотри предпросмотр
в Paneo перед применением. Укажи, какие проверки провести не удалось.
