# Concept Gallery: context actions

## Goal

Desktop users can organize one photo, a selected group, or a series without
entering a separate mode. The context menu distinguishes additive membership
from an actual move and exposes the existing photo import flow on empty space.

## UX

- Secondary click on a photo or series uses the clicked item when it is not
  selected, and the complete current selection when it is selected.
- The menu contains `Add to >` and `Move to >`. Their destination menu lists
  `All`, `Shot list`, then every named Concept tab in its persisted order.
- The current destination remains visible but is disabled when the operation
  would be a no-op.
- `Add to` is idempotent. It keeps every current membership and adds the
  references to the destination, at the end of that destination's order.
- `Move to` adds the references to the destination and removes them from the
  currently visible scope. Moving from `All` never deletes the Concept
  references: `All` is the permanent aggregate scope. Moving to `All` removes
  named-tab membership; moving from `Shot list` removes the Shot-list relation.
- A series is treated as the ordered references represented by the card. Batch
  order follows the current visible scope and duplicate IDs are discarded.
- Secondary click on gallery whitespace opens a menu with exactly one enabled
  item, `Add photos`. It launches the existing Concept photo picker/import
  flow and imports into the active tab using existing repository actions.

## Semantics and persistence

- `All` is virtual: every Concept reference belongs to it and Add-to-All is an
  idempotent no-op.
- `Shot list` is an independent relation and may coexist with any named-tab
  memberships.
- Named tabs support additive membership. The repository owns membership,
  de-duplication, target ordering, and source removal; widgets never reproduce
  those rules.
- Existing single-`tabId` records are read as one named membership and are
  upgraded without losing their order.
- The actions mutate Concept links only; source Photo records are unchanged.

## Acceptance criteria

1. Right-clicking a card exposes `Add to` and `Move to` destination menus with
   all system and named tabs.
2. Add from named tab A to named tab B leaves the references visible in both;
   repeating Add creates no duplicate and does not reorder unrelated items.
3. Move from A to B removes only A membership and appends once to B.
4. Add/Move work on a single card, the active multi-selection, and a series,
   preserving visible order.
5. Shot-list Add is idempotent; Move out of Shot list removes its relations.
6. Context-clicking whitespace shows only `Add photos`; activating it opens
   the existing picker and imported references land in the active scope.
7. Existing Concept data and orders survive reload; source photos are never
   changed by these commands.
8. Widget tests cover menu contents, single/batch behavior, whitespace import,
   and repository tests cover additive vs moving persistence semantics.
