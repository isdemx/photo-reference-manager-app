import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:photographers_reference_app/src/services/clipboard_paste_service.dart';
import 'package:photographers_reference_app/src/services/drag_drop_import_service.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

/// Handles desktop paste outside of active editable controls.
///
/// Media is deliberately handed to [DragDropImportService], so clipboard and
/// desktop drag/drop share validation, durable storage, library refresh, and
/// active Concept/Collage destination semantics.
class GlobalClipboardPasteHandler extends StatefulWidget {
  const GlobalClipboardPasteHandler({
    super.key,
    required this.child,
    this.reader,
  });

  final Widget child;
  final ClipboardPasteReader? reader;

  @override
  State<GlobalClipboardPasteHandler> createState() =>
      _GlobalClipboardPasteHandlerState();
}

class _GlobalClipboardPasteHandlerState
    extends State<GlobalClipboardPasteHandler> {
  late ClipboardPasteDispatcher _dispatcher;

  @override
  void initState() {
    super.initState();
    _dispatcher = ClipboardPasteDispatcher(
      reader: widget.reader ?? const SystemClipboardPasteReader(),
    );
    if (isDesktopPlatform) {
      HardwareKeyboard.instance.addHandler(_handleKeyEvent);
    }
  }

  @override
  void didUpdateWidget(covariant GlobalClipboardPasteHandler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reader != widget.reader) {
      _dispatcher = ClipboardPasteDispatcher(
        reader: widget.reader ?? const SystemClipboardPasteReader(),
      );
    }
  }

  void _paste() {
    if (!isDesktopPlatform) return;
    unawaited(
      _dispatcher.paste(
        hasEditableTextFocus: _hasEditableTextFocus(),
        importMedia: (files) async {
          if (!mounted) return;
          context.read<DragDropImportService>().importFiles(
                files: files,
                context: context,
              );
        },
        importCanvasText: (text) async {
          if (!mounted) return;
          await context.read<DragDropImportService>().pasteText(text);
        },
      ),
    );
  }

  /// A canvas owns the primary focus while it is being edited. Registering at
  /// the [HardwareKeyboard] level makes paste truly application-wide instead
  /// of depending on whether a descendant [Focus] decides to bubble the key.
  /// Returning true also prevents macOS from playing its "unhandled shortcut"
  /// sound after a supported paste.
  bool _handleKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyV ||
        _hasEditableTextFocus()) {
      return false;
    }

    final keyboard = HardwareKeyboard.instance;
    final isPasteShortcut = isMacOSDesktopPlatform
        ? keyboard.isMetaPressed
        : keyboard.isControlPressed;
    if (!isPasteShortcut) return false;

    _paste();
    return true;
  }

  bool _hasEditableTextFocus() {
    final focusedContext = FocusManager.instance.primaryFocus?.context;
    return focusedContext?.findAncestorWidgetOfExactType<EditableText>() !=
        null;
  }

  @override
  void dispose() {
    if (isDesktopPlatform) {
      HardwareKeyboard.instance.removeHandler(_handleKeyEvent);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
