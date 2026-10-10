import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';
import 'package:uuid/uuid.dart';

/// The shared, intentionally compact reading surface shown inside every
/// Concept. It does not own data: [ShootMemo] is global and streams updates
/// from the repository so open Concept screens stay in sync.
class ShootMemoReaderCard extends StatefulWidget {
  const ShootMemoReaderCard({super.key, this.repository});

  final ConceptRepository? repository;

  @override
  State<ShootMemoReaderCard> createState() => _ShootMemoReaderCardState();
}

/// A compact Settings entry that opens the exact same editor as a Concept.
/// Keeping this separate makes the secondary access path available on mobile
/// and macOS without putting a permanent control in a Concept header.
class ShootMemoSettingsEntry extends StatelessWidget {
  const ShootMemoSettingsEntry({
    super.key,
    this.repository,
    this.textColor,
    this.subtleColor,
  });

  final ConceptRepository? repository;
  final Color? textColor;
  final Color? subtleColor;

  @override
  Widget build(BuildContext context) {
    final resolvedRepository = repository ?? context.read<ConceptRepository>();
    final primary = textColor ?? Theme.of(context).colorScheme.onSurface;
    final secondary =
        subtleColor ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return ListTile(
      key: const Key('settings-shoot-memo'),
      leading: Icon(Icons.sticky_note_2_outlined, color: secondary),
      title: Text(
        'Shoot memo',
        style: TextStyle(
          color: primary,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        'Reusable notes and reference images for every Concept',
        style: TextStyle(
          color: secondary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ShootMemoEditorScreen(repository: resolvedRepository),
        ),
      ),
    );
  }
}

class _ShootMemoReaderCardState extends State<ShootMemoReaderCard> {
  late ConceptRepository _repository;
  bool _expanded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository = widget.repository ?? context.read<ConceptRepository>();
  }

  Future<void> _openEditor() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ShootMemoEditorScreen(repository: _repository),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return StreamBuilder<ShootMemo>(
      stream: _repository.watchShootMemo(),
      builder: (context, snapshot) {
        final memo = snapshot.data ?? ShootMemo(blocks: const []);
        final summary = _summaryFor(memo);
        return Container(
          key: const Key('shoot-memo-card'),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            children: [
              InkWell(
                key: const Key('toggle-shoot-memo'),
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(14),
                  bottom: Radius.circular(_expanded ? 0 : 14),
                ),
                onTap: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                  child: Row(
                    children: [
                      Icon(Icons.sticky_note_2_outlined,
                          color: colors.subtle, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Shoot memo',
                                style: TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(height: 2),
                            Text(
                              summary,
                              maxLines: _expanded ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.subtle,
                                fontSize: 13,
                                height: 1.25,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(_expanded ? Icons.expand_less : Icons.expand_more,
                          color: colors.subtle),
                    ],
                  ),
                ),
              ),
              if (_expanded) ...[
                Divider(height: 1, color: colors.border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (memo.blocks.isEmpty)
                        Text(
                          'Add a reusable note for every shoot.',
                          style: TextStyle(color: colors.subtle),
                        )
                      else
                        for (final block in memo.blocks)
                          _MemoReadBlock(block: block, repository: _repository),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          key: const Key('edit-shoot-memo'),
                          onPressed: _openEditor,
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          label: const Text('Edit'),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MemoReadBlock extends StatelessWidget {
  const _MemoReadBlock({required this.block, required this.repository});

  final ShootMemoBlock block;
  final ConceptRepository repository;

  @override
  Widget build(BuildContext context) {
    if (block.type == ShootMemoBlockType.image) {
      return _MemoImageReadBlock(
          source: block.imageSource!, repository: repository);
    }
    final text =
        block.type == ShootMemoBlockType.list ? '• ${block.text}' : block.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontWeight: block.bold ? FontWeight.w700 : FontWeight.w400,
          height: 1.35,
        ),
      ),
    );
  }
}

class _MemoImageReadBlock extends StatelessWidget {
  const _MemoImageReadBlock({required this.source, required this.repository});

  final MemoImageSource source;
  final ConceptRepository repository;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _memoImagePath(context, source, repository),
      builder: (context, snapshot) {
        final path = snapshot.data;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: path == null
                ? Container(
                    height: 88,
                    color: context.appThemeColors.surfaceAlt,
                    alignment: Alignment.center,
                    child: const Text('Image unavailable'),
                  )
                : Image.file(
                    File(path),
                    height: 132,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      height: 88,
                      color: context.appThemeColors.surfaceAlt,
                      alignment: Alignment.center,
                      child: const Text('Image unavailable'),
                    ),
                  ),
          ),
        );
      },
    );
  }
}

/// The one editor used from an expanded Concept card and Settings > Shoot memo.
/// It is deliberately a limited block editor rather than a document editor.
class ShootMemoEditorScreen extends StatefulWidget {
  const ShootMemoEditorScreen({
    super.key,
    this.repository,
    this.pickMemoFile,
    this.importMemoFile,
  });

  final ConceptRepository? repository;
  final Future<String?> Function()? pickMemoFile;
  final Future<ManagedMediaAsset> Function({
    required String sourcePath,
    required ConceptRepository repository,
  })? importMemoFile;

  @override
  State<ShootMemoEditorScreen> createState() => _ShootMemoEditorScreenState();
}

class _ShootMemoEditorScreenState extends State<ShootMemoEditorScreen> {
  late ConceptRepository _repository;
  final List<_EditableMemoBlock> _blocks = <_EditableMemoBlock>[];
  final Set<String> _pendingAssetIds = <String>{};
  bool _loading = true;
  bool _saving = false;
  bool _saved = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository = widget.repository ?? context.read<ConceptRepository>();
    if (_loading) _load();
  }

  Future<void> _load() async {
    try {
      final memo = await _repository.getShootMemo();
      if (!mounted) return;
      setState(() {
        _blocks
          ..clear()
          ..addAll(memo.blocks.map(_EditableMemoBlock.fromBlock));
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    if (!_saved) {
      for (final assetId in List<String>.of(_pendingAssetIds)) {
        _repository.deleteManagedMediaAsset(assetId);
      }
    }
    for (final block in _blocks) {
      block.dispose();
    }
    super.dispose();
  }

  void _addTextBlock(ShootMemoBlockType type) {
    setState(() => _blocks.add(_EditableMemoBlock.text(type: type)));
  }

  Future<void> _addGalleryPhoto() async {
    final photo = await _chooseMemoPhoto(context, _photosFromContext(context));
    if (photo == null || !mounted) return;
    setState(() {
      _blocks.add(_EditableMemoBlock.image(MemoImageSource(
        type: MemoImageSourceType.photo,
        sourceId: photo.id,
      )));
    });
  }

  Future<void> _importPhoneImage() async {
    final sourcePath =
        await (widget.pickMemoFile?.call() ?? _pickOneImagePath());
    if (sourcePath == null || !mounted) return;
    try {
      final asset = await (widget.importMemoFile?.call(
            sourcePath: sourcePath,
            repository: _repository,
          ) ??
          ShootMemoMediaImporter.importFile(
            sourcePath: sourcePath,
            repository: _repository,
          ));
      if (!mounted) {
        await _repository.deleteManagedMediaAsset(asset.id);
        return;
      }
      setState(() {
        _pendingAssetIds.add(asset.id);
        _blocks.add(_EditableMemoBlock.image(MemoImageSource(
          type: MemoImageSourceType.managedMedia,
          sourceId: asset.id,
        )));
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not import this image.')),
        );
      }
    }
  }

  Future<String?> _pickOneImagePath() async {
    if (isMobilePlatform) {
      return (await ImagePicker().pickImage(source: ImageSource.gallery))?.path;
    }
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: _safeImageExtensions.toList(),
    );
    return result?.files.singleOrNull?.path;
  }

  Future<void> _removeBlock(int index) async {
    final removed = _blocks.removeAt(index);
    removed.dispose();
    setState(() {});
    final source = removed.source;
    if (source?.type == MemoImageSourceType.managedMedia &&
        _pendingAssetIds.contains(source!.sourceId)) {
      await _deletePendingAsset(source.sourceId);
    }
  }

  /// Phone imports are created before the editor is saved. A removed pending
  /// block must therefore clean its owner record and managed file right away;
  /// waiting for [saveShootMemo] would leave a file with no durable owner.
  Future<void> _deletePendingAsset(String assetId) async {
    try {
      await _repository.deleteManagedMediaAsset(assetId);
      _pendingAssetIds.remove(assetId);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not remove this image yet.')),
        );
      }
      rethrow;
    }
  }

  Future<void> _removeUnreferencedPendingAssets(ShootMemo memo) async {
    final referenced = memo.blocks
        .map((block) => block.imageSource)
        .whereType<MemoImageSource>()
        .where((source) => source.type == MemoImageSourceType.managedMedia)
        .map((source) => source.sourceId)
        .toSet();
    for (final assetId in List<String>.of(_pendingAssetIds)) {
      if (!referenced.contains(assetId)) {
        await _deletePendingAsset(assetId);
      }
    }
  }

  void _moveBlock(int index, int delta) {
    final next = index + delta;
    if (next < 0 || next >= _blocks.length) return;
    final item = _blocks.removeAt(index);
    _blocks.insert(next, item);
    setState(() {});
  }

  Future<void> _save() async {
    final memo = ShootMemo(
      blocks: _blocks
          .where((block) =>
              block.isImage || block.controller.text.trim().isNotEmpty)
          .map((block) => block.toDomain())
          .toList(),
    );
    setState(() => _saving = true);
    try {
      await _removeUnreferencedPendingAssets(memo);
      await _repository.saveShootMemo(memo);
      _pendingAssetIds.clear();
      _saved = true;
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the shoot memo.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Shoot memo'),
        actions: [
          TextButton(
            key: const Key('save-shoot-memo'),
            onPressed: _loading || _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                Text(
                  'Reusable guidance for every Concept.',
                  style: TextStyle(color: context.appThemeColors.subtle),
                ),
                const SizedBox(height: 14),
                for (var i = 0; i < _blocks.length; i++)
                  _MemoEditorBlock(
                    key: ValueKey(_blocks[i].id),
                    block: _blocks[i],
                    canMoveUp: i > 0,
                    canMoveDown: i < _blocks.length - 1,
                    onMoveUp: () => _moveBlock(i, -1),
                    onMoveDown: () => _moveBlock(i, 1),
                    onRemove: () {
                      _removeBlock(i);
                    },
                    onChanged: () => setState(() {}),
                  ),
                const SizedBox(height: 8),
                _MemoAddActions(
                  onParagraph: () =>
                      _addTextBlock(ShootMemoBlockType.paragraph),
                  onList: () => _addTextBlock(ShootMemoBlockType.list),
                  onGallery: _addGalleryPhoto,
                  onPhone: _importPhoneImage,
                ),
              ],
            ),
    );
  }
}

class _MemoAddActions extends StatelessWidget {
  const _MemoAddActions({
    required this.onParagraph,
    required this.onList,
    required this.onGallery,
    required this.onPhone,
  });

  final VoidCallback onParagraph;
  final VoidCallback onList;
  final VoidCallback onGallery;
  final VoidCallback onPhone;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          key: const Key('memo-add-paragraph'),
          onPressed: onParagraph,
          icon: const Icon(Icons.notes, size: 18),
          label: const Text('Paragraph'),
        ),
        OutlinedButton.icon(
          key: const Key('memo-add-list'),
          onPressed: onList,
          icon: const Icon(Icons.format_list_bulleted, size: 18),
          label: const Text('List'),
        ),
        OutlinedButton.icon(
          key: const Key('memo-add-gallery-image'),
          onPressed: onGallery,
          icon: const Icon(Icons.photo_library_outlined, size: 18),
          label: const Text('Gallery image'),
        ),
        OutlinedButton.icon(
          key: const Key('memo-import-phone-image'),
          onPressed: onPhone,
          icon: const Icon(Icons.phone_android_outlined, size: 18),
          label: const Text('Import image'),
        ),
      ],
    );
  }
}

class _MemoEditorBlock extends StatelessWidget {
  const _MemoEditorBlock({
    super.key,
    required this.block,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
    required this.onChanged,
  });

  final _EditableMemoBlock block;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onRemove;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(12),
        color: colors.surface,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (block.isImage)
            const Padding(
              padding: EdgeInsets.only(top: 10, right: 6),
              child: Icon(Icons.image_outlined),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 6),
              child: Icon(block.type == ShootMemoBlockType.list
                  ? Icons.format_list_bulleted
                  : Icons.notes),
            ),
          Expanded(
            child: block.isImage
                ? _MemoImageEditorPreview(source: block.source!)
                : TextField(
                    key: Key('memo-text-${block.id}'),
                    controller: block.controller,
                    minLines: 1,
                    maxLines: 5,
                    textCapitalization: TextCapitalization.sentences,
                    style: TextStyle(
                      fontWeight:
                          block.bold ? FontWeight.w700 : FontWeight.w400,
                    ),
                    decoration: InputDecoration(
                      border: InputBorder.none,
                      hintText: block.type == ShootMemoBlockType.list
                          ? 'List item'
                          : 'Write a note',
                    ),
                    onChanged: (_) => onChanged(),
                  ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!block.isImage)
                IconButton(
                  tooltip: 'Bold',
                  icon: Icon(Icons.format_bold,
                      color: block.bold
                          ? Theme.of(context).colorScheme.primary
                          : null),
                  onPressed: () {
                    block.bold = !block.bold;
                    onChanged();
                  },
                ),
              IconButton(
                tooltip: 'Move up',
                icon: const Icon(Icons.keyboard_arrow_up),
                onPressed: canMoveUp ? onMoveUp : null,
              ),
              IconButton(
                tooltip: 'Move down',
                icon: const Icon(Icons.keyboard_arrow_down),
                onPressed: canMoveDown ? onMoveDown : null,
              ),
              IconButton(
                tooltip: 'Remove block',
                icon: const Icon(Icons.close),
                onPressed: onRemove,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MemoImageEditorPreview extends StatelessWidget {
  const _MemoImageEditorPreview({required this.source});

  final MemoImageSource source;

  @override
  Widget build(BuildContext context) {
    final sourceText = source.type == MemoImageSourceType.photo
        ? 'From Refma Gallery'
        : 'Memo-only image';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(sourceText),
    );
  }
}

class _EditableMemoBlock {
  _EditableMemoBlock.text({required this.type})
      : id = const Uuid().v4(),
        source = null,
        controller = TextEditingController(),
        bold = false;

  _EditableMemoBlock.image(this.source)
      : id = const Uuid().v4(),
        type = ShootMemoBlockType.image,
        controller = TextEditingController(),
        bold = false;

  _EditableMemoBlock.fromBlock(ShootMemoBlock block)
      : id = block.id,
        type = block.type,
        source = block.imageSource,
        controller = TextEditingController(text: block.text),
        bold = block.bold;

  final String id;
  final ShootMemoBlockType type;
  final MemoImageSource? source;
  final TextEditingController controller;
  bool bold;

  bool get isImage => type == ShootMemoBlockType.image;

  ShootMemoBlock toDomain() => switch (type) {
        ShootMemoBlockType.paragraph => ShootMemoBlock.paragraph(
            id: id, text: controller.text.trim(), bold: bold),
        ShootMemoBlockType.list =>
          ShootMemoBlock.list(id: id, text: controller.text.trim(), bold: bold),
        ShootMemoBlockType.image =>
          ShootMemoBlock.image(id: id, imageSource: source!),
      };

  void dispose() => controller.dispose();
}

String _summaryFor(ShootMemo memo) {
  final text = memo.blocks
      .where((block) =>
          block.type != ShootMemoBlockType.image &&
          block.text.trim().isNotEmpty)
      .map((block) => block.text.trim())
      .join(' · ');
  if (text.isNotEmpty) return text;
  if (memo.blocks.any((block) => block.type == ShootMemoBlockType.image)) {
    return 'Contains reference images';
  }
  return 'Add a reusable note for every shoot.';
}

List<Photo> _photosFromContext(BuildContext context) {
  try {
    final state = context.read<PhotoBloc>().state;
    return state is PhotoLoaded ? state.photos : const <Photo>[];
  } on ProviderNotFoundException {
    return const <Photo>[];
  }
}

Future<Photo?> _chooseMemoPhoto(BuildContext context, List<Photo> photos) {
  return showModalBottomSheet<Photo>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SizedBox(
      height: 420,
      child: Column(
        children: [
          const ListTile(title: Text('Choose from Refma Gallery')),
          Expanded(
            child: photos.isEmpty
                ? const Center(child: Text('Your Gallery is empty.'))
                : ListView.builder(
                    itemCount: photos.length,
                    itemBuilder: (_, index) {
                      final photo = photos[index];
                      return ListTile(
                        leading: const Icon(Icons.image_outlined),
                        title: Text(photo.fileName),
                        onTap: () => Navigator.of(sheetContext).pop(photo),
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}

Future<String?> _memoImagePath(
  BuildContext context,
  MemoImageSource source,
  ConceptRepository repository,
) async {
  if (source.type == MemoImageSourceType.photo) {
    final photo = _photosFromContext(context)
        .where((candidate) => candidate.id == source.sourceId)
        .firstOrNull;
    if (photo == null) return null;
    return photo.isStoredInApp
        ? PhotoPathHelper().getFullPath(photo.fileName)
        : photo.path;
  }
  final asset = (await repository.getManagedMediaAssets())
      .where((candidate) => candidate.id == source.sourceId)
      .firstOrNull;
  if (asset == null) return null;
  final documents = await getApplicationDocumentsDirectory();
  return p.join(documents.path, asset.relativePath);
}

/// C05 counterpart to the cover importer. Its assets live in the C03 managed
/// media root, have the global memo owner and never create a Gallery [Photo].
class ShootMemoMediaImporter {
  const ShootMemoMediaImporter._();

  static Future<ManagedMediaAsset> importFile({
    required String sourcePath,
    required ConceptRepository repository,
    Future<void> Function(File source, File target)? copyFile,
    Future<void> Function(File target)? deleteTarget,
    Directory? documentsDirectory,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Memo source does not exist', sourcePath);
    }
    final rawExtension =
        p.extension(sourcePath).replaceFirst('.', '').toLowerCase();
    final extension =
        _safeImageExtensions.contains(rawExtension) ? rawExtension : 'jpg';
    final assetId = const Uuid().v4();
    final relativePath = ManagedMediaLayout.relativePath(
      ownerType: ManagedMediaLayout.shootMemoOwner,
      ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
      assetId: assetId,
      extension: extension,
    );
    final documents =
        documentsDirectory ?? await getApplicationDocumentsDirectory();
    final target = File(p.join(documents.path, relativePath));
    final asset = ManagedMediaAsset(
      id: assetId,
      owner: ManagedMediaOwner.shootMemo,
      ownerId: ManagedMediaAsset.globalShootMemoOwnerId,
      relativePath: relativePath,
      createdAt: DateTime.now(),
    );
    try {
      await target.parent.create(recursive: true);
      await (copyFile ?? _copyFile)(source, target);
      await repository.saveManagedMediaAsset(asset);
      return asset;
    } catch (error, stackTrace) {
      // Covers failure after a partial copy, a failed database write, and a
      // repository implementation that may have persisted before throwing.
      // Both cleanup operations are best-effort so the original exception is
      // still reported to the caller.
      try {
        await repository.deleteManagedMediaAsset(asset.id);
      } catch (_) {}
      try {
        if (await target.exists()) {
          await (deleteTarget ?? _deleteTarget)(target);
        }
      } catch (_) {
        // Cleanup is deliberately best-effort: a failing filesystem cleanup
        // must never replace the useful import/copy error shown to the user.
      }
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  static Future<void> _copyFile(File source, File target) async {
    await source.copy(target.path);
  }

  static Future<void> _deleteTarget(File target) => target.delete();
}

const Set<String> _safeImageExtensions = <String>{
  'jpg',
  'jpeg',
  'png',
  'heic',
  'heif',
  'webp',
};
