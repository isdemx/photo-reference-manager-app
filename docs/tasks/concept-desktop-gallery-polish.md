# PE task — Concept desktop gallery and workspace polish

Статус: утверждённое ТЗ для реализации.

Связанные документы:

- [`../product/concept-overview.md`](../product/concept-overview.md)
- [`../specs/concept-desktop-split-workspace.md`](../specs/concept-desktop-split-workspace.md)
- [`concept-desktop-three-pane-implementation.md`](concept-desktop-three-pane-implementation.md)

## 1. Цель

Сделать desktop Concepts цельным рабочим пространством, в котором Gallery является
источником фотографий, Canvas — постоянной рабочей областью, а Info — компактным
инспектором Concept. Исправить опасную семантику удаления, stale UI после add/reorder
и desktop-представление фотографий, которое сейчас кропит исходники.

Mobile UX не должен регрессировать. Изменения, явно названные desktop-only ниже,
не переносятся на iPhone/Android.

## 2. Concept-specific multi-selection

Общую панель действий обычной Gallery нельзя напрямую использовать внутри Concept:
её destructive action удаляет исходный `Photo` глобально.

Для выбранных Concept references оставить:

- просмотр выбранных фотографий;
- добавление тегов;
- добавление в папку;
- добавление в `Shot list`;
- share, если он уже доступен в платформенном UI;
- `Remove from Concept`.

Убрать из Concept selection:

- создание video/slideshow;
- создание collage/carousel;
- `Delete chosen media` и любой другой путь глобального удаления исходного Photo.

`Remove from Concept` обязан:

1. показать confirm с формулировкой, что оригинальные фотографии останутся в All
   Photos, папках и других Concepts;
2. удалить только `ConceptReference` выбранного Concept;
3. применить существующие каскады Concept: убрать соответствующие Shot list links и
   Canvas instances;
4. не удалять исходный `Photo`;
5. после успеха обновить Gallery и очистить selection один раз для всей batch-операции.

Глобальное удаление из медиатеки в этом iteration не показывать.

## 3. Desktop context menu

Secondary click по фотографии в Concept Gallery открывает context menu с тем же
набором команд и той же семантикой, что selection toolbar:

1. View;
2. Add tags;
3. Add to folder;
4. Add to Shot list;
5. Share (если поддерживается);
6. Remove from Concept.

Video, collage, carousel и global delete отсутствуют.

Если secondary click сделан по уже выбранной карточке, команды применяются ко всему
текущему selection. Если по невыбранной — только к этой карточке. Само открытие меню
не должно неожиданно сбрасывать или менять selection.

Toolbar и context menu должны использовать общий action executor, чтобы их поведение
не расходилось. Для меню переиспользовать существующий `DesktopContextMenu`.

## 4. Live Gallery updates

После добавления существующей или импортированной фотографии карточка должна появиться
в открытой Gallery сразу, без выхода из Concept и повторного входа.

Обновление Concept references и `PhotoBloc` должно стать одной согласованной UI-
операцией. Нельзя оставлять экран в состоянии, где новый reference уже сохранён, но
считается unavailable из-за старого snapshot `PhotoBloc`.

При добавлении уже существующего reference из named tab должна корректно обновляться
его tab assignment, а не только возвращаться старый reference.

## 5. Immediate reorder feedback

После drop одной или нескольких фотографий Gallery немедленно перестраивает masonry
в новом логическом порядке. Пользователь не должен прокручивать экран, менять tab или
переоткрывать Concept, чтобы увидеть итог.

- сохранить независимый порядок `All`, каждой named tab и `Shot list`;
- сохранить внутренний порядок batch;
- обновлять layout/revision key по active scope и ordered reference IDs либо использовать
  эквивалентную надёжную invalidation;
- при ошибке сохранения вернуть предыдущий визуальный порядок и показать feedback.

## 6. Desktop photo presentation

Desktop Gallery должна показывать фотографию целиком и использовать естественную
мозаику по aspect ratio источника:

- tile получает размер из реального aspect ratio изображения;
- portrait и landscape не приводятся к искусственному циклу фиксированных высот;
- identity frame не кропит изображение (`contain` или ratio-sized equivalent);
- пользовательский reframe/crop продолжает работать и может намеренно менять видимый
  фрагмент;
- сложный художественный quilt/оптимизатор рядов в этот iteration не требуется.

Если получение ratio ещё не завершено, использовать стабильный placeholder, который
не вызывает скачков в одну колонку и повторного кропа.

## 7. Desktop workspace layout

На macOS Gallery не повторяет мобильную intro-страницу.

Desktop-only:

- полностью скрыть большое hero/cover изображение из Gallery;
- убрать из Gallery title, brief/date/location, `Shoot memo` и кнопку `Canvas`;
- Gallery содержит tabs, photo actions и masonry;
- Canvas остаётся постоянно доступной рабочей панелью и не требует CTA внутри Gallery;
- Info содержит title Concept, brief/date/location, shoot notes, Shoot memo/checklist и
  небольшой cover thumbnail вместо hero;
- основная визуальная пара — Gallery слева и Canvas справа; Info остаётся компактным
  independently hideable inspector между ними либо рядом с правой границей, без
  дублирования контента.

Порядок видимых областей для desktop: `Concepts | Gallery | Canvas | Info`.
Concepts — отключаемая колонка быстрого переключения, toggle которой находится
слева сразу после safe area traffic lights. Gallery и Canvas
остаются соседними рабочими поверхностями, а редактируемый inspector Info занимает
привычную крайнюю правую колонку. При скрытом Info остаётся прямой split
`Gallery | Canvas`.

Gallery и Canvas передают друг другу свою долю ширины целиком при скрытии одной из
них; Concepts и Info не должны забирать эту освободившуюся основную площадь.

Pane visibility controls:

- не накладываются на macOS traffic lights;
- используют зарезервированный leading inset существующего macOS chrome;
- не заключены в отдельные круглые bordered-кнопки;
- остаются глобально доступными, даже когда соответствующая pane скрыта;
- сохраняют текущие rules minimum width, persistence и запрет скрыть последнюю pane;
- остаются монохромными в dark/light theme.

Mobile intro, hero, memo card и Canvas navigation остаются без изменений.

## 8. Технические точки интеграции

- `lib/src/presentation/screens/concept_detail_screen.dart`
- `lib/src/presentation/widgets/mobile_multi_select_bar.dart` — не менять глобальную
  семантику; Concept получает собственную конфигурацию/панель
- `lib/src/presentation/widgets/desktop_context_menu.dart`
- `lib/src/presentation/widgets/concept_desktop_workspace.dart`
- `lib/src/presentation/widgets/concept_info_panel.dart`
- `lib/src/presentation/widgets/concept_workspace_layout.dart`
- `lib/src/domain/repositories/concept_repository.dart` и реализации, только если для
  безопасной batch-операции нужен новый атомарный API

Не менять Hive schema и backup format без отдельной необходимости.

## 9. Acceptance criteria

1. В Concept selection нет Video/Collage/Carousel/global Delete.
2. `Remove from Concept` ясно сообщает scope и сохраняет исходные Photos.
3. Right click даёт Concept-specific menu и корректно работает для single/batch.
4. Новая фотография появляется в открытой Gallery сразу после add/import.
5. Reorder визуально применяется сразу после drop без дополнительного scroll.
6. Порядки All/named tabs/Shot list независимы и переживают reload.
7. Desktop masonry показывает portrait/landscape целиком в естественных пропорциях.
8. Desktop Gallery не содержит hero, Shoot memo и Canvas CTA.
9. Concept title и memo находятся в Info; cover представлен только компактным thumbnail.
10. Desktop pane controls не пересекаются с traffic lights и не имеют лишних круглых
    контейнеров.
11. Canvas является правой основной рабочей областью; при скрытом Info layout выглядит
    как единый `Gallery | Canvas` workspace.
12. Mobile Concept сохраняет прежнюю intro-страницу и navigation flow.

## 10. Проверки

- widget tests для состава Concept toolbar/context menu и batch scope;
- repository/widget test: remove reference не удаляет source Photo и чистит Concept
  links/Canvas instances;
- widget test live add/import без route reopen;
- widget test immediate reorder positions без scroll;
- tests независимого order All/named/Shot list;
- widget/golden-level assertions для portrait/landscape aspect-fit;
- desktop layout tests: no hero/memo/Canvas CTA in Gallery, title/memo in Info,
  `Gallery | Canvas | Info`, safe macOS leading inset;
- mobile regression tests;
- `dart format` только изменённых Dart-файлов;
- `flutter analyze` и целевые `flutter test`.

## 11. Не входит

- глобальное удаление Photo из Concept UI;
- новый collage/video/carousel flow;
- сложный editorial/quilt layout optimiser;
- изменение доменной модели Canvas;
- редизайн mobile Concept.
