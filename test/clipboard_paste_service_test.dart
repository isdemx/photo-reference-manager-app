import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/services/clipboard_paste_service.dart';
import 'package:photographers_reference_app/src/services/drag_drop_import_service.dart';

class _FakeReader implements ClipboardPasteReader {
  const _FakeReader(this.payload);

  final ClipboardPastePayload payload;

  @override
  Future<ClipboardPastePayload> read() async => payload;
}

void main() {
  test('imports media before considering clipboard text', () async {
    final dispatcher = ClipboardPasteDispatcher(
      reader: _FakeReader(
        ClipboardPastePayload(
          media: <XFile>[
            XFile.fromData(Uint8List.fromList(<int>[1, 2]),
                name: 'clipboard-image.png'),
          ],
          text: 'Ignored because media takes precedence',
        ),
      ),
    );
    List<XFile>? imported;
    String? pastedText;

    final handled = await dispatcher.paste(
      hasEditableTextFocus: false,
      importMedia: (files) async => imported = files,
      importCanvasText: (text) async => pastedText = text,
    );

    expect(handled, isTrue);
    expect(imported, hasLength(1));
    expect(pastedText, isNull);
  });

  test('routes plain text only to the active canvas handler', () async {
    final dispatcher = ClipboardPasteDispatcher(
      reader: const _FakeReader(ClipboardPastePayload(text: 'Canvas note')),
    );
    String? pastedText;

    final handled = await dispatcher.paste(
      hasEditableTextFocus: false,
      importMedia: (_) async => fail('No media should be imported.'),
      importCanvasText: (text) async => pastedText = text,
    );

    expect(handled, isTrue);
    expect(pastedText, 'Canvas note');
  });

  test('does not read or route paste while text editing is focused', () async {
    final dispatcher = ClipboardPasteDispatcher(
      reader: const _FakeReader(ClipboardPastePayload(text: 'Native paste')),
    );

    final handled = await dispatcher.paste(
      hasEditableTextFocus: true,
      importMedia: (_) async => fail('Paste must stay native.'),
      importCanvasText: (_) async => fail('Paste must stay native.'),
    );

    expect(handled, isFalse);
  });

  test('preserves the logical filename of clipboard-backed image data', () {
    final file = XFile.fromData(
      Uint8List.fromList(<int>[1, 2]),
      name: 'clipboard-image.png',
      mimeType: 'image/png',
    );

    expect(importFileName(file), 'clipboard-import.png');
  });
}
