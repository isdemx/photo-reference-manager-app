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
import 'package:photographers_reference_app/src/presentation/widgets/photo_picker_widget.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';
import 'package:uuid/uuid.dart';

/// A Concept-local memo and preparation checklist reader.
class ShootMemoReaderCard extends StatefulWidget {
  const ShootMemoReaderCard({
    super.key,
    required this.conceptId,
    this.repository,
    this.isDraft = false,
    this.draftMemo,
    this.draftChecklist = const <ConceptChecklistItem>[],
    this.draftChecklistTemplateTexts = const <String>{},
    this.onDraftChanged,
    this.inlineEditing = false,
  });

  final String conceptId;
  final ConceptRepository? repository;
  final bool isDraft;
  final ShootMemo? draftMemo;
  final List<ConceptChecklistItem> draftChecklist;
  final Set<String> draftChecklistTemplateTexts;
  final void Function(ShootMemo memo, List<ConceptChecklistItem> items,
      Set<String> checklistTemplateTexts)? onDraftChanged;
  final bool inlineEditing;

  @override
  State<ShootMemoReaderCard> createState() => _ShootMemoReaderCardState();
}

/// Settings entry for the reusable memo and checklist template libraries.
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
      key: const Key('settings-memo-templates'),
      leading: Icon(Icons.sticky_note_2_outlined, color: secondary),
      title: Text(
        'Memo templates',
        style: TextStyle(
          color: primary,
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        'Reusable content and preparation checklist items',
        style: TextStyle(
          color: secondary,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MemoTemplatesScreen(repository: resolvedRepository),
        ),
      ),
    );
  }
}

class _ShootMemoReaderCardState extends State<ShootMemoReaderCard> {
  late ConceptRepository _repository;
  bool _expanded = false;
  bool _editingInline = false;
  late Future<_ConceptMemoData> _data;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _repository = widget.repository ?? context.read<ConceptRepository>();
    _data = _load();
  }

  Future<_ConceptMemoData> _load() async {
    if (widget.isDraft) {
      return _ConceptMemoData(
        widget.draftMemo ?? ShootMemo(blocks: const <ShootMemoBlock>[]),
        widget.draftChecklist,
        checklistTemplateTexts: widget.draftChecklistTemplateTexts,
      );
    }
    final values = await Future.wait<Object>(<Future<Object>>[
      _repository.getConceptMemo(widget.conceptId),
      _repository.getConceptChecklist(widget.conceptId),
    ]);
    return _ConceptMemoData(
      values[0] as ShootMemo,
      values[1] as List<ConceptChecklistItem>,
    );
  }

  Future<void> _openEditor() async {
    if (widget.inlineEditing) {
      setState(() {
        _expanded = true;
        _editingInline = true;
      });
      return;
    }
    final result = await Navigator.of(context).push<_ConceptMemoData>(
      MaterialPageRoute(
        builder: (_) => ConceptMemoEditorScreen(
          conceptId: widget.conceptId,
          repository: _repository,
          isDraft: widget.isDraft,
          draftMemo: widget.draftMemo,
          draftChecklist: widget.draftChecklist,
          draftChecklistTemplateTexts: widget.draftChecklistTemplateTexts,
        ),
      ),
    );
    if (!mounted) return;
    if (widget.isDraft && result != null) {
      widget.onDraftChanged
          ?.call(result.memo, result.checklist, result.checklistTemplateTexts);
      setState(() => _data = Future.value(result));
    } else {
      setState(() => _data = _load());
    }
  }

  void _closeInlineEditor({required bool reload}) {
    if (!mounted) return;
    setState(() {
      _editingInline = false;
      if (reload) _data = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return FutureBuilder<_ConceptMemoData>(
      future: _data,
      builder: (context, snapshot) {
        final data = snapshot.data ??
            _ConceptMemoData(ShootMemo(blocks: const []), const []);
        final memo = data.memo;
        final summary = _summaryFor(memo, data.checklist);
        final pinnedOpen = widget.inlineEditing && isMacOSDesktopPlatform;
        final expanded = pinnedOpen || _expanded;
        return Material(
          key: const Key('shoot-memo-card'),
          color: colors.surface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: colors.border),
          ),
          child: Column(
            children: [
              InkWell(
                key: const Key('toggle-shoot-memo'),
                borderRadius: BorderRadius.vertical(
                  top: const Radius.circular(8),
                  bottom: Radius.circular(expanded ? 0 : 8),
                ),
                onTap: pinnedOpen
                    ? null
                    : () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                  child: Row(
                    children: [
                      Icon(Icons.sticky_note_2_outlined,
                          color: colors.subtle, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Shoot memo',
                                style: TextStyle(
                                    fontSize: 13, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 1),
                            Text(
                              summary,
                              maxLines: expanded ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.subtle,
                                fontSize: 11,
                                height: 1.25,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!pinnedOpen)
                        Icon(
                          expanded ? Icons.expand_less : Icons.expand_more,
                          color: colors.subtle,
                          size: 18,
                        ),
                    ],
                  ),
                ),
              ),
              if (_editingInline)
                ConceptMemoEditorScreen(
                  key: const Key('inline-concept-memo-editor'),
                  conceptId: widget.conceptId,
                  repository: _repository,
                  inline: true,
                  onInlineSaved: () => _closeInlineEditor(reload: true),
                  onInlineCancel: () => _closeInlineEditor(reload: false),
                )
              else if (expanded) ...[
                Divider(height: 1, color: colors.border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (snapshot.connectionState != ConnectionState.done)
                        const Center(child: CircularProgressIndicator())
                      else if (memo.blocks.isEmpty && data.checklist.isEmpty)
                        Text(
                          'Add memo content',
                          style: TextStyle(color: colors.subtle),
                        )
                      else ...[
                        for (final block in memo.blocks)
                          _MemoReadBlock(block: block, repository: _repository),
                        if (data.checklist.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          _ChecklistReader(
                            conceptId: widget.conceptId,
                            repository: _repository,
                            items: data.checklist,
                            isDraft: widget.isDraft,
                            onChanged: () => setState(() {
                              _data = _load();
                            }),
                            onDraftToggle: (item) {
                              final updated =
                                  _copyChecklist(item, isDone: !item.isDone);
                              final items = data.checklist
                                  .map((current) =>
                                      current.id == item.id ? updated : current)
                                  .toList();
                              widget.onDraftChanged?.call(data.memo, items,
                                  data.checklistTemplateTexts);
                              setState(() => _data = Future.value(
                                  _ConceptMemoData(data.memo, items)));
                            },
                          ),
                        ],
                      ],
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          key: const Key('edit-concept-memo'),
                          onPressed: _openEditor,
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          label: Text(
                              memo.blocks.isEmpty && data.checklist.isEmpty
                                  ? 'Add memo content'
                                  : 'Edit'),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.text,
                            textStyle: const TextStyle(fontSize: 12),
                            minimumSize: const Size(0, 28),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            visualDensity: VisualDensity.compact,
                          ),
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

/// Compatibility name kept for callers that opened the old Settings editor.
class ShootMemoEditorScreen extends StatelessWidget {
  const ShootMemoEditorScreen(
      {super.key, this.repository, this.pickMemoFile, this.importMemoFile});
  final ConceptRepository? repository;
  final Future<String?> Function()? pickMemoFile;
  final Future<ManagedMediaAsset> Function(
      {required String sourcePath,
      required ConceptRepository repository})? importMemoFile;
  @override
  Widget build(BuildContext context) =>
      MemoTemplatesScreen(repository: repository);
}

class MemoTemplatesScreen extends StatefulWidget {
  const MemoTemplatesScreen({super.key, this.repository});
  final ConceptRepository? repository;
  @override
  State<MemoTemplatesScreen> createState() => _MemoTemplatesScreenState();
}

class _MemoTemplatesScreenState extends State<MemoTemplatesScreen> {
  late ConceptRepository repository;
  late Future<List<Object>> templates;
  bool _initialized = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    repository = widget.repository ?? context.read<ConceptRepository>();
    templates = _load();
  }

  Future<List<Object>> _load() async => <Object>[
        ...(await repository.getMemoTemplates()),
        ...(await repository.getChecklistTemplates()),
      ];
  Future<void> _reload() async {
    final items = await _load();
    if (!mounted) return;
    setState(() {
      templates = Future<List<Object>>.value(items);
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Memo templates'),
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: colors.border),
        ),
      ),
      body: FutureBuilder<List<Object>>(
        future: templates,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Center(
              child: SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: colors.text,
                ),
              ),
            );
          }
          if (snapshot.hasError) {
            return _RetryState(
                message: 'Could not load templates.', onRetry: _reload);
          }
          final items = snapshot.data ?? const <Object>[];
          final memoItems = items.whereType<MemoTemplate>().toList();
          final checklistItems = items.whereType<ChecklistTemplate>().toList();
          final content = ListView(
            shrinkWrap: isDesktopPlatform,
            padding: EdgeInsets.symmetric(
              horizontal: isDesktopPlatform ? 24 : 16,
              vertical: isDesktopPlatform ? 20 : 16,
            ),
            children: [
              _MemoTemplateSection(
                title: 'Content templates',
                count: memoItems.length,
                actionKey: const Key('add-content-template'),
                onAdd: () async {
                  await Navigator.of(context).push<void>(MaterialPageRoute(
                    builder: (_) => _MemoTemplateEditor(repository: repository),
                  ));
                  await _reload();
                },
                emptyIcon: Icons.notes_outlined,
                emptyTitle: 'No content templates',
                emptyDescription:
                    'Save reusable notes and reference images for new Concepts.',
                children: [
                  for (final template in memoItems)
                    _ContentTemplateRow(
                      template: template,
                      onTap: () async {
                        await Navigator.of(context)
                            .push<void>(MaterialPageRoute(
                          builder: (_) => _MemoTemplateEditor(
                            repository: repository,
                            template: template,
                          ),
                        ));
                        await _reload();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 18),
              _MemoTemplateSection(
                title: 'Checklist item templates',
                count: checklistItems.length,
                actionKey: const Key('add-checklist-template'),
                onAdd: () async {
                  await _editChecklistTemplate(context, repository, null);
                  await _reload();
                },
                emptyIcon: Icons.check_circle_outline,
                emptyTitle: 'No checklist templates',
                emptyDescription:
                    'Create repeatable preparation steps for every shoot.',
                children: [
                  for (final template in checklistItems)
                    _ChecklistTemplateRow(
                      template: template,
                      onTap: () async {
                        await _editChecklistTemplate(
                            context, repository, template);
                        await _reload();
                      },
                      onAction: (action) async {
                        if (action == 'edit') {
                          await _editChecklistTemplate(
                              context, repository, template);
                        } else if (action == 'delete') {
                          await _confirmDelete(
                            context,
                            'Delete checklist template?',
                            'Concepts that already used it will not change.',
                            () =>
                                repository.deleteChecklistTemplate(template.id),
                          );
                        }
                        if (!mounted) return;
                        await _reload();
                      },
                    ),
                ],
              ),
            ],
          );
          if (!isDesktopPlatform) return content;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              key: const Key('memo-templates-compact-content'),
              constraints: const BoxConstraints(maxWidth: 880),
              child: content,
            ),
          );
        },
      ),
    );
  }
}

class _MemoTemplateSection extends StatelessWidget {
  const _MemoTemplateSection({
    required this.title,
    required this.count,
    required this.actionKey,
    required this.onAdd,
    required this.emptyIcon,
    required this.emptyTitle,
    required this.emptyDescription,
    required this.children,
  });

  final String title;
  final int count;
  final Key actionKey;
  final VoidCallback onAdd;
  final IconData emptyIcon;
  final String emptyTitle;
  final String emptyDescription;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            color: colors.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 7),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surfaceAlt,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            child: Text(
                              '$count',
                              style: TextStyle(
                                color: colors.subtle,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    key: actionKey,
                    onPressed: onAdd,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.text,
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Add'),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.border),
            if (children.isEmpty)
              _MemoTemplateEmptyState(
                icon: emptyIcon,
                title: emptyTitle,
                description: emptyDescription,
                onAdd: onAdd,
              )
            else
              for (var index = 0; index < children.length; index++) ...[
                children[index],
                if (index != children.length - 1)
                  Divider(height: 1, indent: 12, color: colors.border),
              ],
          ],
        ),
      ),
    );
  }
}

class _MemoTemplateEmptyState extends StatelessWidget {
  const _MemoTemplateEmptyState({
    required this.icon,
    required this.title,
    required this.description,
    required this.onAdd,
  });

  final IconData icon;
  final String title;
  final String description;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return InkWell(
      onTap: onAdd,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 18, color: colors.subtle),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: colors.text,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(description,
                      style: TextStyle(
                          color: colors.subtle, fontSize: 11, height: 1.3)),
                ],
              ),
            ),
            Icon(Icons.add, size: 16, color: colors.subtle),
          ],
        ),
      ),
    );
  }
}

class _ContentTemplateRow extends StatelessWidget {
  const _ContentTemplateRow({required this.template, required this.onTap});

  final MemoTemplate template;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final photoCount = template.body.blocks
        .where((block) => block.type == ShootMemoBlockType.image)
        .length;
    final textCount = template.body.blocks.length - photoCount;
    final details = <String>[
      if (textCount > 0) '$textCount ${textCount == 1 ? 'note' : 'notes'}',
      if (photoCount > 0) '$photoCount ${photoCount == 1 ? 'photo' : 'photos'}',
    ].join(' · ');
    return InkWell(
      key: Key('memo-template-${template.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceAlt,
                borderRadius: BorderRadius.circular(7),
              ),
              child: SizedBox(
                width: 32,
                height: 32,
                child:
                    Icon(Icons.notes_outlined, size: 16, color: colors.subtle),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(template.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: colors.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                  if (details.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(details,
                        style: TextStyle(color: colors.subtle, fontSize: 11)),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 17, color: colors.subtle),
          ],
        ),
      ),
    );
  }
}

class _ChecklistTemplateRow extends StatelessWidget {
  const _ChecklistTemplateRow({
    required this.template,
    required this.onTap,
    required this.onAction,
  });

  final ChecklistTemplate template;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return InkWell(
      key: Key('checklist-template-${template.id}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: 12, top: 5, bottom: 5),
        child: Row(
          children: [
            Icon(Icons.check_circle_outline, size: 16, color: colors.subtle),
            const SizedBox(width: 9),
            Expanded(
              child: Text(template.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: colors.text, fontSize: 12)),
            ),
            SizedBox(
              width: 34,
              height: 30,
              child: PopupMenuButton<String>(
                tooltip: 'Template actions',
                color: colors.surface,
                iconColor: colors.subtle,
                iconSize: 17,
                padding: EdgeInsets.zero,
                onSelected: onAction,
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('Edit')),
                  PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MemoTemplateEditor extends StatefulWidget {
  const _MemoTemplateEditor({required this.repository, this.template});
  final ConceptRepository repository;
  final MemoTemplate? template;
  @override
  State<_MemoTemplateEditor> createState() => _MemoTemplateEditorState();
}

class _MemoTemplateEditorState extends State<_MemoTemplateEditor> {
  final blocks = <_EditableMemoBlock>[];
  final _templateId = const Uuid().v4();
  final _pendingAssets = <String>{};
  bool _saved = false;
  bool saving = false;
  @override
  void initState() {
    super.initState();
    final template = widget.template;
    if (template == null) {
      blocks.add(_EditableMemoBlock.text(type: ShootMemoBlockType.paragraph));
    } else {
      blocks.addAll(_editableDocumentBlocks(<ShootMemoBlock>[
        ShootMemoBlock.paragraph(
          id: 'template-title-${template.id}',
          text: template.title,
          bold: true,
        ),
        ...template.body.blocks,
      ]));
    }
  }

  @override
  void dispose() {
    for (final block in blocks) {
      block.dispose();
    }
    if (!_saved) {
      for (final id in _pendingAssets) {
        widget.repository.deleteManagedMediaAsset(id);
      }
    }
    super.dispose();
  }

  String get _templateTitle {
    for (final block in blocks) {
      if (block.isImage) continue;
      final text = block.controller.text.trim();
      if (text.isEmpty) continue;
      return text.split(RegExp(r'\n')).first.trim();
    }
    return '';
  }

  ShootMemo _templateBody() {
    var removedTitle = false;
    final result = <ShootMemoBlock>[];
    for (final block in blocks) {
      if (block.isImage) {
        result.add(block.toDomain());
        continue;
      }
      var text = block.controller.text.trim();
      if (text.isEmpty) continue;
      if (!removedTitle) {
        final firstLineEnd = text.indexOf('\n');
        text = firstLineEnd < 0 ? '' : text.substring(firstLineEnd + 1).trim();
        removedTitle = true;
      }
      if (text.isNotEmpty) {
        result.add(ShootMemoBlock.paragraph(
          id: block.id,
          text: text,
          bold: block.bold,
        ));
      }
    }
    return ShootMemo(blocks: result);
  }

  Future<void> _save() async {
    if (_templateTitle.isEmpty) return;
    setState(() => saving = true);
    try {
      final now = DateTime.now();
      final body = _templateBody();
      final old = widget.template;
      await widget.repository.saveMemoTemplate(MemoTemplate(
          id: old?.id ?? _templateId,
          title: _templateTitle,
          body: body,
          createdAt: old?.createdAt ?? now,
          updatedAt: now));
      final referenced = body.blocks
          .map((block) => block.imageSource?.sourceId)
          .whereType<String>()
          .toSet();
      for (final id in _pendingAssets.difference(referenced)) {
        await widget.repository.deleteManagedMediaAsset(id);
        _pendingAssets.remove(id);
      }
      _saved = true;
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) _showError(context, 'Could not save this template.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final actionStyle = OutlinedButton.styleFrom(
      foregroundColor: colors.text,
      side: BorderSide(color: colors.border),
      minimumSize: const Size(0, 30),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.template == null
            ? 'New content template'
            : 'Edit content template'),
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Divider(height: 1, color: colors.border),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              key: const Key('save-memo-template'),
              onPressed: saving || _templateTitle.isEmpty ? null : _save,
              style: TextButton.styleFrom(
                foregroundColor: colors.text,
                disabledForegroundColor: colors.subtle.withValues(alpha: 0.45),
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              child: Text(saving ? 'Saving…' : 'Save'),
            ),
          ),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.symmetric(
              horizontal: isDesktopPlatform ? 24 : 16,
              vertical: isDesktopPlatform ? 20 : 16,
            ),
            children: [
              DecoratedBox(
                key: const Key('memo-template-editor-card'),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Template content',
                        style: TextStyle(
                          color: colors.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Use the first line as the template name, then add the reusable memo.',
                        style: TextStyle(
                          color: colors.subtle,
                          fontSize: 11,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 10),
                      _MemoDocumentEditor(
                        compact: true,
                        blocks: blocks,
                        repository: widget.repository,
                        onTextFocused: (_) {},
                        onRemoveImage: (index) => setState(() {
                          blocks.removeAt(index).dispose();
                        }),
                        onChanged: () => setState(() {}),
                      ),
                      Wrap(
                        key: const Key('memo-template-media-actions'),
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            key: const Key('memo-add-gallery-image'),
                            onPressed: () async {
                              final photos =
                                  await _chooseConceptMemoPhotos(context);
                              if (mounted && photos.isNotEmpty) {
                                setState(() {
                                  blocks.addAll(photos.map(
                                    (photo) => _EditableMemoBlock.image(
                                      MemoImageSource(
                                        type: MemoImageSourceType.photo,
                                        sourceId: photo.id,
                                      ),
                                    ),
                                  ));
                                });
                              }
                            },
                            style: actionStyle,
                            icon: const Icon(Icons.photo_library_outlined,
                                size: 15),
                            label: const Text('Add photo from Gallery'),
                          ),
                          OutlinedButton.icon(
                            key: const Key('memo-import-phone-image'),
                            onPressed: () => _importMemoImage(
                              context,
                              widget.repository,
                              blocks,
                              setState,
                              ownerId:
                                  'template_${widget.template?.id ?? _templateId}',
                              onImported: _pendingAssets.add,
                            ),
                            style: actionStyle,
                            icon: const Icon(Icons.image_outlined, size: 15),
                            label: const Text('Import image'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.template != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: const Key('delete-memo-template'),
                    onPressed: () => _confirmDelete(
                      context,
                      'Delete this template?',
                      'Concepts that already used it will not change.',
                      () async {
                        await widget.repository
                            .deleteMemoTemplate(widget.template!.id);
                        if (context.mounted) Navigator.pop(context);
                      },
                    ),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.subtle,
                      minimumSize: const Size(0, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    icon: const Icon(Icons.delete_outline, size: 14),
                    label: const Text('Delete template'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class ConceptMemoEditorScreen extends StatefulWidget {
  const ConceptMemoEditorScreen(
      {super.key,
      required this.conceptId,
      required this.repository,
      this.isDraft = false,
      this.draftMemo,
      this.draftChecklist = const <ConceptChecklistItem>[],
      this.draftChecklistTemplateTexts = const <String>{},
      this.inline = false,
      this.onInlineSaved,
      this.onInlineCancel});
  final String conceptId;
  final ConceptRepository repository;
  final bool isDraft;
  final ShootMemo? draftMemo;
  final List<ConceptChecklistItem> draftChecklist;
  final Set<String> draftChecklistTemplateTexts;
  final bool inline;
  final VoidCallback? onInlineSaved;
  final VoidCallback? onInlineCancel;
  @override
  State<ConceptMemoEditorScreen> createState() =>
      _ConceptMemoEditorScreenState();
}

class _ConceptMemoEditorScreenState extends State<ConceptMemoEditorScreen> {
  final blocks = <_EditableMemoBlock>[];
  final checklist = <ConceptChecklistItem>[];
  final _initialChecklistIds = <String>{};
  final _pendingAssets = <String>{};
  bool _saved = false;
  bool loading = true, saving = false;
  bool _loadingMemoTemplates = false;
  bool _loadingChecklistTemplates = false;
  final _newItem = TextEditingController();
  final _checklistTemplateTexts = <String>{};
  final _existingChecklistTemplateTexts = <String>{};
  String? _activeTextBlockId;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final memo = widget.isDraft
          ? (widget.draftMemo ?? ShootMemo(blocks: const []))
          : await widget.repository.getConceptMemo(widget.conceptId);
      final items = widget.isDraft
          ? widget.draftChecklist
          : await widget.repository.getConceptChecklist(widget.conceptId);
      final checklistTemplates =
          await widget.repository.getChecklistTemplates();
      if (!mounted) return;
      setState(() {
        blocks.addAll(_editableDocumentBlocks(memo.blocks));
        if (!blocks.any((block) => !block.isImage)) {
          blocks
              .add(_EditableMemoBlock.text(type: ShootMemoBlockType.paragraph));
        }
        _activeTextBlockId = blocks.firstWhere((block) => !block.isImage).id;
        checklist.addAll(items);
        _checklistTemplateTexts.addAll(widget.draftChecklistTemplateTexts);
        _existingChecklistTemplateTexts.addAll(checklistTemplates
            .map((template) => _normalizedChecklistText(template.text)));
        _initialChecklistIds.addAll(items.map((item) => item.id));
        loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  void dispose() {
    _newItem.dispose();
    for (final b in blocks) {
      b.dispose();
    }
    if (!_saved) {
      for (final id in _pendingAssets) {
        widget.repository.deleteManagedMediaAsset(id);
      }
    }
    super.dispose();
  }

  ShootMemo get _memo => ShootMemo(
      blocks: blocks
          .where((b) => b.isImage || b.controller.text.trim().isNotEmpty)
          .map((b) => b.toDomain()));
  Future<void> _pickTemplates() async {
    if (_loadingMemoTemplates) return;
    setState(() => _loadingMemoTemplates = true);
    List<MemoTemplate> templates;
    try {
      templates = await widget.repository.getMemoTemplates();
    } catch (_) {
      if (mounted) setState(() => _loadingMemoTemplates = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Could not load templates.'),
          action: SnackBarAction(label: 'Retry', onPressed: _pickTemplates),
        ));
      }
      return;
    }
    if (mounted) setState(() => _loadingMemoTemplates = false);
    if (!mounted) return;
    if (templates.isEmpty) {
      _showEmptyLibrary(context);
      return;
    }
    final selected = await showDialog<List<String>>(
        context: context,
        builder: (_) => _TemplatePicker<MemoTemplate>(
            title: 'Add from templates',
            items: templates,
            label: (t) => t.title,
            preview: (template) => _MemoTemplatePickerPreview(
                template: template, repository: widget.repository)));
    if (selected == null || selected.isEmpty || !mounted) return;
    for (final id in selected) {
      final template = templates.firstWhere((t) => t.id == id);
      _insertDocumentBlocks(template.body.blocks);
    }
    setState(() {});
  }

  void _insertDocumentBlocks(Iterable<ShootMemoBlock> inserted) {
    final incoming = inserted.toList();
    if (incoming.isEmpty) return;
    final targetIndex = _activeTextBlockIndex();
    final target = blocks[targetIndex];
    final selection = target.controller.selection;
    final start =
        selection.isValid ? selection.start : target.controller.text.length;
    final end =
        selection.isValid ? selection.end : target.controller.text.length;
    final before = target.controller.text
        .substring(0, start.clamp(0, target.controller.text.length));
    final after = target.controller.text
        .substring(end.clamp(0, target.controller.text.length));
    final replacement = <_EditableMemoBlock>[];
    var currentText = before;

    void flushText({bool force = false}) {
      if (!force && currentText.isEmpty) return;
      replacement.add(
          _EditableMemoBlock.text(type: ShootMemoBlockType.paragraph)
            ..controller.text = currentText);
      currentText = '';
    }

    for (final block in incoming) {
      if (block.type == ShootMemoBlockType.image) {
        flushText(force: true);
        replacement.add(_EditableMemoBlock.image(block.imageSource!));
      } else {
        final value = block.text.trim();
        if (value.isEmpty) continue;
        if (currentText.isNotEmpty && !currentText.endsWith('\n')) {
          currentText += '\n\n';
        }
        currentText += value;
      }
    }
    if (after.isNotEmpty &&
        currentText.isNotEmpty &&
        !currentText.endsWith('\n')) {
      currentText += '\n\n';
    }
    currentText += after;
    flushText(force: replacement.isEmpty || replacement.last.isImage);

    target.dispose();
    blocks.replaceRange(targetIndex, targetIndex + 1, replacement);
    final active = replacement.lastWhere((block) => !block.isImage);
    _activeTextBlockId = active.id;
    active.controller.selection = TextSelection.collapsed(
        offset: (active.controller.text.length - after.length)
            .clamp(0, active.controller.text.length));
  }

  int _activeTextBlockIndex() {
    final active = blocks.indexWhere(
        (block) => !block.isImage && block.id == _activeTextBlockId);
    if (active >= 0) return active;
    final lastText = blocks.lastIndexWhere((block) => !block.isImage);
    if (lastText >= 0) return lastText;
    blocks.add(_EditableMemoBlock.text(type: ShootMemoBlockType.paragraph));
    return blocks.length - 1;
  }

  void _insertImage(MemoImageSource source) {
    _insertDocumentBlocks(<ShootMemoBlock>[
      ShootMemoBlock.image(id: const Uuid().v4(), imageSource: source)
    ]);
    setState(() {});
  }

  void _removeDocumentBlock(int index) {
    final removed = blocks.removeAt(index);
    removed.dispose();
    if (index > 0 &&
        index < blocks.length &&
        !blocks[index - 1].isImage &&
        !blocks[index].isImage) {
      final previous = blocks[index - 1];
      final next = blocks.removeAt(index);
      final separator =
          previous.controller.text.isEmpty || next.controller.text.isEmpty
              ? ''
              : '\n\n';
      previous.controller.text += '$separator${next.controller.text}';
      next.dispose();
      _activeTextBlockId = previous.id;
    }
    if (!blocks.any((block) => !block.isImage)) {
      final text = _EditableMemoBlock.text(type: ShootMemoBlockType.paragraph);
      blocks.add(text);
      _activeTextBlockId = text.id;
    }
    setState(() {});
  }

  Future<void> _pickChecklistTemplates() async {
    if (_loadingChecklistTemplates) return;
    setState(() => _loadingChecklistTemplates = true);
    List<ChecklistTemplate> templates;
    try {
      templates = await widget.repository.getChecklistTemplates();
    } catch (_) {
      if (mounted) setState(() => _loadingChecklistTemplates = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Could not load checklist templates.'),
          action: SnackBarAction(
              label: 'Retry', onPressed: _pickChecklistTemplates),
        ));
      }
      return;
    }
    if (mounted) setState(() => _loadingChecklistTemplates = false);
    if (!mounted) return;
    if (templates.isEmpty) {
      _showEmptyLibrary(context);
      return;
    }
    final selected = await showDialog<List<String>>(
        context: context,
        builder: (_) => _TemplatePicker<ChecklistTemplate>(
            title: 'Add checklist templates',
            items: templates,
            label: (t) => t.text));
    if (selected == null || selected.isEmpty) return;
    for (final id in selected) {
      final template = templates.firstWhere((x) => x.id == id);
      checklist.add(
          _localChecklist(widget.conceptId, template.text, checklist.length));
    }
    setState(() {});
  }

  Future<void> _save() async {
    setState(() => saving = true);
    final memo = _memo;
    try {
      final candidateTexts = _checklistTemplateTexts
          .where((text) => checklist.any((item) => item.text == text))
          .toSet();
      if (!widget.isDraft) {
        await widget.repository.saveConceptMemo(widget.conceptId, memo);
        for (var i = 0; i < checklist.length; i++) {
          final item = checklist[i];
          await widget.repository
              .saveConceptChecklistItem(_copyChecklist(item, order: i));
        }
        final currentIds = checklist.map((item) => item.id).toSet();
        for (final removedId in _initialChecklistIds.difference(currentIds)) {
          await widget.repository.deleteConceptChecklistItem(removedId);
        }
        for (final text in candidateTexts) {
          final now = DateTime.now();
          await widget.repository.saveChecklistTemplate(ChecklistTemplate(
              id: const Uuid().v4(),
              text: text,
              createdAt: now,
              updatedAt: now));
        }
      }
      final referenced = memo.blocks
          .map((block) => block.imageSource?.sourceId)
          .whereType<String>()
          .toSet();
      for (final id in _pendingAssets.difference(referenced)) {
        await widget.repository.deleteManagedMediaAsset(id);
        _pendingAssets.remove(id);
      }
      _saved = true;
      if (mounted) {
        if (widget.inline) {
          widget.onInlineSaved?.call();
        } else {
          Navigator.pop(
              context,
              _ConceptMemoData(memo, List.of(checklist),
                  checklistTemplateTexts: candidateTexts));
        }
      }
    } catch (_) {
      if (mounted) {
        _showError(context, 'Could not save this Concept memo. Try again.');
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final compact = widget.inline;
    final contents = <Widget>[
      if (!compact) ...[
        Text('Changes apply only to this Concept',
            style: TextStyle(color: colors.subtle)),
        const SizedBox(height: 18),
      ],
      const _SectionHeading('Memo content'),
      _MemoDocumentEditor(
          compact: compact,
          blocks: blocks,
          repository: widget.repository,
          onTextFocused: (id) => _activeTextBlockId = id,
          onRemoveImage: _removeDocumentBlock,
          onChanged: () => setState(() {})),
      OutlinedButton.icon(
          key: const Key('add-memo-templates'),
          onPressed: _loadingMemoTemplates ? null : _pickTemplates,
          icon: const Icon(Icons.playlist_add, size: 16),
          label:
              Text(_loadingMemoTemplates ? 'Loading…' : 'Add from templates')),
      SizedBox(height: compact ? 6 : 8),
      _MemoAddActions(
          showList: false,
          showText: false,
          onParagraph: () {},
          onList: () {},
          onGallery: () async {
            final photos = await _chooseConceptMemoPhotos(context);
            if (mounted) {
              for (final photo in photos) {
                _insertImage(MemoImageSource(
                  type: MemoImageSourceType.photo,
                  sourceId: photo.id,
                ));
              }
            }
          },
          onPhone: () => _importMemoImage(
              context, widget.repository, blocks, setState,
              ownerId: 'concept_${widget.conceptId}',
              onImported: _pendingAssets.add,
              onInsert: _insertImage)),
      SizedBox(height: compact ? 14 : 24),
      Row(children: [
        const Expanded(child: _SectionHeading('Preparation checklist')),
        Text(
            '${checklist.where((x) => x.isDone).length} of ${checklist.length} ready')
      ]),
      for (var i = 0; i < checklist.length; i++)
        _ChecklistEditRow(
            item: checklist[i],
            saveToTemplates: _isChecklistSavedToTemplates(checklist[i].text),
            saveToTemplatesLocked:
                _isExistingChecklistTemplate(checklist[i].text),
            onSaveToTemplatesChanged: (value) => setState(() {
                  if (value) {
                    _checklistTemplateTexts.add(checklist[i].text);
                  } else {
                    _checklistTemplateTexts.remove(checklist[i].text);
                  }
                }),
            onToggle: () => setState(() => checklist[i] =
                _copyChecklist(checklist[i], isDone: !checklist[i].isDone)),
            onEdit: () async {
              final text = await _textDialog(context,
                  title: 'Edit checklist item',
                  label: 'Checklist item',
                  initial: checklist[i].text);
              if (text != null && text.trim().isNotEmpty) {
                setState(() => checklist[i] =
                    _copyChecklist(checklist[i], text: text.trim()));
              }
            },
            onDelete: () => setState(() => checklist.removeAt(i)),
            onUp: i == 0 ? null : () => _moveChecklist(i, -1),
            onDown:
                i == checklist.length - 1 ? null : () => _moveChecklist(i, 1)),
      TextButton.icon(
          key: const Key('add-checklist-templates'),
          onPressed:
              _loadingChecklistTemplates ? null : _pickChecklistTemplates,
          icon: const Icon(Icons.playlist_add, size: 16),
          label: Text(_loadingChecklistTemplates
              ? 'Loading…'
              : 'Add checklist templates')),
      Row(children: [
        Expanded(
            child: TextField(
                key: const Key('new-checklist-item'),
                controller: _newItem,
                decoration:
                    const InputDecoration(hintText: 'New checklist item'),
                onSubmitted: (_) => _addChecklistFromField())),
        IconButton(
            key: const Key('create-checklist-item'),
            onPressed: _addChecklistFromField,
            icon: const Icon(Icons.add))
      ]),
    ];
    if (widget.inline) {
      final baseTheme = Theme.of(context);
      return Theme(
        data: baseTheme.copyWith(
          textTheme: baseTheme.textTheme.copyWith(
            titleMedium: baseTheme.textTheme.titleMedium?.copyWith(
              color: colors.text,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          colorScheme: baseTheme.colorScheme.copyWith(
            primary: colors.text,
            onPrimary: colors.surface,
            secondary: colors.subtle,
          ),
          inputDecorationTheme: InputDecorationTheme(
            isDense: true,
            filled: true,
            fillColor: colors.surfaceAlt,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            hintStyle: TextStyle(color: colors.subtle, fontSize: 12),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(7),
              borderSide: BorderSide(color: colors.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(7),
              borderSide: BorderSide(color: colors.subtle),
            ),
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
              foregroundColor: colors.text,
              textStyle: const TextStyle(fontSize: 12),
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              visualDensity: VisualDensity.compact,
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.text,
              textStyle: const TextStyle(fontSize: 12),
              side: BorderSide(color: colors.border),
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              visualDensity: VisualDensity.compact,
            ),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              foregroundColor: colors.text,
              backgroundColor: colors.surfaceAlt,
              textStyle: const TextStyle(fontSize: 12),
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              visualDensity: VisualDensity.compact,
            ),
          ),
          iconButtonTheme: IconButtonThemeData(
            style: IconButton.styleFrom(
              foregroundColor: colors.subtle,
              minimumSize: const Size(28, 28),
              padding: const EdgeInsets.all(4),
              visualDensity: VisualDensity.compact,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          child: loading
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  key: const Key('inline-concept-memo-editor-content'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      const Spacer(),
                      TextButton(
                        key: const Key('cancel-concept-memo'),
                        onPressed: saving ? null : widget.onInlineCancel,
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 4),
                      OutlinedButton(
                        key: const Key('save-concept-memo'),
                        onPressed: saving ? null : _save,
                        child: Text(saving ? 'Saving…' : 'Save'),
                      ),
                    ]),
                    const SizedBox(height: 4),
                    ...contents,
                  ],
                ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Shoot memo'), actions: [
        TextButton(
            key: const Key('save-concept-memo'),
            onPressed: loading || saving ? null : _save,
            child: Text(saving ? 'Saving…' : 'Save'))
      ]),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: contents,
            ),
    );
  }

  Future<void> _addChecklistFromField() async {
    final value = _newItem.text.trim();
    if (value.isEmpty) return;
    if (checklist
        .any((item) => item.text.trim().toLowerCase() == value.toLowerCase())) {
      final confirmed = await _confirmDuplicate(context);
      if (!mounted || !confirmed) return;
    }
    _newItem.clear();
    final item = _localChecklist(widget.conceptId, value, checklist.length);
    checklist.add(item);
    setState(() {});
  }

  bool _isExistingChecklistTemplate(String text) =>
      _existingChecklistTemplateTexts.contains(_normalizedChecklistText(text));

  bool _isChecklistSavedToTemplates(String text) =>
      _isExistingChecklistTemplate(text) ||
      _checklistTemplateTexts.contains(text);

  void _moveChecklist(int index, int delta) {
    final next = index + delta;
    setState(() {
      checklist.insert(next, checklist.removeAt(index));
      for (var i = 0; i < checklist.length; i++) {
        checklist[i] = _copyChecklist(checklist[i], order: i);
      }
    });
  }
}

class _ConceptMemoData {
  const _ConceptMemoData(this.memo, this.checklist,
      {this.checklistTemplateTexts = const <String>{}});
  final ShootMemo memo;
  final List<ConceptChecklistItem> checklist;
  final Set<String> checklistTemplateTexts;
}

class _ChecklistReader extends StatelessWidget {
  const _ChecklistReader(
      {required this.conceptId,
      required this.repository,
      required this.items,
      required this.isDraft,
      required this.onChanged,
      required this.onDraftToggle});
  final String conceptId;
  final ConceptRepository repository;
  final List<ConceptChecklistItem> items;
  final bool isDraft;
  final VoidCallback onChanged;
  final void Function(ConceptChecklistItem item) onDraftToggle;
  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(
            'Preparation checklist · ${items.where((x) => x.isDone).length} of ${items.length} ready',
            style: const TextStyle(fontWeight: FontWeight.w700)),
        for (final item in items)
          CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: item.isDone,
              title: Text(item.text),
              onChanged: (value) async {
                if (value == null) return;
                if (isDraft) {
                  onDraftToggle(item);
                  return;
                }
                await repository.saveConceptChecklistItem(
                    _copyChecklist(item, isDone: value));
                onChanged();
              })
      ]);
}

class _ChecklistEditRow extends StatelessWidget {
  const _ChecklistEditRow(
      {required this.item,
      required this.saveToTemplates,
      required this.saveToTemplatesLocked,
      required this.onSaveToTemplatesChanged,
      required this.onToggle,
      required this.onEdit,
      required this.onDelete,
      this.onUp,
      this.onDown});
  final ConceptChecklistItem item;
  final bool saveToTemplates;
  final bool saveToTemplatesLocked;
  final ValueChanged<bool> onSaveToTemplatesChanged;
  final VoidCallback onToggle, onEdit, onDelete;
  final VoidCallback? onUp, onDown;
  @override
  Widget build(BuildContext context) => Column(children: [
        Row(children: [
          Checkbox(value: item.isDone, onChanged: (_) => onToggle()),
          Expanded(
              child: InkWell(
                  onTap: onEdit,
                  child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(item.text)))),
          IconButton(
              tooltip: 'Move up',
              onPressed: onUp,
              icon: const Icon(Icons.keyboard_arrow_up)),
          IconButton(
              tooltip: 'Move down',
              onPressed: onDown,
              icon: const Icon(Icons.keyboard_arrow_down)),
          IconButton(
              tooltip: 'Delete item',
              onPressed: onDelete,
              icon: const Icon(Icons.close))
        ]),
        CheckboxListTile(
            key: Key('save-checklist-template-${item.id}'),
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: const EdgeInsets.only(left: 36),
            controlAffinity: ListTileControlAffinity.leading,
            value: saveToTemplates,
            title: Text(saveToTemplatesLocked
                ? 'Saved in templates'
                : 'Save to templates'),
            onChanged: saveToTemplatesLocked
                ? null
                : (value) => onSaveToTemplatesChanged(value ?? false)),
      ]);
}

class _TemplatePicker<T extends Object> extends StatefulWidget {
  const _TemplatePicker(
      {required this.title,
      required this.items,
      required this.label,
      this.preview});
  final String title;
  final List<T> items;
  final String Function(T) label;
  final Widget Function(T)? preview;
  @override
  State<_TemplatePicker<T>> createState() => _TemplatePickerState<T>();
}

class _TemplatePickerState<T extends Object> extends State<_TemplatePicker<T>> {
  final selected = <int>{};
  @override
  Widget build(BuildContext context) => AlertDialog(
          title: Text(widget.title),
          content: SizedBox(
              width: 420,
              child: ListView(shrinkWrap: true, children: [
                for (var i = 0; i < widget.items.length; i++)
                  if (widget.preview == null)
                    CheckboxListTile(
                        value: selected.contains(i),
                        title: Text(widget.label(widget.items[i])),
                        onChanged: (v) => setState(() =>
                            v == true ? selected.add(i) : selected.remove(i)))
                  else
                    ExpansionTile(
                        key: Key(
                            'template-preview-${_templateId(widget.items[i])}'),
                        leading: Checkbox(
                            key: Key(
                                'template-select-${_templateId(widget.items[i])}'),
                            value: selected.contains(i),
                            onChanged: (v) => setState(() => v == true ? selected.add(i) : selected.remove(i))),
                        title: Text(widget.label(widget.items[i])),
                        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        children: [widget.preview!(widget.items[i])])
              ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel')),
            FilledButton(
                key: const Key('template-picker-add'),
                onPressed: selected.isEmpty
                    ? null
                    : () => Navigator.pop(
                        context,
                        selected
                            .map((i) => _templateId(widget.items[i]))
                            .toList()),
                child: Text('Add ${selected.length}'))
          ]);
}

class _MemoTemplatePickerPreview extends StatelessWidget {
  const _MemoTemplatePickerPreview(
      {required this.template, required this.repository});

  final MemoTemplate template;
  final ConceptRepository repository;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (template.body.blocks.isEmpty)
            Text('No content',
                style: TextStyle(color: context.appThemeColors.subtle)),
          for (final block in template.body.blocks)
            if (block.type == ShootMemoBlockType.image)
              _MemoImageReadBlock(
                  source: block.imageSource!, repository: repository)
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  block.type == ShootMemoBlockType.list
                      ? '• ${block.text}'
                      : block.text,
                  style: TextStyle(
                      height: 1.35,
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
        ],
      );
}

class _MemoAddActions extends StatelessWidget {
  const _MemoAddActions({
    this.showList = true,
    this.showText = true,
    required this.onParagraph,
    required this.onList,
    required this.onGallery,
    required this.onPhone,
  });

  final bool showList;
  final bool showText;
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
        if (showText && showList)
          OutlinedButton.icon(
            key: const Key('memo-add-paragraph'),
            onPressed: onParagraph,
            icon: const Icon(Icons.notes, size: 18),
            label: const Text('Paragraph'),
          ),
        if (showText)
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

class _MemoDocumentEditor extends StatelessWidget {
  const _MemoDocumentEditor({
    this.compact = false,
    required this.blocks,
    required this.repository,
    required this.onTextFocused,
    required this.onRemoveImage,
    required this.onChanged,
  });

  final bool compact;
  final List<_EditableMemoBlock> blocks;
  final ConceptRepository repository;
  final ValueChanged<String> onTextFocused;
  final ValueChanged<int> onRemoveImage;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Container(
      key: const Key('memo-document-editor'),
      margin: EdgeInsets.only(bottom: compact ? 6 : 10),
      padding: EdgeInsets.all(compact ? 8 : 12),
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(compact ? 8 : 12),
        color: colors.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < blocks.length; i++)
            if (blocks[i].isImage)
              Stack(
                key: Key('memo-block-${blocks[i].id}'),
                children: [
                  _MemoImageReadBlock(
                      source: blocks[i].source!, repository: repository),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: IconButton.filledTonal(
                      tooltip: 'Remove image',
                      onPressed: () => onRemoveImage(i),
                      icon: const Icon(Icons.close, size: 18),
                    ),
                  ),
                ],
              )
            else
              TextField(
                key: Key('memo-text-${blocks[i].id}'),
                controller: blocks[i].controller,
                minLines: blocks.length == 1 ? (compact ? 3 : 7) : 2,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  hintText: 'Write a memo…',
                ),
                onTap: () => onTextFocused(blocks[i].id),
                onChanged: (_) {
                  onTextFocused(blocks[i].id);
                  onChanged();
                },
              ),
        ],
      ),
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

  _EditableMemoBlock.fromBlock(ShootMemoBlock block, {bool newId = false})
      : id = newId ? const Uuid().v4() : block.id,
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

List<_EditableMemoBlock> _editableDocumentBlocks(
    Iterable<ShootMemoBlock> source) {
  final result = <_EditableMemoBlock>[];
  var textParts = <String>[];

  void flushText() {
    if (textParts.isEmpty) return;
    result.add(_EditableMemoBlock.text(type: ShootMemoBlockType.paragraph)
      ..controller.text = textParts.join('\n\n'));
    textParts = <String>[];
  }

  for (final block in source) {
    if (block.type == ShootMemoBlockType.image) {
      flushText();
      result.add(_EditableMemoBlock.fromBlock(block));
    } else if (block.text.trim().isNotEmpty) {
      textParts.add(block.text.trim());
    }
  }
  flushText();
  return result;
}

String _normalizedChecklistText(String text) => text.trim().toLowerCase();

String _summaryFor(ShootMemo memo, List<ConceptChecklistItem> checklist) {
  final text = memo.blocks
      .where((block) =>
          block.type != ShootMemoBlockType.image &&
          block.text.trim().isNotEmpty)
      .map((block) => block.text.trim())
      .join(' · ');
  final checklistProgress = checklist.isEmpty
      ? null
      : '${checklist.where((item) => item.isDone).length} of ${checklist.length} ready';
  if (text.isNotEmpty) {
    return checklistProgress == null ? text : '$text · $checklistProgress';
  }
  if (memo.blocks.any((block) => block.type == ShootMemoBlockType.image)) {
    return checklistProgress == null
        ? 'Contains reference images'
        : 'Contains reference images · $checklistProgress';
  }
  if (checklistProgress != null) return checklistProgress;
  return 'Add memo content';
}

String _templateId(Object item) => switch (item) {
      MemoTemplate value => value.id,
      ChecklistTemplate value => value.id,
      _ => throw ArgumentError.value(item, 'item'),
    };

ConceptChecklistItem _localChecklist(
        String conceptId, String text, int order) =>
    ConceptChecklistItem(
      id: const Uuid().v4(),
      conceptId: conceptId,
      text: text,
      order: order,
      isDone: false,
    );

ConceptChecklistItem _copyChecklist(
  ConceptChecklistItem item, {
  String? text,
  int? order,
  bool? isDone,
}) =>
    ConceptChecklistItem(
      id: item.id,
      conceptId: item.conceptId,
      text: text ?? item.text,
      order: order ?? item.order,
      isDone: isDone ?? item.isDone,
      completedAt: isDone == null
          ? item.completedAt
          : isDone
              ? DateTime.now()
              : null,
    );

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Text(title,
      style: Theme.of(context)
          .textTheme
          .titleMedium
          ?.copyWith(fontWeight: FontWeight.w700));
}

class _RetryState extends StatelessWidget {
  const _RetryState({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Center(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          border: Border.all(color: colors.border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(message, style: TextStyle(color: colors.subtle, fontSize: 12)),
            const SizedBox(height: 6),
            TextButton(
              onPressed: onRetry,
              style: _memoTextButtonStyle(context),
              child: const Text('Retry'),
            ),
          ]),
        ),
      ),
    );
  }
}

Future<void> _editChecklistTemplate(BuildContext context,
    ConceptRepository repository, ChecklistTemplate? template) async {
  final text = await _textDialog(context,
      title: template == null
          ? 'New checklist template'
          : 'Edit checklist template',
      label: 'Checklist item',
      initial: template?.text);
  if (text == null || text.trim().isEmpty) return;
  final now = DateTime.now();
  await repository.saveChecklistTemplate(ChecklistTemplate(
      id: template?.id ?? const Uuid().v4(),
      text: text.trim(),
      createdAt: template?.createdAt ?? now,
      updatedAt: now));
}

Future<String?> _textDialog(BuildContext context,
    {required String title, required String label, String? initial}) async {
  var value = initial ?? '';
  final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final colors = dialogContext.appThemeColors;
        return AlertDialog(
          backgroundColor: colors.surface,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(24),
          titlePadding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
          contentPadding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          actionsPadding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
          title: Text(title,
              style: TextStyle(
                  color: colors.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
          content: SizedBox(
            width: 360,
            child: TextFormField(
              initialValue: value,
              onChanged: (next) => value = next,
              autofocus: true,
              style: TextStyle(color: colors.text, fontSize: 13),
              decoration: InputDecoration(
                labelText: label,
                labelStyle: TextStyle(color: colors.subtle, fontSize: 12),
                floatingLabelStyle: TextStyle(color: colors.text, fontSize: 12),
                filled: true,
                fillColor: colors.surfaceAlt,
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide(color: colors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(7),
                  borderSide: BorderSide(color: colors.text),
                ),
              ),
              onFieldSubmitted: (submitted) =>
                  Navigator.pop(dialogContext, submitted),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              style: _memoTextButtonStyle(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, value),
              style: _memoFilledButtonStyle(dialogContext),
              child: const Text('Save'),
            ),
          ],
        );
      });
  return result;
}

Future<bool> _confirmDuplicate(BuildContext context) async =>
    await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
                title: const Text('Similar checklist item'),
                content: const Text(
                    'This exact item is already in the checklist. Add another copy?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialogContext, false),
                      style: _memoTextButtonStyle(dialogContext),
                      child: const Text('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialogContext, true),
                      style: _memoFilledButtonStyle(dialogContext),
                      child: const Text('Add anyway'))
                ])) ??
    false;

void _showError(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

Future<void> _showEmptyLibrary(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) =>
        AlertDialog(
            title: const Text('No templates yet'),
            content:
                const Text('Create a template in Settings → Memo templates.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('OK'))
            ]));

Future<void> _confirmDelete(BuildContext context, String title, String message,
    Future<void> Function() onDelete) async {
  final yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) =>
          AlertDialog(title: Text(title), content: Text(message), actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                style: _memoTextButtonStyle(dialogContext),
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                style: _memoFilledButtonStyle(dialogContext),
                child: const Text('Delete'))
          ]));
  if (yes == true) await onDelete();
}

ButtonStyle _memoTextButtonStyle(BuildContext context) {
  final colors = context.appThemeColors;
  return TextButton.styleFrom(
    foregroundColor: colors.text,
    minimumSize: const Size(0, 28),
    padding: const EdgeInsets.symmetric(horizontal: 9),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
  );
}

ButtonStyle _memoFilledButtonStyle(BuildContext context) {
  final colors = context.appThemeColors;
  return FilledButton.styleFrom(
    backgroundColor: colors.text,
    foregroundColor: colors.surface,
    disabledBackgroundColor: colors.surfaceAlt,
    disabledForegroundColor: colors.subtle,
    minimumSize: const Size(0, 28),
    padding: const EdgeInsets.symmetric(horizontal: 10),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
  );
}

Future<void> _importMemoImage(
    BuildContext context,
    ConceptRepository repository,
    List<_EditableMemoBlock> blocks,
    void Function(void Function()) setState,
    {String ownerId = 'global',
    void Function(String id)? onImported,
    void Function(MemoImageSource source)? onInsert}) async {
  String? sourcePath;
  if (isMobilePlatform) {
    sourcePath =
        (await ImagePicker().pickImage(source: ImageSource.gallery))?.path;
  } else {
    final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: _safeImageExtensions.toList());
    sourcePath = result?.files.singleOrNull?.path;
  }
  if (sourcePath == null || !context.mounted) return;
  try {
    final asset = await ShootMemoMediaImporter.importFile(
        sourcePath: sourcePath, repository: repository, ownerId: ownerId);
    if (!context.mounted) {
      await repository.deleteManagedMediaAsset(asset.id);
      return;
    }
    onImported?.call(asset.id);
    final source = MemoImageSource(
        type: MemoImageSourceType.managedMedia, sourceId: asset.id);
    if (onInsert != null) {
      onInsert(source);
    } else {
      setState(() => blocks.add(_EditableMemoBlock.image(source)));
    }
  } catch (_) {
    if (context.mounted) _showError(context, 'Could not import this image.');
  }
}

List<Photo> _photosFromContext(BuildContext context) {
  try {
    final state = context.read<PhotoBloc>().state;
    return state is PhotoLoaded ? state.photos : const <Photo>[];
  } on ProviderNotFoundException {
    return const <Photo>[];
  }
}

/// Opens the same visual, filterable and multi-select picker used by the main
/// Gallery. Selecting an existing [Photo] only creates memo image blocks; it
/// does not import, duplicate, or otherwise mutate the Concept Gallery.
Future<List<Photo>> _chooseConceptMemoPhotos(BuildContext context) async {
  final selected = await showModalBottomSheet<List<Photo>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => FractionallySizedBox(
      key: const Key('memo-photo-picker-sheet'),
      widthFactor: 1,
      heightFactor: 1,
      child: DraggablePhotoPickerSheet(
        onPhotoSelected: (result) =>
            Navigator.of(sheetContext).pop(<Photo>[result.photo]),
        onMultiSelectDone: (results) => Navigator.of(sheetContext).pop(
          results.map((result) => result.photo).toList(growable: false),
        ),
      ),
    ),
  );
  return selected ?? const <Photo>[];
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
    String ownerId = ManagedMediaAsset.globalShootMemoOwnerId,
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
      ownerId: ownerId,
      assetId: assetId,
      extension: extension,
    );
    final documents =
        documentsDirectory ?? await getApplicationDocumentsDirectory();
    final target = File(p.join(documents.path, relativePath));
    final asset = ManagedMediaAsset(
      id: assetId,
      owner: ManagedMediaOwner.shootMemo,
      ownerId: ownerId,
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
