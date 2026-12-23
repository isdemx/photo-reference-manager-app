# Refma — Concept: единое описание продукта и модели

Статус: актуальный overview сущности `Concept` и её пользовательских сценариев.

Этот файл объясняет, **что такое Concept целиком**. Детальные требования остаются в специализированных документах:

- базовое ТЗ Concept, references и camera: [`../specs/concept-camera-viewfinder.md`](../specs/concept-camera-viewfinder.md);
- уникальная memo и библиотека templates: [`../specs/concept-memo-templates.md`](../specs/concept-memo-templates.md);
- desktop split workspace: [`../specs/concept-desktop-split-workspace.md`](../specs/concept-desktop-split-workspace.md);
- storage migration: [`../architecture/concept-storage-migration.md`](../architecture/concept-storage-migration.md);
- дизайн macOS: [Split workspace](../design/concept-macos-split-workspace-v4.png), [тёмная тема](../design/concept-macos-studio-v3-dark.png) и [светлая тема](../design/concept-macos-studio-v3-light.png).

При расхождении этот overview описывает целевую продуктовую модель, а специализированное утверждённое ТЗ — детали конкретной подсистемы. Исторические документы с глобальной `Shoot memo` и отдельным custom Canvas не являются актуальной моделью.

## 1. Определение

`Concept` — рабочее пространство одной съёмки: замысел, референсы, обязательные кадры, памятка, подготовительный checklist и свободный Canvas.

Concept не является `Folder`, `Category` или самостоятельным `Collage`:

- один исходный `Photo` может одновременно находиться в нескольких Folders и Concepts;
- добавление в Concept создаёт ссылку на `Photo`, а не копию файла;
- организация внутри Concept не изменяет `Photo.folderIds`;
- Canvas хранит встроенную композицию и экземпляры изображений, но не меняет оригиналы и не появляется в общей библиотеке Collages.

## 2. Состав Concept

| Часть | Назначение | Владение |
| --- | --- | --- |
| Title | Короткое имя съёмки | Concept |
| Brief | Творческое направление | Concept |
| Shoot notes | Практические и творческие заметки | Concept |
| Date / Location | Контекст съёмки без геокодинга | Concept |
| Cover | Автоматическая или выбранная обложка | Concept; файл может быть shared или managed |
| References | Ссылки на исходные фотографии | ConceptReference |
| Tabs | Пользовательская организация references | ConceptTab |
| Shot list | Обязательные кадры из references | ConceptTodo |
| Reframe | Кадрирование только карточки Concept | ConceptReference |
| Canvas | Свободная композиция выбранной вкладки | Сохранённый Collage workspace |
| Shoot memo | Уникальный документ текста и фото | Concept |
| Preparation checklist | Текстовые задачи подготовки | ConceptChecklistItem |

## 3. Основные данные и инварианты

### Concept

Хранит стабильный ID, title, brief, notes, cover, необязательные date/location, created/updated и последнюю активную вкладку. Дата — локальный календарный день без времени.

### Cover

- `auto`: первая доступная reference становится обложкой;
- `manual`: источник — reference, Photo из Gallery или отдельный managed-media asset;
- если ручной источник недоступен, UI использует первую доступную reference, затем нейтральную заглушку;
- битая обложка не должна ломать список или detail screen.

### ConceptReference

Это независимая связь `Concept → Photo` с optional named tab, note и `NormalizedFrame`. Удаление reference не удаляет исходный Photo. Недоступный Photo превращается в placeholder с действиями Replace/Remove.

Порядок references задаётся **отдельно для каждого видимого scope**: `All`, каждого named tab и `Shot list`. Один и тот же reference может занимать разные позиции в `All`, назначенной named tab и `Shot list`; перестановка в одном scope не меняет остальные. Старое единственное поле `ConceptReference.order` считается legacy-порядком `All` и используется только как источник миграции, пока все scope не получили собственные последовательности.

Повторное добавление того же Photo в тот же Concept идемпотентно: второй reference не создаётся.

### Tabs

- `All` — виртуальный агрегат всех references;
- `Shot list` — виртуальный список обязательных кадров;
- named tabs создаёт пользователь;
- reference одновременно принадлежит максимум одному named tab, но остаётся виден в `All`;
- удаление named tab снимает assignment, не удаляя reference или Photo.

### Shot list

`ConceptTodo` связывает reference с обязательным кадром. Статус Done не изменяет reference. Завершённые кадры по умолчанию можно скрыть и вернуть через `Show completed`.

### Reframe

Scale, crop и offset нормализованы и принадлежат reference. Reframe меняет только отображение карточки Concept и camera overlay; исходный файл не модифицируется.

## 4. Shoot memo и Preparation checklist

У каждого Concept собственная memo. Она состоит из упорядоченных блоков:

- paragraph, включая bold-заголовки;
- short list;
- image из Refma Gallery или managed-media import.

`Memo templates` и `Checklist templates` — библиотека заготовок. Вставка материализует независимую копию: дальнейшее изменение или удаление template не меняет уже созданный Concept.

`Preparation checklist` — текстовые задачи подготовки. Он не связан с фото-вкладкой `Shot list` и имеет собственный порядок/completion state.

## 5. References workspace

Структурированный экран — основной способ работы с референсами:

- masonry/grid с предсказуемой плотностью;
- tabs всегда показывают текущий scope;
- обычный click/tap открывает общий Photo Viewer;
- neutral long press включает multi-select;
- `Move` переносит references в named tab или Shot list;
- `Reframe` меняет вид внутри карточки;
- drag имеет доступную альтернативу `Move to tab…`/context menu.

В Gallery можно вручную сортировать одну фотографию или текущий multi-selection:

- на macOS перенос начинается обычным primary-button drag после системного drag threshold, как перенос файлов в Finder; отдельный режим `Move` для desktop не требуется;
- на touch reorder начинается long press/drag, чтобы обычный вертикальный scroll оставался доступным;
- допустимы позиции перед первой, между двумя соседними и после последней фотографии;
- во время hover/drop виден контрастный монохромный insertion divider, но сама masonry/quilt раскладка не прыгает;
- для batch drag выбранные references сохраняют взаимный порядок текущего scope и вставляются одним непрерывным блоком;
- запись порядка выполняется один раз на drop и атомарно для затронутого scope; cancel не меняет данные.

Этот же drag session может закончиться на named tab, `Shot list` или Canvas. Drop на named tab меняет assignment и добавляет references в конец порядка target scope, если пользователь не выбрал конкретный insertion gap после автоматического открытия вкладки. Drop на `Shot list` идемпотентно создаёт todo-отношения. Drop на Canvas создаёт Canvas instances, не меняя Gallery order или tab assignment.

Перенос reference между tabs и добавление в Shot list — разные операции. Drop на `All` не используется как скрытая команда снятия assignment.

## 6. Canvas workspace

`All` всегда использует основной сохранённый Canvas. Named tab по умолчанию
получает отдельный Canvas, но через меню Canvas в Gallery может переключиться
на основной Canvas `All`; настройка сохраняется для этой вкладки. `Shot list`
по умолчанию использует Canvas `All`, но при необходимости также может создать
свой. Целевая реализация переиспользует редактор Collage, а не отдельный
упрощённый Canvas.

- Gallery references — единственный источник фотографий Canvas: фотографию нельзя добавить на Canvas, не добавив её в Gallery Concept;
- одно source photo допускает несколько независимых экземпляров;
- position, scale, rotation, crop, z-order, drawing и text принадлежат Canvas;
- `Remove from canvas` удаляет только экземпляр;
- фотографии можно перетащить из References в Canvas с сохранением drag session;
- drop файла с компьютера на Canvas сначала импортирует Photo в общую Gallery Refma, создаёт reference в Gallery Concept и только затем создаёт Canvas instance;
- удаление reference из Gallery удаляет все экземпляры этой фотографии из Canvas всех вкладок Concept;
- добавление фотографий выполняется кнопкой в Gallery; встроенный Canvas не показывает собственные `Add`, `Save`, `Public`, export и carousel actions;
- фон, view zones, drawing, text и все трансформации сохраняются автоматически вместе с Concept как единый embedded Collage snapshot;
- переход визуально ощущается как соседняя рабочая область;
- внутри Canvas обычный pan/drag принадлежит редактору; выход — явная стрелка или edge-swipe от левого края.

Legacy `CanvasDocument`/`CanvasInstance` остаются в storage adapters для совместимости backup/restore, но новый UI не создаёт custom Canvas.

## 7. Camera

Camera — мобильное продолжение конкретной reference, а не часть desktop workspace.

- вход из viewer сохраняет context Concept/reference/frame;
- overlay поддерживает visibility, Color/B&W/Contrast/Edges и horizontal Flip;
- film format и focal length задают композиционный preview;
- shutter создаёт временный still;
- сохранение в Refma и Photos выполняется только явно;
- overlay не запекается в исходный кадр.

На macOS camera entry не показывается.

## 8. Add to…

Общий picker разделяет `Folders` и `Concepts`. Для Concept пользователь выбирает сам Concept и destination tab либо Unassigned. Выбор хранится как draft до подтверждения; Cancel ничего не меняет.

Из Concept можно создать новый Concept с одним title и выбранными фотографиями, а остальные поля заполнить позже.

## 9. Создание, редактирование и удаление

- Concept можно сохранить с title и references, затем редактировать metadata, cover, memo и checklist;
- long press по карточке Concept открывает delete confirmation;
- удаление Concept каскадно удаляет его references, tabs, Shot list relations, memo/checklist и Canvas workspaces;
- shared Photo никогда не удаляется вместе с Concept;
- managed media удаляется только после проверки отсутствия других владельцев.

## 10. Backup и restore

Backup обязан включать:

- Concept и все его связи;
- per-Concept memo и checklist;
- memo/checklist templates;
- managed cover/memo media;
- embedded Canvas/Collage snapshots внутри Concept;
- legacy Canvas boxes до окончания периода совместимости.

После restore должны сохраняться активная вкладка, order, completion, frames, Canvas transforms и ссылки на доступные Photos.

## 11. macOS Studio — целевой UX

Desktop не растягивает мобильную колонку по центру окна. Concept открывается как image-first Studio в визуальном языке основного macOS-браузера Refma:

1. **Navigation rail** — узкий список Concepts с компактным `+`; это навигация, а не отдельная панель управления.
2. **Workspace** — единая почти полноэкранная область `References / Canvas`, в которой фотографии являются главным интерфейсом.
3. **Context overlay** — свойства текущего selection появляются временно поверх workspace и закрываются после действия. Постоянного inspector нет.

Правила:

- toolbar и tabs сохраняют положение при переключении References/Canvas;
- References и Canvas выглядят как две стороны одного workspace, а не разные приложения;
- на macOS Gallery и Canvas могут быть видны одновременно в `Split`; divider меняет их долю, а отдельные кнопки скрывают и возвращают каждую область;
- Canvas открывается без route-like full-screen смены дизайна;
- navigation rail сворачивается, context overlay всегда dismissible;
- multi-select поддерживает Shift/Cmd-click;
- карточки Gallery поддерживают прямой mouse drag без включения отдельного режима; drag текущего multi-selection переносит весь выбранный набор;
- Gallery показывает insertion divider при reorder и сохраняет независимый порядок `All`, каждой named tab и `Shot list`;
- drag дублируется context menu и keyboard-friendly commands;
- Space+drag панорамирует Canvas, `F` выполняет Fit to content;
- Delete удаляет только текущую сущность согласно context и требует подтверждение для Concept;
- mobile-only camera controls отсутствуют.

### Визуальный язык

macOS Studio продолжает существующий язык Refma: это цифровая тёмная комната и контактный лист, а не dashboard или офисная CRM.

- chrome должен визуально отступать, оставляя основную площадь фотографиям;
- title bar, navigation rail и рабочая лента используют минимальную высоту и мягкое тональное разделение;
- tabs выглядят как тонкая горизонтальная рабочая лента, а не набор крупных карточек;
- brief, memo и checklist открываются из компактных status items как popover или drawer;
- Move, Reframe и другие свойства появляются только для активного selection;
- запрещены крупные CTA-блоки, постоянная правая колонка, избыточные рамки и карточки вокруг каждой функции;
- тёмная и светлая темы используют одну и ту же иерархию и semantic color tokens: меняются материалы и контраст, но не структура экрана;
- selection, tabs, sliders, divider и primary actions остаются монохромными; цвет используется только при обязательной системной семантике;
- тёмная тема ощущается как darkroom, светлая — как light table.

### Desktop tabs и editorial mosaic

Named tabs не прячутся только в sidebar. Основная горизонтальная tab strip находится непосредственно над References mosaic и показывает `All`, `Shot list`, named tabs и `+`. При переполнении strip скроллится горизонтально; sidebar остаётся навигационным summary.

На macOS References используют не квадратную сетку, а детерминированный editorial quilt:

- большая акцентная плитка примерно раз в 8–12 фотографий;
- вертикальные, горизонтальные и малые detail tiles образуют повторяемый ритм;
- layout учитывает исходный aspect ratio и минимизирует crop;
- порядок references и keyboard focus остаются линейными и предсказуемыми;
- между плитками одинаковый gutter, без overlap и случайных дыр;
- selection, Move и Reframe не меняют геометрию уже видимого layout.

Готовая основа уже находится в зависимостях проекта: `flutter_staggered_grid_view ^0.7.0`. Для macOS рекомендуется `SliverQuiltedGridDelegate`; для узкого mobile layout остаётся `SliverMasonryGrid`. `Woven` и `Staired` допустимы для экспериментального moodboard mode, но не являются основным рабочим layout из-за менее плотного использования пространства.

Основной макет: [Gallery + Canvas Split workspace](../design/concept-macos-split-workspace-v4.png). Предыдущие theme studies: [тёмная тема](../design/concept-macos-studio-v3-dark.png) и [светлая тема](../design/concept-macos-studio-v3-light.png).

## 12. Состояния, которые дизайн обязан покрыть

- пустой Concept без references;
- Concept с десятками tabs и длинными названиями;
- orphaned reference;
- active multi-select;
- reorder первой/средней/последней позиции, batch reorder и независимые порядки tabs;
- Move/Reframe;
- empty Canvas и populated Canvas;
- empty/expanded memo и checklist progress;
- collapsed sidebar/inspector;
- loading, storage error и retry;
- Reduce Motion и keyboard-only navigation.
