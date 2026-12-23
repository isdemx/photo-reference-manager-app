import 'package:flutter/material.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/presentation/widgets/desktop_context_menu.dart';

enum ConceptGalleryMenuCommand {
  view,
  tags,
  folder,
  addToTab,
  moveToTab,
  removeFromCurrentTab,
  share,
  removeFromConcept,
}

class ConceptGalleryMenuResult {
  const ConceptGalleryMenuResult(this.command, {this.destinationKey});

  final ConceptGalleryMenuCommand command;
  final String? destinationKey;
}

class ConceptGalleryDestination {
  const ConceptGalleryDestination({required this.key, required this.label});

  final String key;
  final String label;
}

/// Presentation-only menu helpers. Membership semantics stay in
/// [ConceptRepository]; this class only turns ordered tabs into menu choices.
abstract final class ConceptGalleryContextMenu {
  static List<ConceptGalleryDestination> destinations(List<ConceptTab> tabs) {
    final ordered = List<ConceptTab>.of(tabs)
      ..sort((a, b) => a.order.compareTo(b.order));
    return <ConceptGalleryDestination>[
      const ConceptGalleryDestination(key: ConceptTabKey.all, label: 'All'),
      const ConceptGalleryDestination(
        key: ConceptTabKey.todo,
        label: 'Shot list',
      ),
      for (final tab in ordered)
        ConceptGalleryDestination(
          key: ConceptTabKey.named(tab.id),
          label: tab.name,
        ),
    ];
  }

  static Future<ConceptGalleryMenuResult?> showReferenceActions({
    required BuildContext context,
    required Offset globalPosition,
    required List<ConceptTab> tabs,
    required String currentTabKey,
    required bool hasPhotos,
  }) {
    final currentTabLabel = destinations(tabs)
        .where((destination) => destination.key == currentTabKey)
        .map((destination) => destination.label)
        .firstOrNull;
    List<DesktopContextMenuEntry<ConceptGalleryMenuResult>> destinationsFor(
      ConceptGalleryMenuCommand command,
    ) =>
        <DesktopContextMenuEntry<ConceptGalleryMenuResult>>[
          for (final destination in destinations(tabs))
            DesktopContextMenuEntry<ConceptGalleryMenuResult>.item(
              value: ConceptGalleryMenuResult(
                command,
                destinationKey: destination.key,
              ),
              label: destination.label,
              enabled: destination.key != currentTabKey,
            ),
        ];

    return DesktopContextMenu.showHierarchical<ConceptGalleryMenuResult>(
      context: context,
      globalPosition: globalPosition,
      semanticLabel: 'Concept photo actions',
      entries: <DesktopContextMenuEntry<ConceptGalleryMenuResult>>[
        DesktopContextMenuEntry<ConceptGalleryMenuResult>.item(
          label: 'View fullscreen',
          value: const ConceptGalleryMenuResult(
            ConceptGalleryMenuCommand.view,
          ),
          enabled: hasPhotos,
        ),
        const DesktopContextMenuEntry<ConceptGalleryMenuResult>.divider(),
        DesktopContextMenuEntry<ConceptGalleryMenuResult>.item(
          label: 'Add / remove tags',
          value: const ConceptGalleryMenuResult(
            ConceptGalleryMenuCommand.tags,
          ),
          enabled: hasPhotos,
        ),
        DesktopContextMenuEntry<ConceptGalleryMenuResult>.item(
          label: 'Add to folder',
          value: const ConceptGalleryMenuResult(
            ConceptGalleryMenuCommand.folder,
          ),
          enabled: hasPhotos,
        ),
        DesktopContextMenuEntry<ConceptGalleryMenuResult>.submenu(
          label: 'Add to tab',
          children: destinationsFor(ConceptGalleryMenuCommand.addToTab),
        ),
        DesktopContextMenuEntry<ConceptGalleryMenuResult>.submenu(
          label: 'Move to tab',
          children: destinationsFor(ConceptGalleryMenuCommand.moveToTab),
        ),
        if (currentTabKey != ConceptTabKey.all)
          DesktopContextMenuEntry<ConceptGalleryMenuResult>.item(
            label: 'Remove from ${currentTabLabel ?? 'this tab'}',
            value: const ConceptGalleryMenuResult(
              ConceptGalleryMenuCommand.removeFromCurrentTab,
            ),
            destructive: true,
          ),
        const DesktopContextMenuEntry<ConceptGalleryMenuResult>.divider(),
        DesktopContextMenuEntry<ConceptGalleryMenuResult>.item(
          label: 'Share',
          value: const ConceptGalleryMenuResult(
            ConceptGalleryMenuCommand.share,
          ),
          enabled: hasPhotos,
        ),
        const DesktopContextMenuEntry<ConceptGalleryMenuResult>.item(
          label: 'Remove from Concept',
          value: ConceptGalleryMenuResult(
            ConceptGalleryMenuCommand.removeFromConcept,
          ),
          destructive: true,
        ),
      ],
    );
  }

  static Future<void> showEmptyGalleryMenu({
    required BuildContext context,
    required Offset globalPosition,
    required VoidCallback onAddPhotos,
  }) async {
    final choice = await DesktopContextMenu.show<String>(
      context: context,
      globalPosition: globalPosition,
      semanticLabel: 'Gallery actions',
      items: <PopupMenuEntry<String>>[
        DesktopContextMenu.item<String>(
          context: context,
          value: 'add-photos',
          label: 'Add photos',
        ),
      ],
    );
    if (choice == 'add-photos' && context.mounted) onAddPhotos();
  }
}
