# Refma — PE: трёхпанельное рабочее пространство Concept на macOS

Статус: утверждённое PE-ТЗ для реализации.

Связанные материалы:

- продуктовая модель Concept: [`../product/concept-overview.md`](../product/concept-overview.md);
- целевой макет: [`../design/concept-macos-split-workspace-v4.png`](../design/concept-macos-split-workspace-v4.png).

## 1. Результат

На macOS пользователь может одновременно видеть список Concepts, Gallery активной вкладки, Canvas этой же вкладки и Info. Области находятся в одном workspace, разделены вертикальными перетаскиваемыми перегородками и визуально ощущаются частями одного рабочего стола.

Порядок фиксирован: `Concepts | Gallery | Canvas | Info`. Concepts — быстрый
переключатель текущего документа; его visibility toggle находится слева в toolbar,
сразу после безопасной зоны macOS traffic lights. Остальные pane toggles остаются
справа.

Пользователь может:

- менять ширину Gallery, Canvas и Info перетаскиванием divider между соседними видимыми областями;
- менять ширину Concepts тем же divider и скрывать/показывать колонку независимо;
- скрыть Gallery и отдать всё пространство Canvas;
- скрыть Canvas и отдать всё пространство Gallery;
- скрыть Info, когда данные и свойства не нужны;
- независимо вернуть любую скрытую область;
- одним действием восстановить все три области;
- перетащить одну или несколько фотографий прямо из Gallery на Canvas;
- обычным mouse drag перенести одну фотографию или текущий multi-selection на named tab, `Shot list` либо новую позицию в Gallery;
- продолжать работать с Canvas независимо от прокрутки Gallery.

Функция desktop-only. Она не меняет мобильную навигацию между References и Canvas.

## 2. Продуктовые принципы

- Refma остаётся чёрно-белым приложением. Навигационные и selection-состояния выражаются контрастом, толщиной линии, заливкой neutral surface и формой, а не цветом.
- Цвет допустим только там, где несёт обязательную семантику: системная ошибка, destructive warning либо цвет самой фотографии. Обычные active, hover, focus, drag target и progress не получают цветной accent.
- Gallery, Canvas и Info — не разные страницы и не разные приложения, а синхронные области одного Concept и одной активной вкладки.
- Фотографии являются главным интерфейсом; chrome занимает минимальную площадь.
- Info объединяет сведения Concept, memo/checklist summary и контекстные свойства selection. Внутренние секции сворачиваются и не превращаются в набор тяжёлых dashboard-карточек.

## 3. Layout modes

`ConceptDesktopWorkspaceLayout` хранит независимую видимость трёх областей и их последние размеры:

- `galleryVisible`;
- `canvasVisible`;
- `infoVisible`;
- `galleryWidth`, `canvasWidth`, `infoWidth` либо эквивалентные нормализованные proportions.

Допустимы все семь непустых комбинаций видимости: три single-pane, три pair и режим со всеми тремя панелями. Одновременно скрыть все области нельзя. Если пользователь пытается скрыть последнюю видимую область, toggle остаётся включённым и UI даёт ненавязчивый feedback.

В рабочей ленте находятся три компактные toggle-кнопки с иконкой и accessibility label:

- `Show/Hide Gallery`;
- `Show/Hide Canvas`;
- `Show/Hide Info`.

В single-pane/pair режиме скрытая область остаётся доступной той же кнопкой. Команда `Show all` возвращает последние валидные размеры трёх панелей. Активное состояние обозначается монохромной заливкой/обводкой, без цветного accent.

## 4. Divider

- Divider появляется между каждой парой соседних видимых панелей; он вертикальный, визуально 1 px, с невидимой hit area не менее 10 px.
- На hover появляется системный resize cursor; каждый divider получает keyboard focus отдельно.
- Default proportions при четырёх панелях: Concepts 16%, Gallery 34%, Canvas 32%, Info 18%.
- Небольшие hard minimum widths: Concepts 220 px; Gallery 280 px; Canvas 320 px; Info 240 px. Navigation rail, если открыт отдельно от workspace, имеет minimum 144 px.
- Gallery и Canvas владеют общей основной долей: если скрыт Canvas, вся его доля
  переходит Gallery; если скрыта Gallery, вся её доля переходит Canvas. Concepts и
  Info при этом не растягиваются за счёт скрытой основной поверхности.
- Double-click по divider восстанавливает default proportions для текущего набора видимых панелей.
- Keyboard: стрелки меняют соседние размеры на 2% доступной ширины, `Shift+Arrow` — на 10%, `Enter` возвращает default proportions.
- При достижении minimum divider упирается в предел, но не скрывает область автоматически. Скрытие выполняется только явной toggle-кнопкой.
- При скрытии панели освободившаяся ширина распределяется между оставшимися пропорционально их текущим размерам. При возврате восстанавливается последняя ширина возвращаемой панели с соблюдением minimum остальных.
- Последние валидные размеры и visibility сохраняются локально на устройстве и восстанавливаются после перезапуска. Это view preference, не часть backup Concept.

## 5. Info

Info является самостоятельной правой панелью, а не modal inspector. Она содержит компактные сворачиваемые секции:

1. `Concept` — title, brief, date, location и действие Edit;
2. `Memo` — preview и переход к полному документу;
3. `Preparation` — checklist progress и быстрые checkbox actions;
4. `Selection` — появляется только при selection в Gallery или Canvas и показывает доступные свойства выбранной сущности.

Если selection отсутствует, секция `Selection` скрыта. Если выбрано несколько элементов, Info показывает количество и только общие batch actions. Скрытие Info не очищает selection и не закрывает активный Concept. Возврат панели восстанавливает раскрытые секции в пределах текущей сессии.

## 6. Общий контекст Gallery, Canvas и Info

- Обе области всегда показывают одну активную Concept tab: `All`, `Shot list` или named tab.
- Переключение tab одновременно обновляет Gallery и Canvas, не сбрасывая zoom/pan Canvas без необходимости.
- Gallery показывает source references; Canvas показывает независимые instances тех же sources.
- Прокрутка Gallery и pan/zoom Canvas независимы.
- Selection принадлежит области: Gallery selection не заменяет Canvas selection. При переносе Gallery selection остаётся активным до завершения или отмены drag.
- Info следует последней области, где пользователь явно изменил selection, и не перехватывает gestures Gallery/Canvas.
- `Esc` отменяет drag/selection/modal action в текущей области, но не меняет workspace mode.

### Gallery как source of truth

- Все фотографии, используемые Canvas, обязаны иметь `ConceptReference` в Gallery этого Concept.
- Кнопка `Add photos` находится в header Gallery и открывает тот же picker, что используется обычными Collages.
- Встроенный Canvas не имеет отдельной кнопки Add: внутрь него попадают только drag/drop из Gallery либо внешний file drop.
- Внешний file drop на Canvas выполняет атомарный пользовательский сценарий: импорт в общую Gallery Refma → reference в Gallery Concept → instance на Canvas.
- Удаление reference из Gallery каскадно удаляет все Canvas instances этого `photoId` во всех tabs Concept. Оригинальный Photo не удаляется.
- Canvas хранится внутри Concept как per-tab embedded Collage snapshot и автосохраняется вместе с Concept. Он не появляется в общей библиотеке Collages, не имеет Public/Private и отдельной команды Save.
- Snapshot сохраняет background, instances со всеми transforms/crop/filter/video properties, pan/zoom, view zones, drawing strokes и text items.

## 7. Drag из Gallery в Canvas

- Drag одной карточки переносит этот source; drag выбранной группы переносит всю selection.
- Canvas целиком становится drop target, но подсветка остаётся монохромной: светлая/тёмная рамка и лёгкое изменение surface, без цветного glow.
- Drop создаёт новые Canvas instances в точке курсора с безопасным каскадным offset для группы.
- Source references из Gallery не удаляются и не меняют tab assignment.
- Один source можно добавить на Canvas несколько раз.
- Если source уже представлен на Canvas, drop всё равно создаёт ещё один instance; modifier и отдельного подтверждения не требуется.
- При `canvasOnly` перенос из скрытой Gallery невозможен; пользователь сначала включает Split либо возвращает Gallery.
- Keyboard/context-menu fallback `Add to canvas` применяется только к уже существующей Gallery reference, затем focus переходит к созданному instance.

## 7.1. Desktop direct drag и reorder Gallery

- На macOS карточка начинает drag обычным движением primary button после системного drag threshold. Предварительно включать `Move` или удерживать кнопку не нужно. Click без преодоления threshold по-прежнему открывает Viewer.
- Если pointer-down пришёлся на выбранную карточку, payload содержит весь текущий multi-selection; иначе drag переносит только карточку под курсором и делает её активной selection. Взаимный порядок batch берётся из текущего scope.
- Один drag payload принимают Canvas, named tabs, `Shot list` и insertion gaps текущей Gallery. Drop на Canvas не меняет Gallery; drop на named tab меняет assignment; drop на `Shot list` идемпотентно добавляет todo; drop в gap меняет только порядок текущего scope.
- `All` не является drop-командой снятия named assignment. Для этого остаётся явное `Remove from tab`.
- При hover над tab используется ясно различимый neutral target state. Для длинной tab strip включается контролируемая горизонтальная автопрокрутка; смена active tab по hover не должна завершать или пересоздавать drag session.

### Insertion divider

- Reorder поддерживает gap перед первым item, между соседними items и после последнего item. Пустая Gallery содержит один drop slot на месте empty state.
- Текущий порядок остаётся линейным независимо от masonry/quilt геометрии. Pointer сопоставляется ближайшему логическому gap; indicator рисуется вдоль соответствующего края tile/ряда поверх layout и не вызывает relayout/скачок карточек.
- Divider имеет не менее 2 px видимой толщины, контраст в dark/light themes и увеличенную невидимую hit area. Цветной accent не используется.
- При batch reorder dragged references сначала исключаются из виртуальной последовательности, затем вычисляется insertion index. Это предотвращает off-by-one при переносе вперёд и назад. Drop внутрь собственного непрерывного блока является no-op.
- Hover никогда не пишет в repository. На drop новая последовательность сохраняется одной операцией; при ошибке восстанавливается исходный порядок и показывается ненавязчивый error/retry.
- `Esc`, pointer cancel, уход из окна и закрытие Concept отменяют drag без изменения порядка.

### Независимый порядок scopes

- `All`, каждая named tab и `Shot list` имеют самостоятельную последовательность reference IDs. Перестановка в одном scope не меняет позицию тех же references в других scopes.
- Named tab содержит только references с соответствующим `tabId`; `Shot list` — только references с `ConceptTodo`; `All` — все references. Последовательность scope не может содержать чужие, удалённые или повторяющиеся IDs.
- Новая reference добавляется в конец `All` и назначенного target scope. Добавление в `Shot list` помещает её в конец `Shot list`; повторный idempotent drop существующей todo-карточки не создаёт duplicate.
- При переносе между named tabs reference удаляется из последовательности source tab, добавляется в target и сохраняет независимую позицию в `All`. Удаление reference очищает его ID из всех scope orders.
- Для старых данных единственный `ConceptReference.order` детерминированно создаёт начальную последовательность `All`; named tabs и `Shot list` при первой миграции наследуют относительный порядок соответствующего подмножества. Миграция идемпотентна и входит в backup/restore.
- Repository обязан предоставлять атомарную batch-команду reorder/transfer. Цикл одиночных `updateReference` не является допустимой реализацией: crash между записями не должен оставлять одинаковые order или частично перенесённый batch.

### Mobile parity

Split workspace остаётся desktop-only, но ручная сортировка — общая функция Concept Gallery. На iOS/Android reorder начинается long press/drag одной карточки или выбранной группы и использует тот же insertion divider, batch semantics и независимый per-scope order. Обычный swipe/scroll не запускает reorder. VoiceOver/TalkBack и keyboard fallback предоставляют `Move before…`, `Move after…`, `Move to start/end` и `Move to tab…`.

## 8. Адаптивность окна

- Три панели доступны, когда workspace после navigation rail вмещает minimum widths всех видимых панелей и divider hit areas.
- При уменьшении окна автоколлапс сначала временно скрывает Info, затем неактивную из Gallery/Canvas. Он не переписывает явный пользовательский visibility preference.
- Текущая foreground pane всегда остаётся видимой. Если Canvas содержит active gesture/edit, Canvas считается foreground.
- При повторном расширении приложение восстанавливает временно скрытые панели, если пользователь сам не менял visibility после collapse.
- Navigation rail может быть свёрнут независимо и не считается частью Gallery.
- Full screen использует сохранённые размеры и visibility.

## 9. Визуальная система

Тёмная и светлая темы имеют одинаковую геометрию.

- Dark: near-black workspace, charcoal auxiliary surfaces, white/gray controls.
- Light: warm off-white workspace, pale-gray auxiliary surfaces, graphite controls.
- Нет cyan, blue, green или другого brand accent для selection, tabs, sliders, divider и primary actions.
- Выбранная фотография: 1–2 px контрастная neutral outline.
- Drag target: neutral dashed/solid outline и небольшое тональное изменение.
- Primary action отличается весом/контрастом, а не цветом.
- Destructive action может использовать системный red только в момент подтверждения или ошибки; в обычной toolbar остаётся neutral.

## 10. Состояния

Дизайн и реализация обязаны покрыть:

- три панели Gallery/Canvas/Info без selection;
- все pair и single-pane combinations;
- Gallery selection и drag preview над Canvas;
- reorder одной карточки и multi-selection в начало, середину и конец Gallery;
- независимые порядки `All`, двух named tabs и `Shot list` после переключения и restart;
- hover/autoscroll tab strip, drag cancel и storage error rollback;
- Gallery/Canvas selection и обновление секции Selection в Info;
- скрытие Info без сброса selection и её восстановление;
- divider hover/focus/drag и minimum limits для обеих перегородок;
- пустую Gallery, пустой Canvas и обе области с контентом;
- loading/error одной области без блокировки другой;
- compact-window collapse и последующее восстановление;
- light/dark theme, Reduce Motion и keyboard-only navigation.

## 11. Acceptance criteria

1. Gallery, Canvas и Info одной активной tab видны одновременно и меняют размер без layout jumps или потери состояния.
2. Все три области можно независимо скрыть; пустой workspace недостижим; `Show all` возвращает последние валидные размеры.
3. Visibility и размеры переживают restart как локальная desktop preference.
4. Ни одна видимая область не становится уже своего hard minimum; divider останавливается на пределе.
5. Переключение tab синхронно обновляет Gallery, Canvas и Info и не смешивает Canvas разных tabs.
6. Info показывает сведения Concept и контекст последнего selection; скрытие панели не сбрасывает selection.
7. Drag одной фотографии и multi-selection создаёт независимые Canvas instances в ожидаемой точке, не меняя Gallery sources.
8. Gallery scroll и Canvas pan/zoom не перехватывают жесты друг друга; divider имеет отдельную hit area и resize cursor.
9. При узком окне интерфейс безопасно коллапсирует панели и восстанавливает их при расширении согласно правилам выше.
10. Все active/focus/drag состояния различимы без цветного accent в обеих темах.
11. Все действия доступны мышью и клавиатурой, имеют semantics/accessibility labels и корректный focus order.
12. Widget tests покрывают visibility combinations, minimum widths, divider movement, compact collapse, Info selection и drag payload; macOS integration smoke покрывает restart и перенос в Canvas.
13. Canvas никогда не содержит photo вне Gallery Concept; внешний drop добавляет source в обе Gallery, а удаление reference каскадно очищает Canvas без потери drawing/text/zones/background.
14. На macOS primary-button drag работает без отдельного Move mode и одним непрерывным session принимает Canvas, named tab, Shot list и Gallery insertion gaps.
15. На macOS и mobile одна или несколько references переставляются в начало, между items и в конец с видимым insertion divider; batch сохраняет внутренний порядок.
16. Reorder текущего scope не меняет порядок остальных scopes; состояние переживает restart и backup/restore без duplicate/missing IDs.
17. Hover/cancel не пишет данные, а drop сохраняет batch атомарно и корректно откатывает UI при ошибке.

## 12. Не входит

- одновременный просмотр разных tabs в Gallery и Canvas;
- несколько Canvas рядом;
- изменение порядка Gallery/Canvas/Info перетаскиванием колонок;
- floating/detached windows;
- изменение доменной модели Canvas instances;
- перенос split view на iPhone/Android;
- цветовые темы или пользовательский accent color.
