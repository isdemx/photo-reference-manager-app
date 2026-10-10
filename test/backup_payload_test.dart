import 'dart:io';

import 'package:archive/archive.dart' as archive;
import 'package:archive/archive_io.dart' as archive_io;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photographers_reference_app/src/services/backup_payload.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

void main() {
  group('BackupPayload', () {
    late Directory root;
    late Directory documents;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('refma-backup-payload-');
      documents = Directory(p.join(root.path, 'documents'));
      await documents.create(recursive: true);
    });

    tearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('backup archive includes Gallery and managed media roots', () async {
      await _write(documents, 'photos/gallery.jpg', 'gallery');
      await _write(
        documents,
        'managed_media/v1/concept_cover/concept-1/cover.jpg',
        'cover',
      );
      await _write(documents, 'photos.hive', 'hive');

      final archiveFile = File(p.join(root.path, 'backup.zip'));
      await _writeBackupArchive(documents, archiveFile);

      final decoded = archive.ZipDecoder().decodeBytes(
        await archiveFile.readAsBytes(),
      );
      final names =
          decoded.where((entry) => entry.isFile).map((entry) => entry.name);
      expect(
        names,
        containsAll(<String>[
          'photos.hive',
          'photos/gallery.jpg',
          'managed_media/v1/concept_cover/concept-1/cover.jpg',
        ]),
      );
    });

    test('restore replaces both roots and old backups clear managed media',
        () async {
      await _write(documents, 'photos/current.jpg', 'current-gallery');
      await _write(
        documents,
        'managed_media/v1/shoot_memo/global/current.jpg',
        'current-managed',
      );
      final firstRestore = Directory(p.join(root.path, 'first-restore'));
      final fallback = Directory(p.join(root.path, 'fallback'));
      await _write(firstRestore, 'photos/restored.jpg', 'restored-gallery');
      await _write(
        firstRestore,
        'managed_media/v1/concept_cover/concept-1/restored.jpg',
        'restored-managed',
      );

      await BackupPayload.replaceTargetsWithPayload(
        restoreSource: firstRestore,
        documentsDirectory: documents,
        fallbackDirectory: fallback,
      );

      expect(await _read(documents, 'photos/restored.jpg'), 'restored-gallery');
      expect(
        await _read(
          documents,
          'managed_media/v1/concept_cover/concept-1/restored.jpg',
        ),
        'restored-managed',
      );
      expect(File(p.join(documents.path, 'photos/current.jpg')).existsSync(),
          isFalse);
      expect(
        File(
          p.join(
            documents.path,
            'managed_media/v1/shoot_memo/global/current.jpg',
          ),
        ).existsSync(),
        isFalse,
      );

      final oldRestore = Directory(p.join(root.path, 'old-restore'));
      await _write(oldRestore, 'photos/old-backup.jpg', 'old-gallery');
      await BackupPayload.replaceTargetsWithPayload(
        restoreSource: oldRestore,
        documentsDirectory: documents,
        fallbackDirectory: Directory(p.join(root.path, 'old-fallback')),
      );

      expect(await _read(documents, 'photos/old-backup.jpg'), 'old-gallery');
      expect(
        Directory(
          p.join(documents.path, ManagedMediaLayout.rootDirectoryName),
        ).existsSync(),
        isFalse,
      );
    });

    test('failed apply rolls back both Gallery and managed media', () async {
      await _write(documents, 'photos/current.jpg', 'current-gallery');
      await _write(
        documents,
        'managed_media/v1/concept_cover/concept-1/current.jpg',
        'current-managed',
      );
      final source = Directory(p.join(root.path, 'restore-source'));
      await _write(source, 'photos/new.jpg', 'new-gallery');
      await _write(
        source,
        'managed_media/v1/concept_cover/concept-1/new.jpg',
        'new-managed',
      );

      await expectLater(
        BackupPayload.replaceTargetsWithPayload(
          restoreSource: source,
          documentsDirectory: documents,
          fallbackDirectory: Directory(p.join(root.path, 'fallback')),
          beforeApply: () async => throw StateError('forced restore failure'),
        ),
        throwsStateError,
      );

      expect(await _read(documents, 'photos/current.jpg'), 'current-gallery');
      expect(
        await _read(
          documents,
          'managed_media/v1/concept_cover/concept-1/current.jpg',
        ),
        'current-managed',
      );
      expect(
          File(p.join(documents.path, 'photos/new.jpg')).existsSync(), isFalse);
    });

    test('malicious archive entries are rejected before extraction', () async {
      final destination = Directory(p.join(root.path, 'restore'));
      final archivePayload = archive.Archive()
        ..addFile(archive.ArchiveFile('../escape.hive', 1, <int>[1]))
        ..addFile(archive.ArchiveFile('photos\\..\\escape.jpg', 1, <int>[2]))
        ..addFile(archive.ArchiveFile('/absolute.hive', 1, <int>[3]))
        ..addFile(archive.ArchiveFile('unknown/payload.jpg', 1, <int>[4]));

      await expectLater(
        BackupPayload.extractArchive(archivePayload, destination),
        throwsFormatException,
      );
      expect(File(p.join(root.path, 'escape.hive')).existsSync(), isFalse);
      expect(destination.existsSync(), isFalse);
    });
  });
}

Future<File> _write(
    Directory root, String relativePath, String contents) async {
  final file = File(p.join(root.path, relativePath));
  await file.parent.create(recursive: true);
  await file.writeAsString(contents);
  return file;
}

Future<String> _read(Directory root, String relativePath) =>
    File(p.join(root.path, relativePath)).readAsString();

Future<void> _writeBackupArchive(Directory documents, File destination) async {
  final encoder = archive_io.ZipFileEncoder();
  encoder.create(destination.path, level: archive_io.ZipFileEncoder.store);
  try {
    final hiveFiles = documents
        .listSync(followLinks: false)
        .whereType<File>()
        .where((file) =>
            file.path.endsWith('.hive') || file.path.endsWith('.lock'));
    for (final file in hiveFiles) {
      await encoder.addFile(
          file, p.basename(file.path), archive_io.ZipFileEncoder.store);
    }
    final roots = BackupPayload.mediaRoots(documents);
    for (final file in await BackupPayload.listMediaFiles(documents)) {
      await encoder.addFile(
        file,
        BackupPayload.archiveEntryForMediaFile(file, roots),
        archive_io.ZipFileEncoder.store,
      );
    }
  } finally {
    await encoder.close();
  }
}
