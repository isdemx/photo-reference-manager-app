# Refma — финальное ТЗ: Concept, референсы, холст, памятка и камера

**Статус:** утверждённое единое ТЗ для передачи в разработку. Реализация не начата.

Этот документ — единственный нормативный источник для спринта. [Исследовательский бриф](../briefs/refma-concept-tabs-and-global-memo.md) и [дизайн-пакет](../design/refma-concept-sprint-design.md) сохранены как исторические и вспомогательные материалы; при расхождении действует это ТЗ. Детальная последовательность поставки — в [плане задач](../tasks/refma-concept-sprint.md).

## Цель и границы

Фотограф создаёт Concept для съёмки, формулирует замысел, собирает и организует референсы, быстро сверяет их на площадке с кадром телефона, затем сохраняет один пробный стоп-кадр при явном решении.

В объёме: Concept, глобальная памятка Shoot memo, вкладки/To-do, вторичный холст вкладки, безопасный `Add to…`, контекстная камера iOS/Android и адаптированный macOS-режим подготовки. UI по умолчанию — английский.

Не входят: замена Folder/Category/Collage, совместная работа, публикация/экспорт Concept, видео в камере, галерея серии стоп-кадров, камера на macOS, геокодинг, профиль модели и тяжёлый редактор документов. Никакого постоянного нижнего переключателя Collection/Canvas.

## Проверенное текущее основание

На момент ТЗ приложение хранит `Photo`, `Folder`, `Category`, `Collage` в Hive. `Photo.folderIds` и `Folder.photoIds` — существующая модель групп; Concept ID никогда не записывается в `Photo.folderIds`. Общий просмотр идёт через `PhotoViewerScreen`, сетка — через `PhotoGalleryCore`, а резервная копия упаковует Hive и управляемую папку `photos/`. В `main.dart` регистрируются адаптеры и открываются боксы. Новый код обязан расширять эти точки без миграции старых пользовательских данных в Folder/Collage.

## Данные, владение и инварианты

### Новые сущности

* `Concept`: стабильный ID, title, shortBrief, shootNotes/необязательные творческие подсказки, `cover`-ссылка (`auto` или `manual`, source `ConceptReference`/`Photo`/cover-only asset), необязательные `shootDate` и `location`, created/updated, состояние последней активной вкладки. `shootDate` — локальная календарная дата без времени; `location` — строка без геокодинга.
* `ConceptReference`: стабильный ID, `conceptId`, `photoId`, nullable `tabId`, legacy-порядок для миграции, нормализованный frame (crop/scale/offset), optional note. Это ссылка, не копия `Photo` и не Canvas instance. Целевой ручной порядок хранится отдельно для каждого scope (`All`, каждая named tab, `To-do`), поэтому перестановка в одном scope не меняет остальные.
* `ConceptTab`: ID, `conceptId`, name, порядок. Системные `All` и `To-do` не являются пользовательскими табами и не могут быть переименованы/удалены.
* `ConceptTodo`: отдельная связь `conceptId + referenceId`, `isDone`, порядок/даты. Она копирует именно задачу, не `Photo` и не reference; один reference имеет максимум одну To-do-связь.
* `CanvasDocument` на пару `conceptId + tabKey` и `CanvasInstance`: instance ID, source `referenceId`, независимые position/scale/rotation/z-order. Один reference допускает много instances.
* Единственный `ShootMemo`: упорядоченные rich-text блоки и image-blocks. Изображение либо указывает на `Photo`, либо на управляемый memo-only media asset. Это не поле Concept и не `UserSettings`.
* `CameraPreferences`: пользовательские format/lens presets и выбранные объективы быстрого ряда; это независимые настройки, не свойство `Photo` и не источник геометрии конкретного телефона.

Все новые Hive typeId и box names резервируются уникально, адаптеры регистрируются до открытия боксов, а миграция должна быть идемпотентной. Новые managed media (обложка-only и memo-only) получают собственный owner/type, относительный путь, проверяемый lifecycle и включение в backup/restore. Удаление ссылки не удаляет исходный `Photo`; удаление `Photo` не должно падать — ссылка становится orphan/placeholder с действием заменить или убрать. Файлы чистятся только после проверки отсутствия иных владельцев и только вместе с записью владельца.

### Обложка и удаление

Первая ссылка Concept автоматически становится обложкой, пока пользователь не задал ручную. `Edit cover` предлагает фото текущего Concept, Refma Gallery или импорт с телефона. Импорт только для обложки не обязан попадать в Gallery, но обязан переживать backup. При удалении/недоступности ручной обложки: использовать первый доступный reference; если его нет — нейтральную заглушку. Никакой битой ссылки. При удалении Concept удаляются его ссылки/табы/todo/canvas; shared `Photo` и managed media с другим владельцем не удаляются.

## Concept: экран и взаимодействия

### Поток и закрепление

Mobile сверху вниз: обложка и title; краткий brief, date и location; свёрнутая глобальная памятка; строка вкладок; фотографии. При прокрутке компактный header содержит Back, title и число фото, а строка вкладок закрепляется сразу под ним. До создания пользовательской вкладки строка может быть скрыта, но `All` семантически существует. У Concept всегда двухколоночная masonry-сетка: без настройки колонок, без grid/masonry/sort controls. Существующие группы не меняются.

Header содержит две взаимоисключающие кнопки `Move` и `Reframe`; повторный tap активной выключает её. При выключенных режимах long press запускает привычный group Select/multi-select. В `Move` long press начинает drag; в `Reframe` long press открывает редактор кадра данной карточки. Обычный tap открывает тот же `PhotoViewerScreen` с теми же существующими действиями и просмотром, что в Group; Concept лишь передаёт контекст.

`Reframe`: пальцевые pinch/drag изменяют только отображение внутри фиксированной ячейки и сохраняют нормализованные данные `ConceptReference`; есть `Reset` и `Done`. Скролл сетки не участвует, пока идёт reframe. На macOS — явный вход, wheel/trackpad zoom, drag, Reset/Done и доступные клавиатурные команды.

### Вкладки, All и To-do

`All` — виртуальный агрегат всех references, включая unassigned; он не создаёт файлы и не меняет назначение. Named tab назначает reference ровно в один такой tab; перетаскивание на named tab меняет `tabId`. Снятие назначения — отдельная явная команда `Remove from tab`, не drop на `All`. Активная вкладка запоминается только как view state, не как скрытое назначение импорта.

Drop на `To-do` создаёт (идемпотентно) `ConceptTodo`, сохраняя исходный reference в `All` и named tab. To-do выглядит как обычная двухколоночная галерея. На карточке — ненавязчивая кнопка Done; Done затемняет/помечает карточку, повторное действие возвращает её в работу. По умолчанию completed скрыты; компактный toggle `Show completed` показывает их затемнёнными и показывает их число, чтобы скрытие не выглядело потерей. Точное расположение кнопки Done — предмет ранней UX-проверки, но не блокер реализации.

Для длинных табов: горизонтальная автопрокрутка ленты во время drag, видимая цель, а также fallback `Move to tab…` с поиском. Удаление named tab снимает назначение с references и удаляет только canvas этого tab после подтверждения; sources и Todo не удаляются.

Внутри `All`, каждой named tab и `To-do` доступен ручной reorder одной карточки или multi-selection. На macOS это обычный primary-button drag без отдельного Move mode; на touch — long press/drag, не конфликтующий со scroll. Gap перед первой, между соседними и после последней карточки обозначается контрастным insertion divider. Batch сохраняет взаимный порядок текущего scope. Hover и cancel не меняют storage; drop атомарно сохраняет только порядок текущего scope. Перенос в named tab изменяет assignment, перенос в `To-do` идемпотентно создаёт todo, а drop на Canvas не меняет Gallery order. Доступные альтернативы: `Move before/after`, `Move to start/end`, `Move to tab…`.

### Холст вкладки

`Canvas` — компактный вход рядом с референсами, отдельный от структурированной галереи; выход — явный `Back`/`References`. У каждого tab, включая `All`, отдельный холст. Canvas не меняет reference set. `All` показывает все references; named tab — его references; To-do — его To-do references. Новое доступное source получает безопасную свободную стартовую позицию только при явном `Add to canvas`; не сдвигает раскладку и не появляется автоматически после ручного удаления.

Mobile canvas лучше текущего Collage: явная ручка перемещения, лёгкое размещение/выравнивание, draw, мягкие snap-guides, без случайного укатывания карточек. `Remove from canvas` удаляет только instance. macOS использует вариант «Студия»: компактный список Concepts/tabs слева, центральная рабочая область, контекстные свойства справа; mouse drag, context-menu alternative, Space+drag pan, `Fit to content` и клавиатура. Это независимый новый путь, не переделка имеющегося Collage.

## Глобальная Shoot memo

В каждом Concept — свёрнутая карточка с 1–2 строками; раскрытие предназначено для чтения. В раскрытой карточке есть небольшой `Edit` (pencil/overflow); резервный путь — `Settings > Shoot memo`. Оба открывают единственный редактор. Он поддерживает paragraph, bold, short list и фото-блоки между текстом. Выбор — из Refma Gallery или импорт на телефон как memo-only managed media; такой импорт не засоряет Gallery, но входит в backup и корректно удаляется. Изменение немедленно видно во всех Concept. Concept shoot notes остаются отдельными; memo не является To-do.

## Добавление из общей Gallery

Существующее действие `Add Photos to Folder` превращается в `Add to…` с явным переключателем `Concepts` / `Folders (Groups)`. Буквальная пользовательская folder-category `concepts` остаётся обычной category и не является Concept. В Concepts пользователь явно выбирает Concept и `Named tab` либо `Unassigned`; активный tab никогда не подставляется молча. Длинные списки имеют поиск/фильтр, batch selection и видимый footer.

Все отметки — локальный draft до `OK`; `Cancel` не меняет ни `folderIds`, ни references. Commit выполняется атомарно настолько, насколько позволяет storage: сначала валидируются destinations, затем применяются связи и сохраняются. Добавление того же Photo в тот же Concept идемпотентно: новый reference не создаётся; UI сообщает результат и позволяет изменить tab существующей ссылки явным действием. Одна оригинальная `Photo` может состоять в нескольких Folder и Concept без копирования файла.

## Камера-видоискатель (iOS/Android)

Вход: кнопка камеры рядом с Flip только при открытии фото из Concept в общем viewer; она добавляет контекст, не заменяет viewer. Временная мобильная верхняя кнопка открывает ту же камеру без reference. На macOS camera entry нет.

Видоискатель показывает реальные пропорции выбранного плёночного окна. Форматы: 135 (36×24, 3:2), 6×6, 6×7 и задаваемая ширина/высота реального окна. Ряд объективов: 16, 18, 24, 28, 35, 50, 55, 85, 105, 110 мм плюс свои; пользователь может оставить в быстром ряду только свои объективы и добавить значение, эти настройки восстанавливаются. Первый запуск — 135/35 мм. Это эквивалент угла обзора плёночной камеры. Выбор опирается на реальный FOV доступных телефонных модулей: нельзя показать угол шире железа; недоступное явно помечается, сильный digital crop — approximate. Никаких зашитых «универсальных» phone focal lengths.

Лента миллиметров следует пальцу, притягивается к отметке, даёт один haptic на фактическое пересечение и не копит вибрации. Учитывает Reduce Motion. Наложение reference: on/off, 0–100% `Reference visibility` (при первом включении 10%), normal/B&W/contrast/edges, horizontal Flip, hold на свободной области временно скрывает. Режимы преобразуют только reference; затратная подготовка выполняется при смене mode/photo. Исходное вписывание использует сохранённый Concept frame; scale/offset reference регулируются и сбрасываются отдельно.

Shutter фиксирует ровно один временный clean still. В frozen state photo и overlay делят систему координат: pinch/pan масштабирует/двигает их совместно; при скрытом reference — still один, при возврате overlay — выравнивается обратно. `Continue` сбрасывает временный still и view transform, но сохраняет format/lens/reference settings. Только явные `Save to Refma` и `Save to phone gallery` сохраняют результат. В Refma создаётся обычный `Photo` в общей Gallery с metadata format/lens/source-reference; системный экспорт требует отдельной проверки permission и сообщает ошибку. Сохраняется чистый кадр без запечённого overlay с показанным aspect/FOV. Обрабатываются permission denied/retry/settings, no camera, interrupted lifecycle, insufficient storage, unsupported module и ориентация; после временной camera orientation восстанавливается портретное правило приложения.

## Нефункциональные требования

Privacy: не отправлять фото/геоданные/metadata в сеть; запрашивать только нужные media/camera permissions и объяснять цель. Accessibility: labels для режимов и кнопок, доступные alternatives к drag/long press, корректный focus order, контраст, dynamic text, Reduce Motion. Производительность: lazy thumbnails/decode под размер ячейки, нет записи на hover, нет тяжёлого fullscreen blur/liquid-glass над камерой/сеткой; плавность доказывается profile/release замерами на реальном iPhone и Android, а не обещанием. Проверить прерывание drag/reframe/camera и утечки controller/streams.

## Приёмка и проверка

Функция принята, когда выполняются все пункты:

1. Созданный Concept с date/location, manual/automatic cover, notes, tabs и активным view восстанавливается после restart и backup/restore без изменения старых Folder/Photo.
2. All/named/To-do ведут себя по инвариантам выше; drop, Done, hide/show completed, независимый reorder, удаление tab и orphan source не удаляют original Photo. Порядок каждого scope переживает restart/backup и не влияет на другие scopes.
3. Reframe и Canvas не меняют source Photo; multiple Canvas instances независимы; `Remove from canvas` безопасен.
4. `Add to…` разделяет типы, явно показывает destination tab, поддерживает batch/search, не мутирует на Cancel и не создаёт duplicate reference.
5. Memo едина между Concepts, редактируется обоими входами; memo-only/cover-only media восстанавливаются, не появляются в Gallery и очищаются безопасно.
6. Concept tap открывает обычный viewer parity; camera action доступен только в нужном контексте. Камера соблюдает FOV/format, overlay, один frozen still, clean explicit save и ошибки/permissions.
7. iPhone/Android и macOS альтернативы жестам проверены; profile/release smoke для длинного Concept, большой canvas и camera выполняется с измеренными результатами.

Обязательная матрица тестов: unit (модель, per-scope order/migration/invariants, batch insertion math, crop math/FOV), widget (sticky header, tabs, insertion divider, draft dialog, memo, todo, accessibility), integration (CRUD → restart, reorder → restart/backup → restore, deletion/orphans, viewer/camera save) и ручная UX-проверка потоков: найти reference; добавить batch; reorder single/batch в начало/середину/конец; drag tab; canvas и возврат; reference camera → frozen → оба save пути. Тестировать на чистой установке и обновлении базы с существующими photo/folder/collage, на iOS/Android и macOS где применимо.

## Зафиксированные допущения и риск

Canvas закреплён как отдельный для каждого `All`, named и To-do tab; автоматического появления reference на canvas нет. Done-кнопка выбрана как компактная карточечная control и требует ранней UX-проверки. Camera остаётся mobile-only. Эти решения не требуют вопроса пользователю, но должны быть подтверждены первым интерактивным UX-прогоном до масштабирования UI. Прототип `refma-concept-v2.html` — визуальная референсная работа, не исходник приложения и не замена ТЗ.
