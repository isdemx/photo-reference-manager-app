# ТЗ: унификация desktop shell и навигации Concepts

## Контекст

Desktop-экран Concepts сейчас визуально и навигационно отделён от основных
разделов Refma: у него собственная панель управления workspace, глобальный
левый sidebar исчезает, а локальная Gallery содержит дублирующие Back/Edit.
Это нарушает устойчивую модель приложения, уже используемую в Images,
Collages и Tags.

Документ описывает только shell/navigation и пункты 1–5 текущего запроса.
Контекстные меню Gallery, сохранение масштаба Canvas и inline-редактор Shoot
memo покрываются отдельными задачами.

## Цели

1. Сделать единый macOS/desktop topbar для списка Concepts и Concept Detail.
2. Сохранить глобальный app navigation при переходах в Concepts.
3. Перенести управление видимостью панелей Concept Detail в центр topbar.
4. Убрать дублирующие или неработающие действия из локальной Gallery.
5. Не менять мобильный UX Concepts.

## UX и поведение

### Единый topbar

- Concepts List и Concept Detail на desktop используют `MacosTopBar`.
- Слева остаются стандартные действия приложения: toggle sidebar, открыть
  новое окно, Back, Forward.
- Справа отображается тот же набор глобальных действий, что и в остальных
  основных разделах: Upload, Images, Collages, Concepts, Tags, Settings.
- Заголовок списка — `Concepts`; заголовок detail — название Concept.
- Back из detail выполняется через общий topbar. В локальном заголовке Gallery
  отдельной кнопки Back быть не должно.

### Глобальный sidebar

- Пункт `Concepts` доступен в `MacosSidebar` на всех основных desktop-экранах,
  где этот sidebar показывается.
- Переход выполняется через единый named route `/concepts`.
- На Concepts List sidebar не исчезает: список концептов занимает content area
  справа от него.
- На Concept Detail sidebar также остаётся; локальный список соседних Concepts
  показывается внутри workspace справа от глобального sidebar и не заменяет
  app navigation.
- Состояние раскрытия sidebar использует общий preference
  `macos.sidebar.open`.

### Переключатели панелей Concept Detail

- Все четыре toggle (`Concepts`, `Gallery`, `Canvas`, `Info`) собраны одной
  группой в центре общего topbar.
- Toggle сохраняют текущее поведение видимости, persistence и запрет скрыть
  последнюю видимую панель.
- Отдельного действия `Show all panels` нет.
- Под topbar не остаётся второй локальной toolbar только ради pane toggles.
- При недостаточной ширине применяется существующий compact/effective layout;
  persisted visibility от временной компактизации не меняется.

### Локальная Gallery

- Gallery продолжает показывать название/счётчик и рабочие действия добавления,
  selection, move/reframe.
- Неактивная кнопка `Edit` удаляется из Gallery на desktop.
- Мобильный edit flow сохраняется там, где он доступен через переданный
  `editorBuilder`.

## Технические требования

- Переиспользовать `MacosTopBar` и `MacosSidebar`; не создавать похожую копию.
- Добавить `/concepts` в корневую таблицу routes и initial-route dispatch для
  новых окон.
- `ConceptDesktopWorkspace` должен отдавать pane controls во внешний chrome,
  сохраняя самостоятельный test seam для widget-тестов.
- Не менять domain/Hive schema и данные Concept.
- Не откатывать существующие изменения dirty worktree.
- Форматировать только изменённые Dart-файлы.

## Acceptance criteria

1. На desktop открытие `/concepts` показывает общий `MacosTopBar`, глобальный
   `MacosSidebar` и список Concepts справа.
2. Пункт Concepts присутствует в topbar и sidebar основных desktop-разделов.
3. После открытия Concept Detail глобальные topbar/sidebar остаются видимыми.
4. В центре topbar detail есть ровно четыре pane toggle; все находятся в одной
   визуальной группе.
5. `concept-workspace-show-all` отсутствует.
6. В body workspace нет отдельной 42px toolbar с pane controls.
7. Back доступен в общем topbar detail; в Gallery нет отдельной back-кнопки.
8. На desktop в Gallery отсутствует `edit-concept`; рабочие Gallery actions не
   меняются.
9. На mobile существующий AppBar/detail navigation и доступный edit action не
   регрессируют.
10. Скрытие/возврат панелей и сохранение preferences продолжают работать.

## Тесты

- Widget: `ConceptDesktopWorkspace` показывает четыре сгруппированных toggle,
  не показывает Show all и не создаёт внутреннюю toolbar при внешнем chrome.
- Widget: toggle скрывает соответствующую pane, последнюю pane скрыть нельзя.
- Widget: `MacosTopBar` показывает действие Concepts вместе с глобальными
  actions и не перекрывает center actions drag area.
- Widget/screen: desktop Concept Gallery не содержит `edit-concept`.
- Regression: существующие тесты `concept_workspace_layout`,
  `concept_desktop_layout_widgets`, `concept_detail_screen` и
  `macos_top_bar_gestures`.
- Static: `flutter analyze` для изменённых файлов (или полный analyze с явным
  перечислением уже существующих unrelated diagnostics).

## Definition of done

- Все acceptance criteria реализованы.
- Узкие тесты проходят.
- Изменения не затрагивают unrelated пользовательские файлы и не требуют
  миграции данных.
