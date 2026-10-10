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
import 'package:uuid/uuid.dart';

/// The read-first Concept surface.
///
/// The content-first Concept surface. C07 gives its sticky tabs durable
/// meaning; move and reframing gestures deliberately remain C08 work.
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
  String _activeTabKey = ConceptTabKey.all;
  bool _showCompletedTodos = false;

  @override
  void initState() {
    super.initState();
    _concept = widget.concept;
    _activeTabKey = _concept.lastActiveTabKey;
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
      repository.getTodos(widget.concept.id),
    ]);
    return _ConceptDetailData(
      references: values[0] as List<ConceptReference>,
      tabs: values[1] as List<ConceptTab>,
      todos: values[2] as List<ConceptTodo>,
    );
  }

  Future<void> _selectTab(String key, List<ConceptTab> tabs) async {
    final isValid = key == ConceptTabKey.all ||
        key == ConceptTabKey.todo ||
        tabs.any((tab) => ConceptTabKey.named(tab.id) == key);
    final nextKey = isValid ? key : ConceptTabKey.all;
    if (_activeTabKey == nextKey) return;
    final updated = _concept.copyWith(lastActiveTabKey: nextKey);
    await _repository!.saveConcept(updated);
    if (!mounted) return;
    setState(() {
      _concept = updated;
      _activeTabKey = nextKey;
    });
  }

  Future<void> _createTab() async {
    final name = await _showTabNameDialog();
    if (name == null || !mounted) return;
    final detail = await _detail;
    await _repository!.saveTab(ConceptTab(
      id: const Uuid().v4(),
      conceptId: _concept.id,
      name: name,
      order: detail.tabs.length,
    ));
    if (!mounted) return;
    setState(() {
      _detail = _load(_repository!);
    });
  }

  Future<String?> _showTabNameDialog() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('New tab'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 48,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'e.g. Portraits'),
          onSubmitted: (_) => Navigator.of(dialogContext).pop(
            controller.text.trim(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(
              controller.text.trim(),
            ),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();
    final trimmed = result?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _deleteTab(ConceptTab tab) async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('Delete ${tab.name}?'),
            content: const Text(
              'References will remain in All and become unassigned. '
              'To-do items are kept.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    await _repository!.deleteTab(tab.id);
    if (!mounted) return;
    final wasActive = _activeTabKey == ConceptTabKey.named(tab.id);
    setState(() {
      if (wasActive) {
        _activeTabKey = ConceptTabKey.all;
        _concept = _concept.copyWith(lastActiveTabKey: ConceptTabKey.all);
      }
      _detail = _load(_repository!);
    });
  }

  Future<void> _toggleTodo(ConceptTodo todo) async {
    await _repository!.updateTodo(todo.copyWith(
      isDone: !todo.isDone,
      completedAt: !todo.isDone ? DateTime.now() : null,
    ));
    if (!mounted) return;
    setState(() {
      _detail = _load(_repository!);
    });
  }

  Future<void> _assignReferenceToTab(
    ConceptReference reference,
    String? tabId,
  ) async {
    await _repository!.assignReferenceToTab(reference.id, tabId);
    if (!mounted) return;
    setState(() {
      _detail = _load(_repository!);
    });
  }

  Future<void> _addReferenceToTodo(ConceptReference reference) async {
    final detail = await _detail;
    await _repository!.addTodo(ConceptTodo(
      id: const Uuid().v4(),
      conceptId: _concept.id,
      referenceId: reference.id,
      order: detail.todos.length,
    ));
    if (!mounted) return;
    setState(() {
      _detail = _load(_repository!);
    });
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
      _activeTabKey = refreshed.lastActiveTabKey;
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
            return Scaffold(
              body: _ConceptScrollView(
                concept: _concept,
                detail: detail,
                activeTabKey: _validatedActiveTabKey(detail.tabs),
                showCompletedTodos: _showCompletedTodos,
                entries: entries,
                onOpenPhoto: _openViewer,
                onEdit: widget.editorBuilder == null ? null : _openEditor,
                onRemoveReference: _removeReference,
                onReplaceReference: (reference) =>
                    _replaceReference(reference, allPhotos),
                onSelectTab: (key) => _selectTab(key, detail.tabs),
                onCreateTab: _createTab,
                onDeleteTab: _deleteTab,
                onToggleTodo: _toggleTodo,
                onAssignReferenceToTab: _assignReferenceToTab,
                onAddReferenceToTodo: _addReferenceToTodo,
                onToggleCompleted: () => setState(
                  () => _showCompletedTodos = !_showCompletedTodos,
                ),
                referenceImageBuilder: widget.referenceImageBuilder,
              ),
            );
          },
        );
      },
    );
  }

  String _validatedActiveTabKey(List<ConceptTab> tabs) {
    final valid = _activeTabKey == ConceptTabKey.all ||
        _activeTabKey == ConceptTabKey.todo ||
        tabs.any((tab) => ConceptTabKey.named(tab.id) == _activeTabKey);
    if (valid) return _activeTabKey;
    // This covers a deleted tab from another open screen without writing while
    // build is in progress. The next user tab action persists the fallback.
    return ConceptTabKey.all;
  }
}

class _ConceptScrollView extends StatelessWidget {
  const _ConceptScrollView({
    required this.concept,
    required this.detail,
    required this.activeTabKey,
    required this.showCompletedTodos,
    required this.entries,
    required this.onOpenPhoto,
    required this.onEdit,
    required this.onRemoveReference,
    required this.onReplaceReference,
    required this.onSelectTab,
    required this.onCreateTab,
    required this.onDeleteTab,
    required this.onToggleTodo,
    required this.onAssignReferenceToTab,
    required this.onAddReferenceToTodo,
    required this.onToggleCompleted,
    required this.referenceImageBuilder,
  });

  final Concept concept;
  final _ConceptDetailData detail;
  final String activeTabKey;
  final bool showCompletedTodos;
  final List<_ConceptReferenceEntry> entries;
  final void Function(List<Photo> photos, int index) onOpenPhoto;
  final VoidCallback? onEdit;
  final Future<void> Function(ConceptReference reference) onRemoveReference;
  final Future<void> Function(ConceptReference reference) onReplaceReference;
  final ValueChanged<String> onSelectTab;
  final Future<void> Function() onCreateTab;
  final Future<void> Function(ConceptTab tab) onDeleteTab;
  final Future<void> Function(ConceptTodo todo) onToggleTodo;
  final Future<void> Function(ConceptReference reference, String? tabId)
      onAssignReferenceToTab;
  final Future<void> Function(ConceptReference reference) onAddReferenceToTodo;
  final VoidCallback onToggleCompleted;
  final Widget Function(Photo photo, Widget unavailable)? referenceImageBuilder;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final width = MediaQuery.sizeOf(context).width;
    final sidePadding = width > 900 ? (width - 840) / 2 : 16.0;

    final tabData = _tabData(detail, activeTabKey);
    final visibleEntries = _entriesForTab(
      entries,
      tabData,
      showCompletedTodos: showCompletedTodos,
    );
    final visiblePhotos = visibleEntries
        .where((entry) => entry.isAvailable)
        .map((entry) => entry.photo!)
        .toList(growable: false);
    final completedCount = detail.todos.where((todo) => todo.isDone).length;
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
            activeTabKey: activeTabKey,
            onSelectTab: onSelectTab,
            onCreateTab: onCreateTab,
            onDeleteTab: onDeleteTab,
          ),
        ),
        if (activeTabKey == ConceptTabKey.todo)
          SliverToBoxAdapter(
            child: _TodoControls(
              completedCount: completedCount,
              showCompleted: showCompletedTodos,
              onToggle: onToggleCompleted,
              sidePadding: sidePadding,
            ),
          ),
        if (visibleEntries.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _EmptyReferences(
              key: Key(activeTabKey == ConceptTabKey.todo
                  ? 'concept-empty-todo'
                  : 'concept-empty-references'),
              colors: colors,
              message: activeTabKey == ConceptTabKey.todo
                  ? 'No to-do references here.'
                  : 'No references yet.',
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
              childCount: visibleEntries.length,
              itemBuilder: (context, index) {
                final entry = visibleEntries[index];
                final photo = entry.photo;
                final todo = tabData.todoByReferenceId[entry.reference.id];
                return _ReferenceCard(
                  key: Key('concept-reference-${entry.reference.id}'),
                  entry: entry,
                  height: _cardHeightFor(index),
                  onTap: !entry.isAvailable
                      ? null
                      : () => onOpenPhoto(
                            visiblePhotos,
                            visiblePhotos.indexWhere(
                              (candidate) => candidate.id == photo!.id,
                            ),
                          ),
                  // Image.file may fail after a source passed the filesystem
                  // check, so recovery callbacks must also reach errorBuilder.
                  onRemove: () => onRemoveReference(entry.reference),
                  onReplace: () => onReplaceReference(entry.reference),
                  todo: todo,
                  onToggleTodo: todo == null ? null : () => onToggleTodo(todo),
                  tabs: detail.tabs,
                  onAssignToTab: (tabId) =>
                      onAssignReferenceToTab(entry.reference, tabId),
                  onAddToTodo: todo == null
                      ? () => onAddReferenceToTodo(entry.reference)
                      : null,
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
  const _TabsHeaderDelegate({
    required this.tabs,
    required this.sidePadding,
    required this.activeTabKey,
    required this.onSelectTab,
    required this.onCreateTab,
    required this.onDeleteTab,
  });

  final List<ConceptTab> tabs;
  final double sidePadding;
  final String activeTabKey;
  final ValueChanged<String> onSelectTab;
  final Future<void> Function() onCreateTab;
  final Future<void> Function(ConceptTab tab) onDeleteTab;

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
            _ConceptTabChip(
              label: 'All',
              selected: activeTabKey == ConceptTabKey.all,
              onTap: () => onSelectTab(ConceptTabKey.all),
            ),
            const SizedBox(width: 8),
            _ConceptTabChip(
              label: 'To-do',
              selected: activeTabKey == ConceptTabKey.todo,
              onTap: () => onSelectTab(ConceptTabKey.todo),
            ),
            for (final tab in tabs) ...[
              const SizedBox(width: 8),
              _ConceptTabChip(
                label: tab.name,
                selected: activeTabKey == ConceptTabKey.named(tab.id),
                onTap: () => onSelectTab(ConceptTabKey.named(tab.id)),
                onLongPress: () => onDeleteTab(tab),
              ),
            ],
            const SizedBox(width: 6),
            IconButton(
              key: const Key('concept-add-tab'),
              tooltip: 'New tab',
              onPressed: onCreateTab,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_TabsHeaderDelegate oldDelegate) =>
      oldDelegate.tabs != tabs ||
      oldDelegate.sidePadding != sidePadding ||
      oldDelegate.activeTabKey != activeTabKey;
}

class _ConceptTabChip extends StatelessWidget {
  const _ConceptTabChip({
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Semantics(
      button: true,
      selected: selected,
      label: '$label tab',
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(18),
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
    required this.todo,
    required this.onToggleTodo,
    required this.tabs,
    required this.onAssignToTab,
    required this.onAddToTodo,
    required this.imageBuilder,
  });

  final _ConceptReferenceEntry entry;
  final double height;
  final VoidCallback? onTap;
  final Future<void> Function()? onRemove;
  final Future<void> Function()? onReplace;
  final ConceptTodo? todo;
  final Future<void> Function()? onToggleTodo;
  final List<ConceptTab> tabs;
  final Future<void> Function(String? tabId) onAssignToTab;
  final Future<void> Function()? onAddToTodo;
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
        child: SizedBox(
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              InkWell(
                key: Key('open-concept-reference-${entry.reference.id}'),
                onTap: onTap,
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
              if (todo?.isDone ?? false)
                const IgnorePointer(
                  child: ColoredBox(color: Color(0x77000000)),
                ),
              if (todo != null)
                Positioned(
                  right: 6,
                  top: 6,
                  child: Semantics(
                    button: true,
                    label: todo!.isDone
                        ? 'Mark to-do not done'
                        : 'Mark to-do done',
                    child: IconButton(
                      key: Key('concept-todo-done-${todo!.id}'),
                      tooltip: todo!.isDone ? 'Mark not done' : 'Done',
                      onPressed: onToggleTodo,
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black.withValues(alpha: 0.48),
                        foregroundColor: Colors.white,
                      ),
                      icon: Icon(
                        todo!.isDone
                            ? Icons.check_circle
                            : Icons.check_circle_outline,
                      ),
                    ),
                  ),
                ),
              Positioned(
                left: 4,
                top: 4,
                child: Semantics(
                  button: true,
                  label: 'Reference actions',
                  child: IconButton(
                    key: Key('concept-reference-actions-${entry.reference.id}'),
                    tooltip: 'Reference actions',
                    onPressed: () => _showReferenceActions(
                      context,
                      reference: entry.reference,
                      tabs: tabs,
                      hasTodo: todo != null,
                      onAssignToTab: onAssignToTab,
                      onAddToTodo: onAddToTodo,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.48),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.more_horiz),
                  ),
                ),
              ),
            ],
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

Future<void> _showReferenceActions(
  BuildContext context, {
  required ConceptReference reference,
  required List<ConceptTab> tabs,
  required bool hasTodo,
  required Future<void> Function(String? tabId) onAssignToTab,
  required Future<void> Function()? onAddToTodo,
}) =>
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: _ReferenceActionsSheet(
          reference: reference,
          tabs: tabs,
          hasTodo: hasTodo,
          onAssignToTab: onAssignToTab,
          onAddToTodo: onAddToTodo,
        ),
      ),
    );

class _ReferenceActionsSheet extends StatelessWidget {
  const _ReferenceActionsSheet({
    required this.reference,
    required this.tabs,
    required this.hasTodo,
    required this.onAssignToTab,
    required this.onAddToTodo,
  });

  final ConceptReference reference;
  final List<ConceptTab> tabs;
  final bool hasTodo;
  final Future<void> Function(String? tabId) onAssignToTab;
  final Future<void> Function()? onAddToTodo;

  Future<void> _assign(BuildContext context, String? tabId) async {
    await onAssignToTab(tabId);
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> _addToTodo(BuildContext context) async {
    await onAddToTodo?.call();
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(title: Text('Reference actions')),
          if (onAddToTodo != null)
            ListTile(
              key: Key('add-reference-to-todo-${reference.id}'),
              leading: const Icon(Icons.check_circle_outline),
              title: const Text('Add to To-do'),
              onTap: () => _addToTodo(context),
            )
          else if (hasTodo)
            const ListTile(
              leading: Icon(Icons.check_circle_outline),
              title: Text('Already in To-do'),
            ),
          if (tabs.isNotEmpty) ...[
            const Divider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Assign to tab'),
              ),
            ),
            for (final tab in tabs)
              ListTile(
                key: Key('assign-reference-${reference.id}-to-${tab.id}'),
                leading: Icon(reference.tabId == tab.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off),
                title: Text(tab.name),
                onTap: () => _assign(context, tab.id),
              ),
            if (reference.tabId != null)
              ListTile(
                key: Key('remove-reference-${reference.id}-from-tab'),
                leading: const Icon(Icons.remove_circle_outline),
                title: const Text('Remove from tab'),
                onTap: () => _assign(context, null),
              ),
          ],
          const SizedBox(height: 8),
        ],
      );
}

class _EmptyReferences extends StatelessWidget {
  const _EmptyReferences({
    super.key,
    required this.colors,
    required this.message,
  });

  final AppThemeColors colors;
  final String message;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.collections_outlined, size: 40, color: colors.subtle),
              const SizedBox(height: 12),
              Text(message),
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
  const _ConceptDetailData({
    required this.references,
    required this.tabs,
    required this.todos,
  });

  final List<ConceptReference> references;
  final List<ConceptTab> tabs;
  final List<ConceptTodo> todos;
}

class _TabData {
  const _TabData({required this.key, required this.todoByReferenceId});

  final String key;
  final Map<String, ConceptTodo> todoByReferenceId;
}

_TabData _tabData(_ConceptDetailData detail, String activeTabKey) {
  final todoByReferenceId = {
    for (final todo in detail.todos) todo.referenceId: todo,
  };
  return _TabData(key: activeTabKey, todoByReferenceId: todoByReferenceId);
}

List<_ConceptReferenceEntry> _entriesForTab(
  List<_ConceptReferenceEntry> all,
  _TabData tab, {
  required bool showCompletedTodos,
}) {
  if (tab.key == ConceptTabKey.all) return all;
  if (tab.key == ConceptTabKey.todo) {
    final byId = {for (final entry in all) entry.reference.id: entry};
    final visible = tab.todoByReferenceId.values
        .where((todo) => showCompletedTodos || !todo.isDone)
        .toList()
      ..sort((a, b) => a.order.compareTo(b.order));
    return visible
        .map((todo) => byId[todo.referenceId])
        .whereType<_ConceptReferenceEntry>()
        .toList(growable: false);
  }
  if (!tab.key.startsWith('tab:')) return all;
  final id = tab.key.substring(4);
  return all
      .where((entry) => entry.reference.tabId == id)
      .toList(growable: false);
}

class _TodoControls extends StatelessWidget {
  const _TodoControls({
    required this.completedCount,
    required this.showCompleted,
    required this.onToggle,
    required this.sidePadding,
  });

  final int completedCount;
  final bool showCompleted;
  final VoidCallback onToggle;
  final double sidePadding;

  @override
  Widget build(BuildContext context) {
    if (completedCount == 0) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(sidePadding, 10, sidePadding, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const Key('concept-toggle-completed-todos'),
          onPressed: onToggle,
          icon: Icon(showCompleted
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined),
          label: Text(showCompleted
              ? 'Hide completed ($completedCount)'
              : 'Show completed ($completedCount)'),
        ),
      ),
    );
  }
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
