import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:photographers_reference_app/src/domain/entities/category.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/folder.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/domain/repositories/photo_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/category_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/folder_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/widgets/add_folder_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// The outcome is deliberately small: callers only need to refresh when a
/// durable mutation was made. Draft choices never alter a [Photo].
class AddToDestinationResult {
  const AddToDestinationResult({
    required this.changed,
    this.addedReferences = 0,
    this.duplicateReferences = 0,
  });

  final bool changed;
  final int addedReferences;
  final int duplicateReferences;
}

enum AddDestinationKind { folders, concepts }

enum _FolderSortMode { newestFirst, alphabetical }

/// Applies a fully validated destination choice. Keeping this outside the
/// dialog makes Cancel semantics and Concept idempotency independently
/// testable, and avoids the old dialog's mutation of `photo.folderIds` while
/// a checkbox was merely being previewed.
class AddToDestinationCommitter {
  AddToDestinationCommitter({
    required this.photoRepository,
    required this.conceptRepository,
    required this.idFactory,
  });

  final PhotoRepository photoRepository;
  final ConceptRepository? conceptRepository;
  final String Function() idFactory;

  Future<AddToDestinationResult> addToFolders({
    required List<Photo> photos,
    required Set<String> destinationFolderIds,
    required Set<String> knownFolderIds,
  }) async {
    if (!knownFolderIds.containsAll(destinationFolderIds)) {
      throw ArgumentError('Unknown folder destination');
    }
    final changes = <Photo, Photo>{};
    for (final photo in photos) {
      final desired = <String>{...photo.folderIds, ...destinationFolderIds};
      if (desired.length != photo.folderIds.toSet().length) {
        changes[photo] = photo.copyWith(folderIds: desired.toList()..sort());
      }
    }
    if (changes.isEmpty) return const AddToDestinationResult(changed: false);

    await photoRepository.updatePhotosAtomically(changes.values.toList());
    return const AddToDestinationResult(changed: true);
  }

  Future<AddToDestinationResult> addToConcept({
    required List<Photo> photos,
    required String conceptId,
    required String? tabId,
  }) async {
    final repository = conceptRepository;
    if (repository == null) throw StateError('Concepts are unavailable');
    final concept = await repository.getConcept(conceptId);
    if (concept == null) throw ArgumentError('Unknown Concept destination');
    if (tabId != null) {
      final tabs = await repository.getTabs(conceptId);
      if (!tabs.any((tab) => tab.id == tabId)) {
        throw ArgumentError('Unknown Concept tab destination');
      }
    }

    final existing = await repository.getReferences(conceptId);
    final existingPhotoIds =
        existing.map((reference) => reference.photoId).toSet();
    var nextOrder = existing.isEmpty
        ? 0
        : existing
                .map((reference) => reference.order)
                .reduce((a, b) => a > b ? a : b) +
            1;
    final requested = <ConceptReference>[];
    var duplicates = 0;
    for (final photo in photos) {
      if (!existingPhotoIds.add(photo.id)) {
        duplicates += 1;
        continue;
      }
      requested.add(ConceptReference(
        id: idFactory(),
        conceptId: concept.id,
        photoId: photo.id,
        tabId: tabId,
        order: nextOrder++,
      ));
    }
    final saved = await repository.addReferencesAtomically(requested);
    final created = <ConceptReference>[];
    for (var index = 0; index < requested.length; index++) {
      if (saved[index].id == requested[index].id) {
        created.add(saved[index]);
      } else {
        duplicates += 1;
      }
    }
    return AddToDestinationResult(
      changed: created.isNotEmpty,
      addedReferences: created.length,
      duplicateReferences: duplicates,
    );
  }

  Future<AddToDestinationResult> createConceptWithPhotos({
    required List<Photo> photos,
    required String title,
  }) async {
    final repository = conceptRepository;
    if (repository == null) throw StateError('Concepts are unavailable');
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) throw ArgumentError('Concept title is required');
    final now = DateTime.now();
    final concept = Concept(
      id: idFactory(),
      title: trimmedTitle,
      createdAt: now,
      updatedAt: now,
    );
    await repository.saveConcept(concept);
    try {
      return await addToConcept(
        photos: photos,
        conceptId: concept.id,
        tabId: null,
      );
    } catch (_) {
      await repository.deleteConcept(concept.id);
      rethrow;
    }
  }
}

Future<bool> showAddToDestinationDialog(
  BuildContext context,
  List<Photo> photos,
) async {
  if (photos.isEmpty) return false;
  // A dialog route is inserted above some local page-level providers. Carry
  // the exact dependencies into that route so this entry works from viewer,
  // grid and embedded selection surfaces alike.
  final folderBloc = context.read<FolderBloc>();
  final categoryBloc = context.read<CategoryBloc>();
  final photoBloc = context.read<PhotoBloc>();
  final conceptRepository = context.read<ConceptRepository>();
  final result = await showDialog<AddToDestinationResult>(
    context: context,
    builder: (_) => RepositoryProvider<ConceptRepository>.value(
      value: conceptRepository,
      child: MultiBlocProvider(
        providers: [
          BlocProvider<FolderBloc>.value(value: folderBloc),
          BlocProvider<CategoryBloc>.value(value: categoryBloc),
          BlocProvider<PhotoBloc>.value(value: photoBloc),
        ],
        child: _AddToDestinationDialog(photos: photos),
      ),
    ),
  );
  if (result != null && result.duplicateReferences > 0 && context.mounted) {
    final added = result.addedReferences;
    final duplicate = result.duplicateReferences;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          added == 0
              ? '$duplicate photo${duplicate == 1 ? '' : 's'} already in this Concept'
              : 'Added $added; $duplicate already in this Concept',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
  return result?.changed ?? false;
}

class _AddToDestinationDialog extends StatefulWidget {
  const _AddToDestinationDialog({required this.photos});

  final List<Photo> photos;

  @override
  State<_AddToDestinationDialog> createState() =>
      _AddToDestinationDialogState();
}

class _AddToDestinationDialogState extends State<_AddToDestinationDialog> {
  AddDestinationKind _kind = AddDestinationKind.concepts;
  String _query = '';
  String? _conceptId;
  String? _tabId;
  final Set<String> _folderDraft = <String>{};
  bool _isSaving = false;
  bool _groupedFolders = false;
  String? _expandedCategoryId;
  _FolderSortMode _folderSortMode = _FolderSortMode.newestFirst;

  ConceptRepository? get _conceptRepository =>
      context.read<ConceptRepository>();

  @override
  void initState() {
    super.initState();
    unawaited(_restoreFolderView());
  }

  Future<void> _restoreFolderView() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _groupedFolders = prefs.getBool('groupedView') ?? false;
      final stored = prefs.getString('expandedCategory');
      _expandedCategoryId = stored == null || stored.isEmpty ? null : stored;
    });
  }

  List<T> _filterAndSort<T>(
      List<T> values, String Function(T) label, String Function(T) id) {
    final query = _query.trim().toLowerCase();
    final filtered = query.isEmpty
        ? values
        : values
            .where((value) => label(value).toLowerCase().contains(query))
            .toList();
    filtered.sort((a, b) {
      final labelCompare =
          label(a).toLowerCase().compareTo(label(b).toLowerCase());
      return labelCompare != 0 ? labelCompare : id(a).compareTo(id(b));
    });
    return filtered;
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<FolderBloc, FolderState>(
      builder: (context, folderState) {
        final folders = folderState is FolderLoaded
            ? _filterAndSort(List<Folder>.from(folderState.folders),
                (folder) => folder.name, (folder) => folder.id)
            : <Folder>[];
        if (_folderSortMode == _FolderSortMode.newestFirst) {
          folders.sort((a, b) => b.dateCreated.compareTo(a.dateCreated));
        }
        final categoryState = context.watch<CategoryBloc>().state;
        final categories = categoryState is CategoryLoaded
            ? List<Category>.from(categoryState.categories)
            : <Category>[];
        categories.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
        return FutureBuilder<List<Concept>>(
          future: _conceptRepository?.getConcepts() ??
              Future.value(const <Concept>[]),
          builder: (context, conceptSnapshot) {
            final concepts = _filterAndSort(
              List<Concept>.from(conceptSnapshot.data ?? const <Concept>[]),
              (concept) => concept.title,
              (concept) => concept.id,
            );
            return AlertDialog(
              insetPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              title: const Text('Add to…'),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SegmentedButton<AddDestinationKind>(
                      segments: const [
                        ButtonSegment(
                            value: AddDestinationKind.concepts,
                            label: Text('Concepts')),
                        ButtonSegment(
                            value: AddDestinationKind.folders,
                            label: Text('Folders')),
                      ],
                      selected: <AddDestinationKind>{_kind},
                      onSelectionChanged: (value) =>
                          setState(() => _kind = value.single),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('add-to-search'),
                      onChanged: (value) => setState(() => _query = value),
                      decoration: const InputDecoration(
                        hintText: 'Search destinations',
                        prefixIcon: Icon(Icons.search),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: _kind == AddDestinationKind.folders
                          ? Column(
                              children: [
                                _buildFolderToolbar(),
                                const SizedBox(height: 4),
                                Expanded(
                                  child: _buildFolders(folders, categories),
                                ),
                              ],
                            )
                          : _buildConcepts(concepts),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                          '${widget.photos.length} selected photo${widget.photos.length == 1 ? '' : 's'}'),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed:
                      _isSaving ? null : () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: _isSaving || !_canSave ? null : _commit,
                  child: Text(_isSaving ? 'Adding…' : 'OK'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  bool get _canSave => _kind == AddDestinationKind.folders
      ? _folderDraft.isNotEmpty
      : _conceptId != null && _conceptRepository != null;

  Widget _buildFolderToolbar() {
    return Row(
      children: [
        IconButton(
          key: const Key('add-to-new-folder'),
          tooltip: 'Create New Folder',
          onPressed: _isSaving
              ? null
              : () => showDialog<void>(
                    context: context,
                    builder: (_) => const AddFolderDialog(),
                  ),
          icon: const Icon(Icons.add_circle_outline),
        ),
        IconButton(
          key: const Key('add-to-folder-view-mode'),
          tooltip: _groupedFolders
              ? 'Show plain folder list'
              : 'Group folders by category',
          onPressed: _isSaving
              ? null
              : () async {
                  setState(() => _groupedFolders = !_groupedFolders);
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setBool('groupedView', _groupedFolders);
                },
          icon: Icon(
            _groupedFolders
                ? Icons.view_list_outlined
                : Icons.category_outlined,
          ),
        ),
        const Spacer(),
        PopupMenuButton<_FolderSortMode>(
          key: const Key('add-to-folder-sort'),
          tooltip: 'Sort folders',
          initialValue: _folderSortMode,
          onSelected: (value) => setState(() => _folderSortMode = value),
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: _FolderSortMode.newestFirst,
              child: Text('Newest first'),
            ),
            PopupMenuItem(
              value: _FolderSortMode.alphabetical,
              child: Text('A-Z'),
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Text(
              _folderSortMode == _FolderSortMode.newestFirst ? 'Newest' : 'A-Z',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFolders(List<Folder> folders, List<Category> categories) {
    if (folders.isEmpty) return const Center(child: Text('No folders found'));
    if (_groupedFolders) {
      final categoryNames = <String, String>{
        for (final category in categories) category.id: category.name,
      };
      final grouped = <String, List<Folder>>{};
      for (final folder in folders) {
        grouped.putIfAbsent(folder.categoryId, () => <Folder>[]).add(folder);
      }
      final categoryIds = grouped.keys.toList()
        ..sort((a, b) => (categoryNames[a] ?? 'Other')
            .toLowerCase()
            .compareTo((categoryNames[b] ?? 'Other').toLowerCase()));
      return ListView(
        children: [
          for (final categoryId in categoryIds)
            ExpansionTile(
              key: Key('add-to-category-$categoryId'),
              title: Text(categoryNames[categoryId] ?? 'Other'),
              initiallyExpanded: _expandedCategoryId == categoryId,
              onExpansionChanged: (expanded) async {
                setState(() {
                  _expandedCategoryId = expanded ? categoryId : null;
                });
                final prefs = await SharedPreferences.getInstance();
                await prefs.setString(
                  'expandedCategory',
                  _expandedCategoryId ?? '',
                );
              },
              children: [
                for (final folder in grouped[categoryId]!)
                  _buildFolderTile(folder),
              ],
            ),
        ],
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      itemCount: folders.length,
      itemBuilder: (context, index) => _buildFolderTile(folders[index]),
    );
  }

  Widget _buildFolderTile(Folder folder) => CheckboxListTile(
        key: Key('add-to-folder-${folder.id}'),
        dense: true,
        title: Text(folder.name),
        value: _folderDraft.contains(folder.id),
        onChanged: (selected) => setState(() {
          if (selected ?? false) {
            _folderDraft.add(folder.id);
          } else {
            _folderDraft.remove(folder.id);
          }
        }),
      );

  Widget _buildConcepts(List<Concept> concepts) {
    if (_conceptRepository == null) {
      return const Center(child: Text('Concepts are unavailable'));
    }
    final selected =
        concepts.where((concept) => concept.id == _conceptId).firstOrNull;
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('add-to-new-concept'),
            onPressed: _isSaving ? null : _createConcept,
            icon: const Icon(Icons.add),
            label: const Text('New Concept'),
          ),
        ),
        Expanded(
          child: concepts.isEmpty
              ? const Center(child: Text('No Concepts found'))
              : ListView.builder(
                  itemCount: concepts.length,
                  itemBuilder: (context, index) {
                    final concept = concepts[index];
                    return CheckboxListTile(
                      key: Key('add-to-concept-${concept.id}'),
                      dense: true,
                      title: Text(concept.title),
                      value: concept.id == _conceptId,
                      onChanged: (_) => setState(() {
                        _conceptId = concept.id;
                        _tabId = null; // Never infer current/last-active tab.
                      }),
                    );
                  },
                ),
        ),
        if (selected != null)
          FutureBuilder<List<ConceptTab>>(
            future: _conceptRepository!.getTabs(selected.id),
            builder: (context, snapshot) {
              final tabs =
                  List<ConceptTab>.from(snapshot.data ?? const <ConceptTab>[])
                    ..sort((a, b) => a.order != b.order
                        ? a.order.compareTo(b.order)
                        : a.id.compareTo(b.id));
              return DropdownButtonFormField<String?>(
                key: const Key('add-to-concept-tab'),
                initialValue: _tabId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Destination tab'),
                items: [
                  const DropdownMenuItem<String?>(
                      value: null, child: Text('Unassigned')),
                  ...tabs.map((tab) => DropdownMenuItem<String?>(
                      value: tab.id, child: Text(tab.name))),
                ],
                onChanged: (value) => setState(() => _tabId = value),
              );
            },
          ),
      ],
    );
  }

  Future<void> _createConcept() async {
    var title = '';
    final requestedTitle = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('New Concept'),
        content: TextField(
          key: const Key('new-concept-title'),
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Concept name'),
          onChanged: (value) => title = value,
          onSubmitted: (value) {
            final trimmed = value.trim();
            if (trimmed.isNotEmpty) Navigator.of(dialogContext).pop(trimmed);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm-new-concept'),
            onPressed: () {
              final trimmed = title.trim();
              if (trimmed.isNotEmpty) Navigator.of(dialogContext).pop(trimmed);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (requestedTitle == null || !mounted) return;
    setState(() => _isSaving = true);
    try {
      final result = await AddToDestinationCommitter(
        photoRepository: context.read<PhotoBloc>().photoRepository,
        conceptRepository: _conceptRepository,
        idFactory: const Uuid().v4,
      ).createConceptWithPhotos(
        photos: widget.photos,
        title: requestedTitle,
      );
      if (mounted) Navigator.of(context).pop(result);
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not create the Concept.')),
      );
    }
  }

  Future<void> _commit() async {
    final photoBloc = context.read<PhotoBloc>();
    final folderState = context.read<FolderBloc>().state;
    setState(() => _isSaving = true);
    try {
      final committer = AddToDestinationCommitter(
        photoRepository: photoBloc.photoRepository,
        conceptRepository: _conceptRepository,
        idFactory: const Uuid().v4,
      );
      final result = _kind == AddDestinationKind.folders
          ? await committer.addToFolders(
              photos: widget.photos,
              destinationFolderIds: _folderDraft,
              knownFolderIds: folderState is FolderLoaded
                  ? folderState.folders.map((folder) => folder.id).toSet()
                  : const <String>{},
            )
          : await committer.addToConcept(
              photos: widget.photos,
              conceptId: _conceptId!,
              tabId: _tabId,
            );
      if (result.changed) photoBloc.add(LoadPhotos());
      if (mounted) Navigator.of(context).pop(result);
    } catch (_) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not add the selected photos.')),
      );
    }
  }
}
