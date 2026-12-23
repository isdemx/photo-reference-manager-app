import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/screens/concept_detail_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/main_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/upload_screen.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_cover_image.dart';
import 'package:photographers_reference_app/src/presentation/widgets/floating_create_action.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:photographers_reference_app/src/presentation/widgets/settings_dialog.dart';
import 'package:photographers_reference_app/src/presentation/widgets/shoot_memo.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';
import 'package:photographers_reference_app/src/services/navigation_history_service.dart';
import 'package:photographers_reference_app/src/services/window_service.dart';
import 'package:uuid/uuid.dart';

/// C04 entry point for persisted shoot-planning Concepts.
///
/// The reference board itself deliberately lands in C06. This screen owns only
/// Concept list/navigation and the edit surface for the durable fields that
/// already exist in the C02/C03 aggregate.
class ConceptsScreen extends StatefulWidget {
  const ConceptsScreen({super.key, this.embedded = false});

  /// Home keeps Concepts in a content tab, while the standalone route retains
  /// its own app bar and create action.
  final bool embedded;

  @override
  State<ConceptsScreen> createState() => _ConceptsScreenState();
}

class _ConceptsScreenState extends State<ConceptsScreen> {
  static const _prefSidebarOpen = 'macos.sidebar.open';

  ConceptRepository? _repository;
  Future<List<Concept>>? _concepts;
  bool _sidebarOpen = true;

  @override
  void initState() {
    super.initState();
    _loadSidebarPreference();
  }

  Future<void> _loadSidebarPreference() async {
    final preferences = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _sidebarOpen = preferences.getBool(_prefSidebarOpen) ?? true;
    });
  }

  Future<void> _toggleSidebar() async {
    final next = !_sidebarOpen;
    setState(() => _sidebarOpen = next);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_prefSidebarOpen, next);
  }

  void _openSettings() {
    showDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: context.appThemeColors.overlay.withValues(alpha: .7),
      builder: (_) => const SettingsDialog(appVersion: null),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final repository = context.read<ConceptRepository>();
    if (!identical(_repository, repository)) {
      _repository = repository;
      _concepts = repository.getConcepts();
    }
  }

  void _reload() {
    setState(() {
      _concepts = _repository!.getConcepts();
    });
  }

  Future<void> _openEditor([Concept? concept]) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ConceptEditorScreen(concept: concept),
      ),
    );
    if (mounted) _reload();
  }

  Future<void> _openConcept(Concept concept) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ConceptDetailScreen(
          concept: concept,
          editorBuilder: (concept) => ConceptEditorScreen(concept: concept),
          onCreateConcept: _openEditor,
        ),
      ),
    );
    if (mounted) _reload();
  }

  Future<void> _confirmDeleteConcept(Concept concept) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        key: const Key('delete-concept-dialog'),
        title: const Text('Delete Concept?'),
        content: Text(
          'Delete “${concept.title}” and its references? Photos in Gallery will not be deleted.',
        ),
        actions: [
          TextButton(
            key: const Key('cancel-delete-concept'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const Key('confirm-delete-concept'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await _repository!.deleteConcept(concept.id);
      if (!mounted) return;
      _reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Concept deleted.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete this Concept.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = FutureBuilder<List<Concept>>(
      future: _concepts,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return const Center(child: Text('Could not load Concepts.'));
        }
        final concepts = List<Concept>.of(snapshot.data ?? const [])
          ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
        if (concepts.isEmpty) return _EmptyConcepts(onCreate: _openEditor);
        return LayoutBuilder(
          builder: (context, constraints) => ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            itemCount: concepts.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, index) => _ConceptCard(
              concept: concepts[index],
              onTap: () => _openConcept(concepts[index]),
              onLongPress: () => _confirmDeleteConcept(concepts[index]),
            ),
          ),
        );
      },
    );
    if (widget.embedded) {
      final bottomSafeArea = MediaQuery.paddingOf(context).bottom;
      return Stack(
        children: [
          content,
          Positioned(
            right: 16,
            bottom: bottomSafeArea + 16,
            child: FloatingCreateAction(
              key: const Key('create-concept'),
              onPressed: _openEditor,
              label: 'New Concept',
            ),
          ),
        ],
      );
    }
    if (isDesktopPlatform) {
      final navigation = NavigationHistoryService.instance;
      return Scaffold(
        appBar: MacosTopBar(
          onToggleSidebar: _toggleSidebar,
          onOpenNewWindow: () {
            WindowService.openWindow(
              route: '/concepts',
              args: const {},
              title: 'Refma - Concepts',
            );
          },
          onBack: () => navigation.goBack(context),
          onForward: () => navigation.goForward(context),
          canGoBack: true,
          canGoForward: true,
          onUpload: () => Navigator.of(context).push<void>(
            PageRouteBuilder<void>(
              pageBuilder: (_, __, ___) => const UploadScreen(),
              transitionsBuilder: (_, __, ___, child) => child,
            ),
          ),
          onAllPhotos: () => Navigator.pushNamed(context, '/all_photos'),
          onCollages: () => Navigator.pushNamed(context, '/my_collages'),
          onConcepts: () {},
          onTags: () => Navigator.pushNamed(context, '/all_tags'),
          onSettings: _openSettings,
          title: 'Concepts',
        ),
        body: Row(
          children: [
            AnimatedContainer(
              width: _sidebarOpen ? MacosSidebar.preferredWidth : 0,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              child: _sidebarOpen
                  ? MacosSidebar(
                      onMain: () => Navigator.of(context).pushAndRemoveUntil(
                        MaterialPageRoute<void>(
                          builder: (_) => const MainScreen(),
                        ),
                        (_) => false,
                      ),
                      onAllPhotos: () =>
                          Navigator.pushNamed(context, '/all_photos'),
                      onCollages: () =>
                          Navigator.pushNamed(context, '/my_collages'),
                      onConcepts: () {},
                      onTags: () => Navigator.pushNamed(context, '/all_tags'),
                    )
                  : const SizedBox.shrink(),
            ),
            Expanded(
              child: Stack(
                children: [
                  content,
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: FloatingCreateAction(
                      key: const Key('create-concept'),
                      onPressed: _openEditor,
                      label: 'New Concept',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Concepts'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('create-concept'),
        onPressed: _openEditor,
        icon: const Icon(Icons.add),
        label: const Text('New Concept'),
      ),
      body: content,
    );
  }
}

class _EmptyConcepts extends StatelessWidget {
  const _EmptyConcepts({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lightbulb_outline, size: 48, color: colors.subtle),
            const SizedBox(height: 16),
            const Text('Plan a shoot before you arrive.',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              'A Concept keeps its direction, practical details and references together.',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.subtle, height: 1.35),
            ),
            const SizedBox(height: 20),
            OutlinedButton.icon(
              onPressed: onCreate,
              icon: const Icon(Icons.add),
              label: const Text('Create Concept'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConceptCard extends StatelessWidget {
  const _ConceptCard({
    required this.concept,
    required this.onTap,
    required this.onLongPress,
  });

  final Concept concept;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: Key('concept-card-${concept.id}'),
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Ink(
        height: 120,
        decoration: BoxDecoration(
          color: context.appThemeColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.appThemeColors.border),
        ),
        child: Row(
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius:
                    const BorderRadius.horizontal(left: Radius.circular(16)),
                child: ConceptCoverImage(concept: concept),
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      concept.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    if (concept.shortBrief.trim().isNotEmpty) ...[
                      const SizedBox(height: 5),
                      Text(
                        concept.shortBrief,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: context.appThemeColors.subtle, height: 1.25),
                      ),
                    ],
                    const Spacer(),
                    _ConceptMeta(concept: concept),
                  ],
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Icon(Icons.chevron_right),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConceptMeta extends StatelessWidget {
  const _ConceptMeta({required this.concept});

  final Concept concept;

  @override
  Widget build(BuildContext context) {
    final values = <String>[
      if (concept.shootDate != null)
        DateFormat.MMMd().format(concept.shootDate!),
      if (concept.location?.trim().isNotEmpty ?? false)
        concept.location!.trim(),
    ];
    if (values.isEmpty) return const SizedBox.shrink();
    return Text(
      values.join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: context.appThemeColors.subtle),
    );
  }
}

/// The C04 create/edit detail screen. References/tabs are intentionally not
/// rendered here yet; C06 owns their content-first gallery.
class ConceptEditorScreen extends StatefulWidget {
  const ConceptEditorScreen({
    super.key,
    this.concept,
    this.pickCoverFile,
    this.importCoverFile,
    this.pickShootDate,
  });

  final Concept? concept;

  /// Injectable seams keep the platform picker and owned-media failure paths
  /// testable without turning a cover-only import into a Gallery import.
  final Future<String?> Function()? pickCoverFile;
  final Future<ManagedMediaAsset> Function({
    required String conceptId,
    required String sourcePath,
    required ConceptRepository repository,
  })? importCoverFile;
  final Future<DateTime?> Function(BuildContext context, DateTime initialDate)?
      pickShootDate;

  @override
  State<ConceptEditorScreen> createState() => _ConceptEditorScreenState();
}

class _ConceptEditorScreenState extends State<ConceptEditorScreen> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _brief = TextEditingController();
  final _notes = TextEditingController();
  final _location = TextEditingController();
  ConceptRepository? _repository;
  late Concept _concept;
  DateTime? _shootDate;
  bool _saving = false;
  bool _created = false;
  bool _conceptPersisted = false;
  bool _memoDraftLoaded = false;
  bool _memoDraftLoading = false;
  ShootMemo _memoDraft = ShootMemo(blocks: const <ShootMemoBlock>[]);
  List<ConceptChecklistItem> _checklistDraft = <ConceptChecklistItem>[];
  final _originalChecklistIds = <String>{};
  final _checklistTemplateDrafts = <String>{};

  bool get _isNew => widget.concept == null && !_created;

  @override
  void initState() {
    super.initState();
    final original = widget.concept;
    final now = DateTime.now();
    _concept = original ??
        Concept(
          id: const Uuid().v4(),
          title: 'Untitled Concept',
          createdAt: now,
          updatedAt: now,
        );
    _title.text = original?.title ?? '';
    _brief.text = original?.shortBrief ?? '';
    _notes.text = original?.shootNotes ?? '';
    _location.text = original?.location ?? '';
    _shootDate = original?.shootDate;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository ??= context.read<ConceptRepository>();
    if (!_memoDraftLoaded && !_memoDraftLoading) _loadMemoDraft();
  }

  Future<void> _loadMemoDraft() async {
    if (_repository == null) return;
    if (widget.concept == null) {
      _memoDraftLoaded = true;
      return;
    }
    _memoDraftLoading = true;
    try {
      final memo = await _repository!.getConceptMemo(_concept.id);
      final checklist = await _repository!.getConceptChecklist(_concept.id);
      if (!mounted) return;
      setState(() {
        _memoDraft = memo;
        _checklistDraft = checklist;
        _memoDraftLoaded = true;
        _memoDraftLoading = false;
        _originalChecklistIds.addAll(checklist.map((item) => item.id));
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _memoDraftLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('Could not load this Concept memo.'),
        action: SnackBarAction(
          label: 'Retry',
          onPressed: () => _loadMemoDraft(),
        ),
      ));
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _brief.dispose();
    _notes.dispose();
    _location.dispose();
    if (!_created) {
      final draftAssetIds = _memoDraft.blocks
          .map((block) => block.imageSource)
          .whereType<MemoImageSource>()
          .where((source) => source.type == MemoImageSourceType.managedMedia)
          .map((source) => source.sourceId)
          .toSet();
      for (final assetId in draftAssetIds) {
        _repository?.deleteManagedMediaAsset(assetId);
      }
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    final saved = _concept.copyWith(
      title: _title.text.trim(),
      shortBrief: _brief.text.trim(),
      shootNotes: _notes.text.trim(),
      shootDate: _shootDate,
      clearShootDate: _shootDate == null,
      location: _location.text.trim(),
      clearLocation: _location.text.trim().isEmpty,
      updatedAt: DateTime.now(),
    );
    try {
      await _repository!.saveConcept(saved);
      _conceptPersisted = true;
      await _repository!.saveConceptMemo(saved.id, _memoDraft);
      for (var i = 0; i < _checklistDraft.length; i++) {
        final item = _checklistDraft[i];
        await _repository!.saveConceptChecklistItem(ConceptChecklistItem(
            id: item.id,
            conceptId: item.conceptId,
            text: item.text,
            order: i,
            isDone: item.isDone,
            completedAt: item.completedAt));
      }
      final currentChecklistIds =
          _checklistDraft.map((item) => item.id).toSet();
      for (final removedId
          in _originalChecklistIds.difference(currentChecklistIds)) {
        await _repository!.deleteConceptChecklistItem(removedId);
      }
      for (final text in _checklistTemplateDrafts
          .where((text) => _checklistDraft.any((item) => item.text == text))) {
        final now = DateTime.now();
        await _repository!.saveChecklistTemplate(ChecklistTemplate(
            id: const Uuid().v4(), text: text, createdAt: now, updatedAt: now));
      }
      if (!mounted) return;
      setState(() {
        _concept = saved;
        _created = true;
        _saving = false;
      });
      // Save is a completion action, not a draft action: return to the
      // Concept immediately so its changes are visible without a second tap.
      Navigator.of(context).pop();
      return;
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_conceptPersisted
            ? 'Concept saved, but its memo could not be saved. Try Save Concept again.'
            : 'Could not save this Concept.'),
      ));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate() async {
    final initial = _shootDate ?? DateTime.now();
    final result = await (widget.pickShootDate?.call(context, initial) ??
        showDatePicker(
          context: context,
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
          initialDate: initial,
        ));
    if (result != null && mounted) setState(() => _shootDate = result);
  }

  Future<void> _editCover() async {
    if (_isNew) {
      await _save();
      if (!_created || !mounted) return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => _CoverPickerSheet(
        concept: _concept,
        onAutomatic: _useAutomaticCover,
        onPhoneImport: _importPhoneCover,
        onPhoto: (photo) => _setPhotoCover(photo.id),
        onReference: _setReferenceCover,
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _setPhotoCover(String photoId) async {
    await _runCoverAction(() async {
      await _repository!.setManualCover(
        _concept.id,
        ConceptCover.manual(
            source: ConceptCoverSource.photo, sourceId: photoId),
      );
      await _refreshConcept();
    });
  }

  Future<void> _setReferenceCover(String referenceId) async {
    await _runCoverAction(() async {
      await _repository!.setManualCover(
        _concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.conceptReference,
          sourceId: referenceId,
        ),
      );
      await _refreshConcept();
    });
  }

  Future<void> _useAutomaticCover() async {
    await _runCoverAction(() async {
      final current = _concept;
      if (current.cover.mode == ConceptCoverMode.manual &&
          current.cover.source == ConceptCoverSource.managedMedia &&
          current.cover.sourceId != null) {
        await _repository!.deleteManagedMediaAsset(current.cover.sourceId!);
      }
      final reset = current.copyWith(
        cover: const ConceptCover.auto(),
        updatedAt: DateTime.now(),
      );
      await _repository!.saveConcept(reset);
      if (mounted) setState(() => _concept = reset);
    });
  }

  Future<void> _importPhoneCover() async {
    final sourcePath =
        await (widget.pickCoverFile?.call() ?? _pickOneImagePath());
    if (sourcePath == null || !mounted) return;
    await _runCoverAction(() async {
      final imported = await (widget.importCoverFile?.call(
            conceptId: _concept.id,
            sourcePath: sourcePath,
            repository: _repository!,
          ) ??
          ConceptCoverImporter.importFile(
            conceptId: _concept.id,
            sourcePath: sourcePath,
            repository: _repository!,
          ));
      await _repository!.setManualCover(
        _concept.id,
        ConceptCover.manual(
          source: ConceptCoverSource.managedMedia,
          sourceId: imported.id,
        ),
      );
      await _refreshConcept();
    });
  }

  Future<void> _runCoverAction(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not update the cover image.')),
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
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'heic', 'heif', 'webp'],
    );
    return result?.files.singleOrNull?.path;
  }

  Future<void> _refreshConcept() async {
    final saved = await _repository!.getConcept(_concept.id);
    if (saved != null && mounted) setState(() => _concept = saved);
  }

  @override
  Widget build(BuildContext context) {
    final title = _isNew ? 'New Concept' : 'Edit Concept';
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          TextButton(
            key: const Key('save-concept'),
            onPressed: _saving || !_memoDraftLoaded ? null : _save,
            child: Text(_saving
                ? 'Saving…'
                : _memoDraftLoading
                    ? 'Loading…'
                    : 'Save'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          children: [
            GestureDetector(
              key: const Key('edit-concept-cover'),
              onTap: _editCover,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ConceptCoverImage(concept: _concept),
                      Positioned(
                        right: 10,
                        bottom: 10,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.edit_outlined,
                                    size: 16, color: Colors.white),
                                SizedBox(width: 6),
                                Text('Edit cover',
                                    style: TextStyle(color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            TextFormField(
              key: const Key('concept-title'),
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Title',
                hintText: 'e.g. Quiet Motion',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'A title is required.'
                  : null,
            ),
            const SizedBox(height: 14),
            TextFormField(
              key: const Key('concept-brief'),
              controller: _brief,
              textCapitalization: TextCapitalization.sentences,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Brief',
                hintText: 'The direction of this shoot',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 14),
            TextFormField(
              key: const Key('concept-notes'),
              controller: _notes,
              textCapitalization: TextCapitalization.sentences,
              minLines: 3,
              maxLines: 7,
              decoration: const InputDecoration(
                labelText: 'Shoot notes',
                hintText: 'Practical or creative notes for this shoot',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 16),
            if (_memoDraftLoaded)
              ShootMemoReaderCard(
                conceptId: _concept.id,
                isDraft: true,
                draftMemo: _memoDraft,
                draftChecklist: _checklistDraft,
                draftChecklistTemplateTexts: _checklistTemplateDrafts,
                onDraftChanged: (memo, items, checklistTemplateTexts) {
                  final oldAssetIds = _memoDraft.blocks
                      .map((block) => block.imageSource)
                      .whereType<MemoImageSource>()
                      .where((source) =>
                          source.type == MemoImageSourceType.managedMedia)
                      .map((source) => source.sourceId)
                      .toSet();
                  final newAssetIds = memo.blocks
                      .map((block) => block.imageSource)
                      .whereType<MemoImageSource>()
                      .where((source) =>
                          source.type == MemoImageSourceType.managedMedia)
                      .map((source) => source.sourceId)
                      .toSet();
                  for (final removedId in oldAssetIds.difference(newAssetIds)) {
                    _repository?.deleteManagedMediaAsset(removedId);
                  }
                  setState(() {
                    _memoDraft = memo;
                    _checklistDraft = items;
                    _checklistTemplateDrafts
                      ..clear()
                      ..addAll(checklistTemplateTexts);
                  });
                },
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: _memoDraftLoading
                    ? const Center(child: CircularProgressIndicator())
                    : TextButton.icon(
                        onPressed: _loadMemoDraft,
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry loading memo'),
                      ),
              ),
            const SizedBox(height: 22),
            Text('Details', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            ListTile(
              key: const Key('concept-shoot-date'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.calendar_today_outlined),
              title: const Text('Shoot date'),
              subtitle: Text(_shootDate == null
                  ? 'Not set'
                  : DateFormat.yMMMMd().format(_shootDate!)),
              trailing: _shootDate == null
                  ? const Icon(Icons.chevron_right)
                  : IconButton(
                      tooltip: 'Clear date',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() => _shootDate = null),
                    ),
              onTap: _pickDate,
            ),
            TextFormField(
              key: const Key('concept-location'),
              controller: _location,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.location_on_outlined),
                labelText: 'Location',
                hintText: 'Studio, city or meeting point',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CoverPickerSheet extends StatelessWidget {
  const _CoverPickerSheet({
    required this.concept,
    required this.onAutomatic,
    required this.onPhoneImport,
    required this.onPhoto,
    required this.onReference,
  });

  final Concept concept;
  final Future<void> Function() onAutomatic;
  final Future<void> Function() onPhoneImport;
  final Future<void> Function(Photo photo) onPhoto;
  final Future<void> Function(String referenceId) onReference;

  Future<void> _run(
      BuildContext context, Future<void> Function() action) async {
    Navigator.of(context).pop();
    await action();
  }

  @override
  Widget build(BuildContext context) {
    final repository = context.read<ConceptRepository>();
    final photos = conceptPhotosFromContext(context);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.72,
        child: ListView(
          key: const Key('cover-picker-options'),
          children: [
            ListTile(
              leading: const Icon(Icons.auto_awesome),
              title: const Text('Use first reference automatically'),
              onTap: () => _run(context, onAutomatic),
            ),
            ListTile(
              leading: const Icon(Icons.collections_outlined),
              title: const Text('Choose from this Concept'),
              onTap: () async {
                final reference =
                    await _chooseReference(context, repository, photos);
                if (reference != null && context.mounted) {
                  await _run(context, () => onReference(reference.id));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from Refma Gallery'),
              onTap: () async {
                final photo =
                    await _choosePhoto(context, photos, title: 'Choose cover');
                if (photo != null && context.mounted) {
                  await _run(context, () => onPhoto(photo));
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.phone_android_outlined),
              title: const Text('Import from phone'),
              subtitle: const Text('Used only as this Concept cover'),
              onTap: () => _run(context, onPhoneImport),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<ConceptReference?> _chooseReference(
    BuildContext context,
    ConceptRepository repository,
    List<Photo> photos,
  ) async {
    final references = await repository.getReferences(concept.id);
    if (!context.mounted) return null;
    if (references.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This Concept has no references yet.')),
      );
      return null;
    }
    return showModalBottomSheet<ConceptReference>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => ListView(
        shrinkWrap: true,
        children: [
          const ListTile(title: Text('Choose a Concept reference')),
          for (final reference in references)
            ConceptReferenceCoverChoice(
              reference: reference,
              photo: photos
                  .where((photo) => photo.id == reference.photoId)
                  .firstOrNull,
              onSelected: () => Navigator.of(sheetContext).pop(reference),
            ),
        ],
      ),
    );
  }
}

class ConceptReferenceCoverChoice extends StatelessWidget {
  const ConceptReferenceCoverChoice({
    super.key,
    required this.reference,
    required this.photo,
    required this.onSelected,
  });

  final ConceptReference reference;
  final Photo? photo;
  final VoidCallback onSelected;

  bool get _isAvailable {
    if (reference.isOrphaned || photo == null) return false;
    return isConceptPhotoAvailable(photo!);
  }

  @override
  Widget build(BuildContext context) {
    final available = _isAvailable;
    return ListTile(
      enabled: available,
      leading: Icon(
        available ? Icons.image_outlined : Icons.broken_image_outlined,
      ),
      title: Text(photo?.fileName ?? 'Unavailable photo'),
      subtitle: available ? null : const Text('This reference is unavailable'),
      onTap: available ? onSelected : null,
    );
  }
}

Future<Photo?> _choosePhoto(
  BuildContext context,
  List<Photo> photos, {
  required String title,
}) {
  return showModalBottomSheet<Photo>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SizedBox(
      height: 420,
      child: Column(
        children: [
          ListTile(title: Text(title)),
          Expanded(
            child: photos.isEmpty
                ? const Center(child: Text('Your Gallery is empty.'))
                : ListView.builder(
                    itemCount: photos.length,
                    itemBuilder: (_, index) {
                      final photo = photos[index];
                      return GalleryCoverChoice(
                        photo: photo,
                        onSelected: () => Navigator.of(sheetContext).pop(photo),
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
}

class GalleryCoverChoice extends StatelessWidget {
  const GalleryCoverChoice({
    super.key,
    required this.photo,
    required this.onSelected,
  });

  final Photo photo;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) {
    final available = isConceptPhotoAvailable(photo);
    return ListTile(
      enabled: available,
      leading: Icon(
        available ? Icons.image_outlined : Icons.broken_image_outlined,
      ),
      title: Text(photo.fileName),
      subtitle: available ? null : const Text('This photo is unavailable'),
      onTap: available ? onSelected : null,
    );
  }
}

/// Copies a picked image into the C03 owned-media layout. It deliberately
/// does not create a Gallery [Photo], so a cover-only import stays private to
/// its Concept while backup/restore sees the durable asset record.
class ConceptCoverImporter {
  const ConceptCoverImporter._();

  static Future<ManagedMediaAsset> importFile({
    required String conceptId,
    required String sourcePath,
    required ConceptRepository repository,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Cover source does not exist', sourcePath);
    }
    final rawExtension =
        p.extension(sourcePath).replaceFirst('.', '').toLowerCase();
    final extension =
        _safeImageExtensions.contains(rawExtension) ? rawExtension : 'jpg';
    final assetId = const Uuid().v4();
    final relativePath = ManagedMediaLayout.relativePath(
      ownerType: ManagedMediaLayout.conceptCoverOwner,
      ownerId: conceptId,
      assetId: assetId,
      extension: extension,
    );
    final documents = await getApplicationDocumentsDirectory();
    final target = File(p.join(documents.path, relativePath));
    await target.parent.create(recursive: true);
    await source.copy(target.path);
    final asset = ManagedMediaAsset(
      id: assetId,
      owner: ManagedMediaOwner.conceptCover,
      ownerId: conceptId,
      relativePath: relativePath,
      createdAt: DateTime.now(),
    );
    try {
      await repository.saveManagedMediaAsset(asset);
      return asset;
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }

  static const Set<String> _safeImageExtensions = <String>{
    'jpg',
    'jpeg',
    'png',
    'heic',
    'heif',
    'webp',
  };
}
