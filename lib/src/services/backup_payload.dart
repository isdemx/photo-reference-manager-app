import 'dart:io';

import 'package:archive/archive.dart' as archive;
import 'package:path/path.dart' as p;
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

/// The filesystem payload that a Refma backup is allowed to read or restore.
///
/// Keeping this contract outside the UI-facing [BackupService] makes restore
/// validation testable and prevents zip entries from writing arbitrary paths.
abstract final class BackupPayload {
  static const String photosDirectoryName = 'photos';

  static List<Directory> mediaRoots(Directory documentsDirectory) =>
      <Directory>[
        Directory(p.join(documentsDirectory.path, photosDirectoryName)),
        Directory(
          p.join(
            documentsDirectory.path,
            ManagedMediaLayout.rootDirectoryName,
          ),
        ),
      ];

  static Future<List<File>> listMediaFiles(Directory documentsDirectory) async {
    final files = <File>[];
    for (final root in mediaRoots(documentsDirectory)) {
      if (await root.exists()) {
        files.addAll(root
            .listSync(recursive: true, followLinks: false)
            .whereType<File>());
      }
    }
    return files;
  }

  /// Returns the archive-relative name for a file under an allowed media root.
  static String archiveEntryForMediaFile(
    File file,
    List<Directory> roots,
  ) {
    final containingRoot = roots.firstWhere(
      (root) => p.isWithin(root.absolute.path, file.absolute.path),
      orElse: () => throw ArgumentError.value(
        file.path,
        'file',
        'File is outside managed backup roots',
      ),
    );
    final relative = p.relative(file.path, from: containingRoot.path);
    return p.posix.join(
      p.basename(containingRoot.path),
      relative.split(p.separator).join('/'),
    );
  }

  /// Normalizes archive separators without resolving dot segments. Dot and
  /// parent segments are rejected by [isAllowedArchiveEntry].
  static String normalizeArchiveEntryName(String value) =>
      value.replaceAll('\\', '/');

  /// Accepts only the payload format emitted by Refma backups:
  /// root-level Hive/lock files and files/directories below the two managed
  /// media roots. Rejecting unknown entries protects both restore and its
  /// fallback snapshot from archive path traversal.
  static bool isAllowedArchiveEntry(
    String archiveEntryName, {
    required bool isFile,
  }) {
    final normalized = normalizeArchiveEntryName(archiveEntryName);
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        p.posix.isAbsolute(normalized) ||
        _looksLikeWindowsAbsolutePath(normalized)) {
      return false;
    }

    final segments = normalized.split('/');
    if (segments.any((segment) =>
        segment.isEmpty ||
        segment == '.' ||
        segment == '..' ||
        segment.contains(':'))) {
      return false;
    }

    if (segments.length == 1) {
      if (!isFile) {
        return segments.single == photosDirectoryName ||
            segments.single == ManagedMediaLayout.rootDirectoryName;
      }
      return segments.single.endsWith('.hive') ||
          segments.single.endsWith('.lock');
    }

    return segments.first == photosDirectoryName ||
        segments.first == ManagedMediaLayout.rootDirectoryName;
  }

  /// Extracts only validated entries and checks the normalized output path is
  /// still contained by [destination]. This second check protects against
  /// platform-specific path behaviour in addition to entry validation.
  static Future<void> extractArchive(
    archive.Archive zip,
    Directory destination, {
    void Function()? onFileWritten,
  }) async {
    final destinationPath = destination.absolute.path;
    for (final entry in zip) {
      if (!entry.isFile && !entry.isDirectory) {
        throw FormatException('Unsupported archive entry type: ${entry.name}');
      }

      final normalizedName = normalizeArchiveEntryName(entry.name);
      if (!isAllowedArchiveEntry(
        normalizedName,
        isFile: entry.isFile,
      )) {
        throw FormatException('Unsafe backup archive entry: ${entry.name}');
      }

      final outputPath = p.normalize(p.join(destinationPath, normalizedName));
      if (!p.isWithin(destinationPath, outputPath)) {
        throw FormatException(
            'Backup archive entry escapes destination: ${entry.name}');
      }

      if (entry.isFile) {
        final outputFile = File(outputPath);
        await outputFile.create(recursive: true);
        await outputFile.writeAsBytes(entry.content as List<int>, flush: true);
        onFileWritten?.call();
      } else {
        await Directory(outputPath).create(recursive: true);
      }
    }
  }

  static Future<void> deleteExistingTargets(
      Directory documentsDirectory) async {
    if (!await documentsDirectory.exists()) return;
    final entries = documentsDirectory.listSync(followLinks: false);
    for (final entry in entries) {
      if (entry is File) {
        final name = p.basename(entry.path);
        if (name.endsWith('.hive') || name.endsWith('.lock')) {
          await entry.delete();
        }
      } else if (entry is Directory &&
          _isManagedRootName(p.basename(entry.path))) {
        await entry.delete(recursive: true);
      }
    }
  }

  static Future<void> copyRestorePayload(
    Directory from,
    Directory documentsDirectory, {
    void Function()? onFileCopied,
  }) async {
    if (!await from.exists()) return;
    final entries = from.listSync(followLinks: false);
    for (final entry in entries) {
      if (entry is File) {
        final name = p.basename(entry.path);
        if (name.endsWith('.hive') || name.endsWith('.lock')) {
          await entry.copy(p.join(documentsDirectory.path, name));
          onFileCopied?.call();
        }
      } else if (entry is Directory &&
          _isManagedRootName(p.basename(entry.path))) {
        await _copyDirectory(
          entry,
          Directory(p.join(documentsDirectory.path, p.basename(entry.path))),
          onFileCopied: (_) => onFileCopied?.call(),
        );
      }
    }
  }

  static Future<void> snapshotExistingTargets(
    Directory documentsDirectory,
    Directory fallbackDirectory, {
    void Function()? onFileCopied,
  }) =>
      copyRestorePayload(
        documentsDirectory,
        fallbackDirectory,
        onFileCopied: onFileCopied,
      );

  /// Replaces the backup-managed payload as one recoverable snapshot.
  ///
  /// If applying [restoreSource] fails after deletion has begun, the fallback
  /// made immediately before it is restored. [beforeApply] exists to make the
  /// failure boundary testable; production leaves it null.
  static Future<void> replaceTargetsWithPayload({
    required Directory restoreSource,
    required Directory documentsDirectory,
    required Directory fallbackDirectory,
    void Function()? onSnapshotFileCopied,
    void Function()? onRestoreFileCopied,
    Future<void> Function()? beforeApply,
  }) async {
    await snapshotExistingTargets(
      documentsDirectory,
      fallbackDirectory,
      onFileCopied: onSnapshotFileCopied,
    );
    try {
      await deleteExistingTargets(documentsDirectory);
      await beforeApply?.call();
      await copyRestorePayload(
        restoreSource,
        documentsDirectory,
        onFileCopied: onRestoreFileCopied,
      );
    } catch (_) {
      await deleteExistingTargets(documentsDirectory);
      await copyRestorePayload(fallbackDirectory, documentsDirectory);
      rethrow;
    }
  }

  static int countFiles(Directory directory) {
    if (!directory.existsSync()) return 0;
    var count = 0;
    for (final entry
        in directory.listSync(recursive: true, followLinks: false)) {
      if (entry is! File) continue;
      final relative = p.relative(entry.path, from: directory.path);
      if (isAllowedArchiveEntry(relative, isFile: true)) count += 1;
    }
    return count;
  }

  static bool _isManagedRootName(String value) =>
      value == photosDirectoryName ||
      value == ManagedMediaLayout.rootDirectoryName;

  static bool _looksLikeWindowsAbsolutePath(String value) =>
      value.length >= 3 && RegExp(r'^[A-Za-z]:/').hasMatch(value);

  static Future<void> _copyDirectory(
    Directory from,
    Directory to, {
    void Function(String relativePath)? onFileCopied,
  }) async {
    await for (final entity in from.list(recursive: true, followLinks: false)) {
      final relative = p.relative(entity.path, from: from.path);
      final destination = p.join(to.path, relative);
      if (entity is File) {
        final target = File(destination);
        await target.parent.create(recursive: true);
        await entity.copy(target.path);
        onFileCopied?.call(relative);
      } else if (entity is Directory) {
        await Directory(destination).create(recursive: true);
      }
    }
  }
}
