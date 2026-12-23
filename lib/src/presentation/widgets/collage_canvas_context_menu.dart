import 'package:flutter/material.dart';
import 'package:photographers_reference_app/src/presentation/widgets/desktop_context_menu.dart';

abstract final class CollageCanvasContextMenu {
  static Future<void> show({
    required BuildContext context,
    required Offset globalPosition,
    required VoidCallback onAddImage,
  }) async {
    final choice = await DesktopContextMenu.show<String>(
      context: context,
      globalPosition: globalPosition,
      semanticLabel: 'Canvas actions',
      items: <PopupMenuEntry<String>>[
        DesktopContextMenu.item<String>(
          context: context,
          value: 'add-image',
          label: 'Add image',
        ),
      ],
    );
    if (choice == 'add-image' && context.mounted) onAddImage();
  }
}
