# SD task — Concept desktop Gallery / Canvas / Info workspace

Статус: реализовано SD-агентом; остаётся follow-up для единого Canvas selection snapshot, описанный ниже.

Нормативный источник: [`../specs/concept-desktop-split-workspace.md`](../specs/concept-desktop-split-workspace.md).

## Цель

Реализовать desktop-only рабочее пространство Concept из трёх независимо скрываемых и изменяемых по ширине панелей:

`Gallery | Canvas | Info`

Не менять mobile UX и не создавать новую доменную сущность Canvas: использовать существующий сохранённый Collage workspace Concept tab.

## Обязательный результат

1. На macOS/desktop Concept использует новый three-pane layout; mobile сохраняет текущий page-based flow.
2. В toolbar есть три монохромных toggle: Gallery, Canvas, Info.
3. Любую панель можно скрыть/вернуть, но последнюю видимую скрыть нельзя.
4. Между соседними видимыми панелями есть keyboard-focusable draggable divider.
5. Hard minimum widths: Gallery 280 px, Canvas 320 px, Info 240 px; navigation rail не уже 144 px, если он входит в этот экран.
6. Default proportions: 42/38/20. Double-click или Enter на divider возвращает defaults текущего набора видимых панелей.
7. Visibility и размеры сохраняются через `SharedPreferences` как device-local desktop preference.
8. Info содержит Concept metadata, memo/checklist summary и selection section. Скрытие Info не сбрасывает selection.
9. Gallery и Canvas используют одну active tab. Существующий drag payload работает напрямую между видимыми панелями без route/page handoff.
10. UI controls, active, focus, divider и drop-target states полностью neutral monochrome; не использовать `colors.accent` для этой workspace chrome.

## Технические ограничения

- Сохранить пользовательские изменения в dirty worktree; не откатывать и не форматировать несвязанные файлы.
- Предпочесть отдельные testable widgets/state classes вместо дальнейшего разрастания `ConceptDetailScreen`.
- Разместить pure layout math отдельно, чтобы unit-тестировать clamp, redistribution и visibility transitions без pump большого экрана.
- SharedPreferences adapter должен быть инъецируемым либо иметь test seam; тесты не должны зависеть от реального диска.
- Не менять domain/Hive/backup schema: layout — presentation preference.
- Не ломать существующие keys и mobile tests без необходимости.
- Не удалять существующий mobile edge-swipe/back flow.

## Рекомендуемые точки интеграции

- `lib/src/presentation/screens/concept_detail_screen.dart` — desktop branch и общая active-tab state;
- новый `lib/src/presentation/widgets/concept_desktop_workspace.dart` — shell, pane toggles, dividers;
- новый `lib/src/presentation/widgets/concept_info_panel.dart` — Info content;
- новый `lib/src/services/concept_workspace_preferences.dart` — persistence;
- существующие `PhotoCollageWidget`, `_ConceptScrollView` и `ConceptReferenceDragPayload` переиспользовать, а не копировать.

Имена файлов рекомендательные: допустима более чистая декомпозиция при сохранении поведения.

## Проверки

- unit: default state, seven non-empty visibility combinations, reject hiding last pane, minimum-width clamp, resize redistribution, restore defaults;
- widget: three toggles, two dividers, show/hide each pane, selection survives Info toggle, semantics labels and keyboard divider controls;
- widget: narrow width temporarily collapses Info first and restores it without overwriting explicit preference;
- widget/integration: Gallery drag creates Canvas instance while both panes remain visible;
- regression: existing Concept mobile tests and Canvas behavior;
- `dart format` только изменённых Dart-файлов;
- `flutter analyze` и целевые tests.

## Definition of done

- Реализация соответствует PE acceptance criteria.
- Нет цветных accent controls в desktop workspace.
- Целевые тесты проходят; известные unrelated failures перечислены отдельно.
- Агент возвращает список файлов, команды проверок и оставшиеся риски.

## Остаточный риск после первой реализации

- `Info → Selection` сейчас следует selection Gallery. У существующего
  `PhotoCollageWidget` нет единого публичного callback для selection: выбор
  Canvas распределён между active photo, text, drawing, view-zone и
  multi-selection состояниями. Добавлять фиктивный счётчик только для одного
  из этих состояний нельзя. Для полного соответствия PE нужен отдельный
  follow-up: ввести типизированный `CollageSelectionSnapshot` и единый
  `onSelectionChanged`, после чего передавать последнюю явно изменённую
  selection в `ConceptInfoPanel`.
