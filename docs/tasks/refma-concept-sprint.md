# Refma — план реализации Concept sprint

**Статус:** план для реализации утверждённого ТЗ; код ещё не начат. Нормативные требования — в [главном ТЗ](../specs/concept-camera-viewfinder.md).

Каждая задача заканчивается reviewable результатом и указанной проверкой. Порядок обязателен; параллелить можно только независимые задачи после закрытия их зависимостей.

| ID | Задача и результат | Зависит от | Проверка готовности |
| --- | --- | --- | --- |
| C01 | Inventory/migration design: зарезервировать Hive typeId/boxes, owner-aware managed-media layout, изменение bootstrap/backup contract. | — | Документ миграции, тест открытия старой базы без потери Photo/Folder/Collage. |
| C02 | Доменные модели/repositories: Concept, reference, tab, todo, canvas, memo; invariants и orphan policy. | C01 | Unit-тесты membership, идемпотентности, delete cascade, normalized frame. |
| C03 | Persistence/backup/restore: adapters, boxes, media manifest/cleanup и upgrade. | C01–C02 | Restart и backup/restore с cover-only/memo-only asset; deletion не удаляет shared source. |
| C04 | Concept CRUD/list/navigation: create/edit title/brief/notes/date/location, automatic/manual cover и fallback. | C02–C03 | Widget/integration CRUD, restart, cover source disappears. |
| C05 | Global Shoot memo: reader card, оба edit entry, limited block editor, Gallery/memo-only media. | C02–C03 | Изменение видно в двух Concepts; media lifecycle/backup test. |
| C06 | Reference gallery shell: content-first layout, sticky header/tabs, two-column masonry, viewer context/parity. | C04 | Widget test scrolling/sticky placement; tap opens current viewer behavior. |
| C07 | Tabs and To-do: All aggregate, named assignment/delete, active view state, Done/hide-show/completed count. | C02, C06 | Unit and widget matrix All/named/To-do; no original Photo deletion. |
| C08 | Move/Reframe: exclusive modes, drag tab auto-scroll/fallback, normalized frame editor and desktop alternatives. | C06–C07 | Gesture conflict tests, keyboard/menu fallback, source image unchanged. |
| C09 | Gallery `Add to…`: Concepts/Folders toggle, explicit tab/Unassigned, search, batch draft + atomic commit. | C02, C04 | Cancel mutation regression for current folder dialog; duplicate-reference and batch tests. |
| C10 | Tab canvas model and mobile canvas: independent instances, draw, snap, safe placement, explicit add/remove. | C02, C07 | Instance/reference separation tests; new refs do not move canvas; touch UX smoke. |
| C11 | macOS «Студия»: list/workspace/properties and mouse/keyboard canvas/reframe/move alternatives. | C05–C10 as applicable | Manual macOS scenario plus focus/shortcut checks; no camera entry. |
| C12 | Camera platform foundation: dependency spike, permissions/errors/lifecycle/orientation, real module capability/FOV calibration. | C04, C06 | Device matrix records supported ranges; denied/no-camera/interrupt tests. |
| C13 | Camera controls: film windows, lens strip/custom lenses, haptics/reduce-motion, Concept reference handoff. | C12 | Unit FOV/aspect math and physical-device visual validation. |
| C14 | Overlay/frozen state: modes/flip/visibility, shared transform, exactly one temporary clean still, Continue. | C12–C13 | Widget/integration state-machine tests; overlay never baked into preview save. |
| C15 | Save/export, integration and release validation: Refma metadata, phone export, storage/permissions, performance/a11y/privacy. | C03, C05, C07–C14 | End-to-end manual matrix, profile/release measurements, upgrade/backup regression and acceptance checklist. |

## Gates

* **Data gate:** C01–C03 must land with migration and restore tests before any UI writes the new storage.
* **Reference gate:** C04–C09 must pass the accepted All/named/To-do and Cancel semantics before Canvas or Camera uses Concept context.
* **Camera gate:** C12 capability evidence precedes visual polish; a simulator result is not FOV proof.
* **Release gate:** C15 runs the complete acceptance list in the main spec on release/profile devices; unresolved performance results block a claim of smoothness, not the collection of measurement evidence.
