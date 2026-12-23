# Refma — ТЗ: заготовки и уникальная памятка Concept

Статус: утверждённое PE-ТЗ для реализации.

Связанные материалы:

- продуктовый бриф: [`../briefs/concept-memo-library.md`](../briefs/concept-memo-library.md);
- дизайн: [`../design/concept-memo-editor-v2.png`](../design/concept-memo-editor-v2.png).

## 1. Результат

Текущая глобальная `Shoot memo` заменяется на две независимые системы:

1. В Settings хранится библиотека `Memo templates`: повторно используемые заготовки с названием и упорядоченными блоками текста/фото.
2. Каждый Concept хранит собственный уникальный документ памятки и локальный `Preparation checklist`.

Выбор заготовки работает как `Insert`: её название вставляется жирным текстовым блоком, затем вставляются остальные блоки. После вставки постоянной связи с заготовкой нет. Несколько заготовок образуют один поток блоков, который можно свободно редактировать.

Фото-вкладка Concept `To-do` во всём пользовательском UI переименовывается в `Shot list`. Имена классов и storage keys `ConceptTodo` / `todo` сохраняются для совместимости.

## 2. Scope

Входит:

- CRUD контентных заготовок в Settings;
- блоки `paragraph` и `image`; заголовок материализуется как `paragraph(bold: true)`;
- выбор нескольких заготовок и вставка в документ Concept;
- вставка фотографий из Gallery и memo-only import;
- редактирование, удаление и изменение порядка блоков документа Concept;
- CRUD общих шаблонов checklist item в Settings;
- выбор нескольких checklist templates для Concept;
- создание, редактирование, удаление, порядок и completion локальных checklist items;
- сохранение нового локального checklist item в библиотеку по явному выбору;
- независимость существующих Concepts от изменений/удаления шаблонов;
- миграция текущей глобальной памятки без потери текста и изображений;
- backup/restore, каскадное удаление и очистка неиспользуемых managed media;
- widget/unit/storage tests;
- английский UI согласно дизайн-макету.

Не входит:

- теги, поиск и template sets/presets;
- синхронизация вставленного контента с оригиналом;
- push-напоминания, deadlines, owners и подзадачи;
- rich text кроме `bold` существующего блока;
- аналитика.

## 3. Доменная модель

Существующие `ShootMemo`, `ShootMemoBlock` и `MemoImageSource` остаются wire-compatible и используются как документ блоков.

Добавить:

```dart
class MemoTemplate {
  String id;
  String title; // non-blank, уникальность не обязательна
  ShootMemo body;
  DateTime createdAt;
  DateTime updatedAt;
}

class ChecklistTemplate {
  String id;
  String text; // trimmed, non-blank
  DateTime createdAt;
  DateTime updatedAt;
}

class ConceptChecklistItem {
  String id;
  String conceptId;
  String text; // trimmed, non-blank
  int order; // >= 0
  bool isDone;
  DateTime? completedAt; // null when !isDone
}
```

Инварианты:

- IDs непустые и стабильные.
- В `MemoTemplate.body` IDs блоков уникальны внутри одной заготовки.
- В документе Concept IDs блоков уникальны внутри документа.
- При вставке заготовки каждый блок получает новый UUID; ID блоков шаблона не копируются.
- Заголовок заготовки материализуется новым `paragraph` с `bold: true` перед её телом.
- Пустые текстовые блоки при сохранении отбрасываются; image blocks сохраняются.
- В одном Concept не допускаются два checklist item с одинаковым ID. Одинаковый текст допустим, но UI предупреждает перед созданием точного дубля.
- Повторное открытие picker может снова вставить ту же заготовку: после первой вставки источник намеренно не отслеживается.

## 4. Repository API

Расширить `ConceptRepository`:

```dart
Future<List<MemoTemplate>> getMemoTemplates();
Future<void> saveMemoTemplate(MemoTemplate template);
Future<void> deleteMemoTemplate(String templateId);

Future<ShootMemo> getConceptMemo(String conceptId);
Stream<ShootMemo> watchConceptMemo(String conceptId);
Future<void> saveConceptMemo(String conceptId, ShootMemo memo);
Future<void> insertMemoTemplates(String conceptId, List<String> templateIds);

Future<List<ChecklistTemplate>> getChecklistTemplates();
Future<void> saveChecklistTemplate(ChecklistTemplate template);
Future<void> deleteChecklistTemplate(String templateId);

Future<List<ConceptChecklistItem>> getConceptChecklist(String conceptId);
Future<void> saveConceptChecklistItem(ConceptChecklistItem item);
Future<void> deleteConceptChecklistItem(String itemId);
Future<void> insertChecklistTemplates(
  String conceptId,
  List<String> templateIds,
);
```

Правила:

- Все операции Concept требуют существующий `conceptId`.
- `insertMemoTemplates` материализует заголовок и блоки в порядке переданных template IDs и атомарно сохраняет один новый документ.
- `insertChecklistTemplates` добавляет новые локальные items в конец текущего порядка, `isDone=false`; повтор одного template ID в одном вызове вставляется один раз.
- Изменение/удаление шаблона никогда не меняет Concept.
- Удаление Concept удаляет его документ и локальные checklist items.
- Старые `getShootMemo/watchShootMemo/saveShootMemo` остаются только как legacy/migration API либо удаляются после обновления всех call sites и тестов; новый UI их не вызывает.

## 5. Hive и storage

Зарезервировать IDs после 210:

- `211` — `MemoTemplate`;
- `212` — `ChecklistTemplate`;
- `213` — `ConceptChecklistItem`.

Добавить boxes:

- `memo_templates`;
- `memo_checklist_templates`;
- `concept_memo_checklist_items`.

Документы Concepts хранить в существующем typed box `shoot_memo` с ключом `concept:<conceptId>`. Legacy global memo остаётся под ключом `global` до успешной миграции.

Storage schema version повысить с `1` до `2`. Миграция идемпотентна и отмечается только после успешного завершения.

### 5.1. Managed media

`ManagedMediaOwner.shootMemo` сохраняется для wire compatibility. `ownerId` больше не ограничен только `global`:

- `global` — legacy;
- `template_<templateId>` — импорт, сделанный в заготовке;
- `concept_<conceptId>` — импорт, сделанный непосредственно в документе Concept.

Gallery image остаётся ссылкой на `Photo` и не копирует файл.

Memo-only media может безопасно разделяться несколькими документами после вставки заготовки. Файл и `ManagedMediaAsset` удаляются только когда ни legacy memo, ни template, ни Concept document больше не содержат его `sourceId`. Проверка ссылок выполняется по всем трём хранилищам перед удалением.

Удаление template/Concept сначала коммитит удаление владельца контента, затем планирует cleanup кандидатов. Ошибка cleanup не откатывает уже сохранённое пользовательское изменение и может быть повторена через существующий lifecycle/outbox подход.

## 6. Миграция v1 → v2

Если `shoot_memo['global']` содержит блоки:

1. Создать template с детерминированным ID `legacy-general-shoot-memo`, title `General shoot memo`, body равным legacy memo.
2. Для каждого существующего Concept без ключа `concept:<id>` записать отдельный `ShootMemo` с новыми block IDs и тем же содержимым/источниками изображений.
3. Не превращать старые `list` blocks в checklist items: сохранить их как обычные текстовые/list blocks документа.
4. Сохранить legacy `global` до конца миграции; после успешного marker его можно оставить для rollback compatibility, но новый UI его не читает.
5. Повторный запуск не создаёт дубли template, документов или блоков.

Fresh install создаёт пустые boxes и пустые библиотеки.

## 7. UX

### 7.1. Settings → Memo templates

Заменить текущий вход `Shoot memo` на `Memo templates`.

Экран содержит две группы:

- `Content templates` — список заготовок, создание, редактирование, удаление;
- `Checklist item templates` — список общих текстовых пунктов, создание, редактирование, удаление.

Редактор контентной заготовки:

- обязательное поле `Template name`;
- блоки `Paragraph`, `Gallery image`, `Import image`;
- reorder/remove и существующий `Bold`;
- `Save` недоступен при пустом названии;
- удаление подтверждается и объясняет, что Concepts не изменятся.

### 7.2. Concept memo editor

`ShootMemoReaderCard` принимает обязательный `conceptId` и читает только этот документ/checklist.

Редактор следует макету:

- subtitle `Changes apply only to this Concept`;
- `Memo content` — единый поток блоков;
- `Add from templates` открывает multi-select picker;
- `Add content` добавляет paragraph/gallery/import;
- `Preparation checklist` показывает `N of M ready`;
- checkbox toggle сохраняется сразу или вместе с явным Save последовательно и без потери;
- inline `New checklist item` + add;
- `Add checklist templates` открывает picker на checklist group;
- локальный item поддерживает edit/delete/reorder;
- опция `Save to templates` при создании локального item выключена по умолчанию.

В форме нового Concept memo-изменения держатся как draft до сохранения Concept. При `Save Concept` сначала сохраняется Concept, затем его memo/checklist; при ошибке memo сохранённый Concept остаётся доступен, показывается retryable error. `Cancel/Back` не создаёт Concept и не сохраняет memo draft.

### 7.3. Reader

Свёрнутое состояние: preview первого непустого текста и `N of M ready` при наличии checklist.

Раскрытое состояние:

- единый документ без карточек исходных templates;
- отдельный `Preparation checklist`;
- checklist можно отмечать без открытия редактора;
- пустое состояние `Add memo content`;
- действие `Edit`.

### 7.4. Template picker

- один экран с группами `Content templates` и `Checklist item templates` либо scoped picker для конкретной кнопки;
- draft multi-selection;
- `Cancel` ничего не меняет;
- primary action `Add N`;
- пустая библиотека предлагает перейти в Settings/create template;
- loading/error/retry states обязательны.

## 8. Shot list rename

Заменить пользовательские строки `To-do`/`Todo` для существующей фото-вкладки на `Shot list` во всех Concept screens, canvas, menus, accessibility labels и tests. Не менять `ConceptTabKey.todo`, storage keys и доменные классы.

## 9. Acceptance criteria

1. Два Concepts имеют разные документы и checklist states.
2. Изменение/удаление template не меняет ранее вставленный контент.
3. Несколько templates вставляются подряд и затем редактируются как единый документ.
4. Заголовок template после вставки является обычным bold paragraph.
5. Checklist templates создают локальные независимые unchecked items.
6. Новый локальный checkbox создаётся, редактируется, отмечается, переупорядочивается и удаляется.
7. Опциональное сохранение локального checkbox в библиотеку не связывает две копии.
8. Gallery image не дублирует Photo; memo-only image переживает удаление template, пока используется Concept.
9. Удаление последней ссылки очищает memo-only asset безопасно.
10. Миграция сохраняет текущую глобальную памятку во всех существующих Concepts и в `General shoot memo`.
11. Restart и backup/restore сохраняют templates, документы, изображения, checklist order/completion.
12. Отмена editor/picker не сохраняет draft и удаляет несохранённые imports.
13. Старый фото-`To-do` отображается как `Shot list`, его данные и поведение не меняются.
14. `flutter analyze` и целевые тесты проходят без новых warnings/errors.

## 10. Обязательные тесты

- domain invariants и materialization с новыми block IDs;
- in-memory repository independence/cascade/order/completion;
- Hive adapters/boxes/restart;
- migration v1→v2 и повторный запуск;
- shared managed-media retention и cleanup последней ссылки;
- Settings CRUD widget tests;
- Concept create draft/cancel/save;
- template picker cancel/insert order;
- editor local mutation не меняет template;
- checklist add/edit/toggle/delete/reorder/save-to-library;
- reader empty/content/checklist progress;
- `Shot list` copy regression.

