import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:intl/intl.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/screens/photo_viewer_screen.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_cover_image.dart';
import 'package:photographers_reference_app/src/presentation/widgets/photo_view_overlay.dart';
import 'package:photographers_reference_app/src/presentation/widgets/shoot_memo.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';

/// The read-first Concept surface.
///
/// C06 deliberately keeps tabs as a visual, sticky shell and does not make
/// assignments, To-do or Move/Reframe mutable yet. This prevents a partially
/// implemented tab UI from changing Concept data before C07/C08 land.
class ConceptDetailScreen extends StatefulWidget {
  const ConceptDetailScreen({
    super.key,
    required this.concept,
    this.editorBuilder,
    this.viewerBuilder,
    this.referenceImageBuilder,
  });

  final Concept concept;

  /// C04 keeps ownership of the editor. Keeping the entry injectable prevents
  /// a detail-to-list import cycle while still preserving the existing edit
  /// path when a Concept is opened from its list.
  final Widget Function(Concept concept)? editorBuilder;

  /// Test seam for asserting the exact viewer payload. Production deliberately
  /// leaves this null and always uses the shared [PhotoViewerScreen].
  final Widget Function(List<Photo> photos, int initialIndex)? viewerBuilder;

  /// Test seam for a platform image decoder failure. Production leaves this
  /// null, so references use [Image.file] and its normal error builder.
  final Widget Function(Photo photo, Widget unavailable)? referenceImageBuilder;

  @override
  State<ConceptDetailScreen> createState() => _ConceptDetailScreenState();
}

class _ConceptDetailScreenState extends State<ConceptDetailScreen> {
  late Future<_ConceptDetailData> _detail;
  late Concept _concept;
  ConceptRepository? _repository;

  @override
  void initState() {
    super.initState();
    _concept = widget.concept;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository ??= context.read<ConceptRepository>();
    _detail = _load(_repository!);
  }

  Future<_ConceptDetailData> _load(ConceptRepository repository) async {
    final values = await Future.wait<Object>([
      repository.getReferences(widget.concept.id),
      repository.getTabs(widget.concept.id),
    ]);
    return _ConceptDetailData(
      references: values[0] as List<ConceptReference>,
      tabs: values[1] as List<ConceptTab>,
    );
  }

  void _openViewer(List<Photo> photos, int index) {
    if (photos.isEmpty) return;
    // Keep viewer behavior identical to groups. Concept-specific camera entry
    // intentionally lands later with the mobile camera work (C12+).
    showPhotoViewerOverlay(
      context,
      widget.viewerBuilder?.call(photos, index) ??
          PhotoViewerScreen(photos: photos, initialIndex: index),
    );
  }

  Future<void> _openEditor() async {
    final builder = widget.editorBuilder;
    if (builder == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => builder(_concept)),
    );
    final refreshed = await _repository!.getConcept(_concept.id);
    if (!mounted || refreshed == null) return;
    setState(() {
      _concept = refreshed;
      _detail = _load(_repository!);
    });
  }

  Future<void> _removeReference(ConceptReference reference) async {
    await _repository!.removeReference(reference.id);
    if (!mounted) return;
    final reloaded = _load(_repository!);
    setState(() {
      _detail = reloaded;
    });
  }

  Future<void> _replaceReference(
    ConceptReference reference,
    List<Photo> photos,
  ) async {
    final candidate = await showModalBottomSheet<Photo>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => _ReplacementPhotoPicker(photos: photos),
    );
    if (candidate == null || !mounted) return;
    try {
      await _repository!
          .replaceUnavailableReferencePhoto(reference.id, candidate.id);
      if (!mounted) return;
      final reloaded = _load(_repository!);
      setState(() {
        _detail = reloaded;
      });
    } on StateError {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('This reference can no longer be replaced.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_ConceptDetailData>(
      future: _detail,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return const Scaffold(
            body: Center(child: Text('Could not load this Concept.')),
          );
        }
        final detail = snapshot.data!;
        return BlocBuilder<PhotoBloc, PhotoState>(
          builder: (context, photoState) {
            final allPhotos =
                photoState is PhotoLoaded ? photoState.photos : const <Photo>[];
            final entries = _resolvedEntries(detail.references, allPhotos);
            final availablePhotos = entries
                .where((entry) => entry.isAvailable)
                .map((entry) => entry.photo!)
                .toList(growable: false);
            return Scaffold(
              body: _ConceptScrollView(
                concept: _concept,
                detail: detail,
                entries: entries,
                availablePhotos: availablePhotos,
                onOpenPhoto: _openViewer,
                onEdit: widget.editorBuilder == null ? null : _openEditor,
                onRemoveReference: _removeReference,
                onReplaceReference: (reference) =>
                    _replaceReference(reference, allPhotos),
                referenceImageBuilder: widget.referenceImageBuilder,
              ),
            );
          },
        );
      },
    );
  }
}

class _ConceptScrollView extends StatelessWidget {
  const _ConceptScrollView({
    required this.concept,
    required this.detail,
    required this.entries,
    required this.availablePhotos,
    required this.onOpenPhoto,
    required this.onEdit,
    required this.onRemoveReference,
    required this.onReplaceReference,
    required this.referenceImageBuilder,
  });

  final Concept concept;
  final _ConceptDetailData detail;
  final List<_ConceptReferenceEntry> entries;
  final List<Photo> availablePhotos;
  final void Function(List<Photo> photos, int index) onOpenPhoto;
  final VoidCallback? onEdit;
  final Future<void> Function(ConceptReference reference) onRemoveReference;
  final Future<void> Function(ConceptReference reference) onReplaceReference;
  final Widget Function(Photo photo, Widget unavailable)? referenceImageBuilder;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final width = MediaQuery.sizeOf(context).width;
    final sidePadding = width > 900 ? (width - 840) / 2 : 16.0;

    return CustomScrollView(
      key: const Key('concept-detail-scroll'),
      slivers: [
        SliverAppBar(
          key: const Key('concept-compact-header'),
          pinned: true,
          backgroundColor: colors.surface,
          surfaceTintColor: Colors.transparent,
          titleSpacing: 0,
          title: Text(
            '${concept.title} · ${entries.length}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            TextButton(
              key: const Key('edit-concept'),
              onPressed: onEdit,
              child: const Text('Edit Concept'),
            ),
          ],
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePadding, 16, sidePadding, 8),
          sliver: SliverToBoxAdapter(
            child: KeyedSubtree(
              key: const Key('concept-intro'),
              child: _ConceptIntro(concept: concept),
            ),
          ),
        ),
        SliverPersistentHeader(
          pinned: true,
          delegate: _TabsHeaderDelegate(
            tabs: detail.tabs,
            sidePadding: sidePadding,
          ),
        ),
        if (entries.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyReferences(
              key: const Key('concept-empty-references'),
              colors: colors,
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(sidePadding, 12, sidePadding, 32),
            sliver: SliverMasonryGrid.count(
              key: const Key('concept-reference-masonry'),
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childCount: entries.length,
              itemBuilder: (context, index) {
                final entry = entries[index];
                final photo = entry.photo;
                return _ReferenceCard(
                  key: Key('concept-reference-${entry.reference.id}'),
                  entry: entry,
                  height: _cardHeightFor(index),
                  onTap: !entry.isAvailable
                      ? null
                      : () => onOpenPhoto(
                            availablePhotos,
                            availablePhotos.indexWhere(
                              (candidate) => candidate.id == photo!.id,
                            ),
                          ),
                  // Image.file may fail after a source passed the filesystem
                  // check, so recovery callbacks must also reach errorBuilder.
                  onRemove: () => onRemoveReference(entry.reference),
                  onReplace: () => onReplaceReference(entry.reference),
                  imageBuilder: referenceImageBuilder,
                );
              },
            ),
          ),
      ],
    );
  }

  double _cardHeightFor(int index) {
    // Stable differing card heights create the fixed, two-column masonry
    // rhythm without reading full-size source images during layout.
    return switch (index % 5) {
      0 => 248,
      1 => 170,
      2 => 214,
      3 => 284,
      _ => 192,
    };
  }
}

class _ConceptIntro extends StatelessWidget {
  const _ConceptIntro({required this.concept});

  final Concept concept;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final meta = <Widget>[
      if (concept.shootDate != null)
        _MetaItem(
          icon: Icons.calendar_today_outlined,
          label: DateFormat.yMMMMd().format(concept.shootDate!),
        ),
      if (concept.location?.trim().isNotEmpty ?? false)
        _MetaItem(
          icon: Icons.location_on_outlined,
          label: concept.location!.trim(),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: ConceptCoverImage(concept: concept),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          concept.title,
          style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
        if (concept.shortBrief.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            concept.shortBrief,
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: colors.subtle,
                  height: 1.35,
                ),
          ),
        ],
        if (meta.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 14, runSpacing: 8, children: meta),
        ],
        if (concept.shootNotes.trim().isNotEmpty) ...[
          const SizedBox(height: 14),
          Text(
            concept.shootNotes,
            style: TextStyle(color: colors.subtle, height: 1.35),
          ),
        ],
        const SizedBox(height: 16),
        const ShootMemoReaderCard(),
        const SizedBox(height: 16),
        Text(
          'References',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
        ),
      ],
    );
  }
}

class _MetaItem extends StatelessWidget {
  const _MetaItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: context.appThemeColors.subtle),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(color: context.appThemeColors.subtle)),
      ],
    );
  }
}

class _TabsHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _TabsHeaderDelegate({required this.tabs, required this.sidePadding});

  final List<ConceptTab> tabs;
  final double sidePadding;

  @override
  double get minExtent => 52;

  @override
  double get maxExtent => 52;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final colors = context.appThemeColors;
    return Material(
      color: colors.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.border)),
        ),
        child: ListView(
          key: const Key('concept-sticky-tabs'),
          padding: EdgeInsets.symmetric(horizontal: sidePadding, vertical: 8),
          scrollDirection: Axis.horizontal,
          children: [
            const _ConceptTabChip(label: 'All', selected: true),
            const SizedBox(width: 8),
            const _ConceptTabChip(label: 'To-do'),
            for (final tab in tabs) ...[
              const SizedBox(width: 8),
              _ConceptTabChip(label: tab.name),
            ],
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_TabsHeaderDelegate oldDelegate) =>
      oldDelegate.tabs != tabs || oldDelegate.sidePadding != sidePadding;
}

class _ConceptTabChip extends StatelessWidget {
  const _ConceptTabChip({required this.label, this.selected = false});

  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label tab',
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected
              ? colors.accent.withValues(alpha: 0.16)
              : colors.surfaceAlt,
          border: Border.all(
            color: selected
                ? colors.accent.withValues(alpha: 0.65)
                : colors.border,
          ),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? colors.accent : colors.subtle,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _ReferenceCard extends StatelessWidget {
  const _ReferenceCard({
    super.key,
    required this.entry,
    required this.height,
    required this.onTap,
    required this.onRemove,
    required this.onReplace,
    required this.imageBuilder,
  });

  final _ConceptReferenceEntry entry;
  final double height;
  final VoidCallback? onTap;
  final Future<void> Function()? onRemove;
  final Future<void> Function()? onReplace;
  final Widget Function(Photo photo, Widget unavailable)? imageBuilder;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final photo = entry.photo;
    final unavailable = _UnavailableReference(
      colors: colors,
      onRemove: onRemove,
      onReplace: onReplace,
    );
    return Semantics(
      button: entry.isAvailable,
      label: entry.isAvailable ? 'Open reference' : 'Unavailable reference',
      child: Material(
        color: colors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('open-concept-reference-${entry.reference.id}'),
          onTap: onTap,
          child: SizedBox(
            height: height,
            child: !entry.isAvailable
                ? unavailable
                : imageBuilder?.call(photo!, unavailable) ??
                    Image.file(
                      File(_pathFor(photo!)),
                      fit: BoxFit.cover,
                      cacheWidth: 480,
                      errorBuilder: (_, __, ___) => unavailable,
                    ),
          ),
        ),
      ),
    );
  }
}

class _UnavailableReference extends StatelessWidget {
  const _UnavailableReference({
    required this.colors,
    this.onRemove,
    this.onReplace,
  });

  final AppThemeColors colors;
  final Future<void> Function()? onRemove;
  final Future<void> Function()? onReplace;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_outlined, color: colors.subtle),
            const SizedBox(height: 8),
            Text('Unavailable', style: TextStyle(color: colors.subtle)),
            if (onReplace != null)
              TextButton(
                key: const Key('replace-unavailable-reference'),
                onPressed: onReplace,
                child: const Text('Replace'),
              ),
            if (onRemove != null)
              TextButton(
                key: const Key('remove-unavailable-reference'),
                onPressed: onRemove,
                child: const Text('Remove'),
              ),
          ],
        ),
      );
}

class _EmptyReferences extends StatelessWidget {
  const _EmptyReferences({super.key, required this.colors});

  final AppThemeColors colors;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.collections_outlined, size: 40, color: colors.subtle),
              const SizedBox(height: 12),
              const Text('No references yet.'),
              const SizedBox(height: 6),
              Text(
                'Add photos from Refma Gallery to start shaping this shoot.',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.subtle),
              ),
            ],
          ),
        ),
      );
}

class _ConceptDetailData {
  const _ConceptDetailData({required this.references, required this.tabs});

  final List<ConceptReference> references;
  final List<ConceptTab> tabs;
}

class _ConceptReferenceEntry {
  const _ConceptReferenceEntry({required this.reference, required this.photo});

  final ConceptReference reference;
  final Photo? photo;

  bool get isAvailable =>
      photo != null &&
      !reference.isOrphaned &&
      File(_pathFor(photo!)).existsSync();
}

class _ReplacementPhotoPicker extends StatelessWidget {
  const _ReplacementPhotoPicker({required this.photos});

  final List<Photo> photos;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SizedBox(
          height: 420,
          child: Column(
            children: [
              const ListTile(title: Text('Replace reference')),
              Expanded(
                child: photos.isEmpty
                    ? const Center(child: Text('Your Gallery is empty.'))
                    : ListView.builder(
                        itemCount: photos.length,
                        itemBuilder: (_, index) {
                          final photo = photos[index];
                          return ListTile(
                            title: Text(photo.fileName),
                            onTap: () => Navigator.of(context).pop(photo),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      );
}

List<_ConceptReferenceEntry> _resolvedEntries(
  List<ConceptReference> references,
  List<Photo> photos,
) {
  final byId = {for (final photo in photos) photo.id: photo};
  final sorted = List<ConceptReference>.of(references)
    ..sort((a, b) => a.order.compareTo(b.order));
  return sorted
      .map((reference) => _ConceptReferenceEntry(
            reference: reference,
            photo: reference.isOrphaned ? null : byId[reference.photoId],
          ))
      .toList(growable: false);
}

String _pathFor(Photo photo) => photo.isStoredInApp
    ? PhotoPathHelper().getFullPath(photo.fileName)
    : photo.path;
