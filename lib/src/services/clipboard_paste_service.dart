import 'dart:async';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:super_clipboard/super_clipboard.dart';

/// The clipboard payload Refma understands outside of text editors.
class ClipboardPastePayload {
  const ClipboardPastePayload({
    this.media = const <XFile>[],
    this.text,
  });

  final List<XFile> media;
  final String? text;
}

abstract class ClipboardPasteReader {
  Future<ClipboardPastePayload> read();
}

/// Reads the native clipboard without exposing plugin details to widgets.
///
/// Images are normalised by `super_clipboard` to PNG. File URI clipboard
/// entries retain their original extension and are subsequently validated by
/// [DragDropImportService]'s normal import path.
class SystemClipboardPasteReader implements ClipboardPasteReader {
  const SystemClipboardPasteReader();

  @override
  Future<ClipboardPastePayload> read() async {
    final clipboard = SystemClipboard.instance;
    if (clipboard == null) return const ClipboardPastePayload();

    final reader = await clipboard.read();
    final media = <XFile>[];
    String? text;

    for (final item in reader.items) {
      if (item.canProvide(Formats.png)) {
        final bytes = await _readFile(item, Formats.png);
        if (bytes != null && bytes.isNotEmpty) {
          final suggestedName = await item.getSuggestedName();
          media.add(
            XFile.fromData(
              bytes,
              name: _imageName(suggestedName),
              mimeType: 'image/png',
            ),
          );
          continue;
        }
      }

      if (item.canProvide(Formats.fileUri)) {
        final uri = await item.readValue(Formats.fileUri);
        if (uri != null && uri.isScheme('file')) {
          media.add(XFile(uri.toFilePath()));
          continue;
        }
      }

      if (text == null && item.canProvide(Formats.plainText)) {
        text = await item.readValue(Formats.plainText);
      }
    }

    return ClipboardPastePayload(media: media, text: text);
  }

  Future<Uint8List?> _readFile(
    ClipboardDataReader item,
    FileFormat format,
  ) {
    final completer = Completer<Uint8List?>();
    item.getFile(
      format,
      (file) async {
        try {
          if (!completer.isCompleted) {
            completer.complete(await file.readAll());
          }
        } catch (_) {
          if (!completer.isCompleted) completer.complete(null);
        }
      },
      onError: (_) {
        if (!completer.isCompleted) completer.complete(null);
      },
    );
    return completer.future;
  }

  String _imageName(String? suggestedName) {
    if (suggestedName == null || suggestedName.trim().isEmpty) {
      return 'clipboard-image.png';
    }
    return suggestedName.toLowerCase().endsWith('.png')
        ? suggestedName
        : '$suggestedName.png';
  }
}

/// Small, platform-free dispatcher that keeps paste routing testable.
class ClipboardPasteDispatcher {
  ClipboardPasteDispatcher({required ClipboardPasteReader reader})
      : _reader = reader;

  final ClipboardPasteReader _reader;

  Future<bool> paste({
    required bool hasEditableTextFocus,
    required Future<void> Function(List<XFile> files) importMedia,
    required Future<void> Function(String text) importCanvasText,
  }) async {
    if (hasEditableTextFocus) return false;
    final payload = await _reader.read();
    if (payload.media.isNotEmpty) {
      await importMedia(payload.media);
      return true;
    }
    final text = payload.text;
    if (text != null && text.trim().isNotEmpty) {
      await importCanvasText(text);
      return true;
    }
    return false;
  }
}
