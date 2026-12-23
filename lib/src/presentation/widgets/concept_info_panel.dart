import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_cover_image.dart';
import 'package:photographers_reference_app/src/presentation/widgets/shoot_memo.dart';

typedef ConceptInlineSave = Future<void> Function(Concept concept);

/// The trailing desktop inspector for a Concept.
///
/// Metadata is edited in place so the Gallery and Canvas remain visible and
/// retain their state. Creation still uses the full Concept editor.
class ConceptInfoPanel extends StatefulWidget {
  const ConceptInfoPanel({
    super.key,
    required this.concept,
    required this.selectedCount,
    this.onSave,
    this.cover,
    this.memo,
  });

  final Concept concept;
  final int selectedCount;
  final ConceptInlineSave? onSave;
  final Widget? cover;
  final Widget? memo;

  @override
  State<ConceptInfoPanel> createState() => ConceptInfoPanelState();
}

class ConceptInfoPanelState extends State<ConceptInfoPanel> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _title;
  late final TextEditingController _brief;
  late final TextEditingController _notes;
  late final TextEditingController _location;
  DateTime? _shootDate;
  bool _editing = false;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController();
    _brief = TextEditingController();
    _notes = TextEditingController();
    _location = TextEditingController();
    _resetDraft();
  }

  @override
  void didUpdateWidget(covariant ConceptInfoPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_editing && oldWidget.concept != widget.concept) _resetDraft();
  }

  @override
  void dispose() {
    _title.dispose();
    _brief.dispose();
    _notes.dispose();
    _location.dispose();
    super.dispose();
  }

  void _resetDraft() {
    _title.text = widget.concept.title;
    _brief.text = widget.concept.shortBrief;
    _notes.text = widget.concept.shootNotes;
    _location.text = widget.concept.location ?? '';
    _shootDate = widget.concept.shootDate;
    _saveError = null;
  }

  void beginEditing() {
    if (widget.onSave == null || _editing) return;
    _resetDraft();
    setState(() => _editing = true);
  }

  void _cancelEditing() {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    _resetDraft();
    setState(() => _editing = false);
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDate: _shootDate ?? DateTime.now(),
      builder: (context, child) {
        final colors = context.appThemeColors;
        final theme = Theme.of(context);
        return Theme(
          data: theme.copyWith(
            colorScheme: theme.colorScheme.copyWith(
              primary: colors.text,
              onPrimary: colors.surface,
              secondary: colors.subtle,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && mounted) setState(() => _shootDate = picked);
  }

  Future<void> _save() async {
    if (_saving || !(_formKey.currentState?.validate() ?? false)) return;
    final save = widget.onSave;
    if (save == null) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _saveError = null;
    });
    final location = _location.text.trim();
    final updated = widget.concept.copyWith(
      title: _title.text.trim(),
      shortBrief: _brief.text.trim(),
      shootNotes: _notes.text.trim(),
      shootDate: _shootDate,
      clearShootDate: _shootDate == null,
      location: location,
      clearLocation: location.isEmpty,
      updatedAt: DateTime.now(),
    );
    try {
      await save(updated);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _editing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = 'Could not save changes. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return DecoratedBox(
      decoration: BoxDecoration(color: colors.surface),
      child: ListView(
        key: const Key('concept-info-panel'),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        children: [
          _Section(
            title: 'Concept',
            initiallyExpanded: true,
            trailing: widget.onSave == null || _editing
                ? null
                : IconButton(
                    key: const Key('concept-info-edit'),
                    tooltip: 'Edit Concept details',
                    onPressed: beginEditing,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    color: colors.subtle,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 28,
                      height: 28,
                    ),
                  ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              child: _editing ? _buildEditor(context) : _buildReader(context),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: widget.memo ??
                ShootMemoReaderCard(
                  conceptId: widget.concept.id,
                  inlineEditing: true,
                ),
          ),
          if (widget.selectedCount > 0)
            _Section(
              key: const Key('concept-info-selection'),
              title: 'Selection',
              initiallyExpanded: true,
              child: Text(
                widget.selectedCount == 1
                    ? '1 reference selected'
                    : '${widget.selectedCount} references selected',
                style: TextStyle(color: colors.text),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildReader(BuildContext context) {
    final colors = context.appThemeColors;
    final concept = widget.concept;
    return Column(
      key: const Key('concept-info-reader'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              key: const Key('concept-info-cover'),
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 64,
                height: 48,
                child: widget.cover ?? ConceptCoverImage(concept: concept),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                concept.title,
                key: const Key('concept-info-title'),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: colors.text,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
          ],
        ),
        if (concept.shortBrief.trim().isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(concept.shortBrief),
        ],
        if (concept.shootDate != null || concept.location != null) ...[
          const SizedBox(height: 10),
          Text(
            [
              if (concept.shootDate != null)
                DateFormat.yMMMd().format(concept.shootDate!),
              if (concept.location?.trim().isNotEmpty ?? false)
                concept.location!.trim(),
            ].join(' · '),
            style: TextStyle(color: colors.subtle),
          ),
        ],
        if (concept.shootNotes.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            concept.shootNotes.trim(),
            key: const Key('concept-info-shoot-notes'),
            style: TextStyle(color: colors.subtle, height: 1.35),
          ),
        ],
      ],
    );
  }

  Widget _buildEditor(BuildContext context) {
    final colors = context.appThemeColors;
    final theme = Theme.of(context);
    final denseDecoration = InputDecoration(
      isDense: true,
      filled: true,
      fillColor: colors.surfaceAlt,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      labelStyle: TextStyle(color: colors.subtle, fontSize: 11),
      floatingLabelStyle: TextStyle(color: colors.text, fontSize: 11),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(7),
        borderSide: BorderSide(color: colors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(7),
        borderSide: BorderSide(color: colors.subtle),
      ),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(7)),
    );
    return Theme(
      data: theme.copyWith(
        colorScheme: theme.colorScheme.copyWith(
          primary: colors.text,
          onPrimary: colors.surface,
          secondary: colors.subtle,
        ),
        textSelectionTheme: TextSelectionThemeData(
          cursorColor: colors.text,
          selectionColor: colors.text.withValues(alpha: .18),
          selectionHandleColor: colors.text,
        ),
      ),
      child: Form(
        key: _formKey,
        child: Column(
          key: const Key('concept-info-editor'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: const Key('concept-info-title-field'),
              controller: _title,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: denseDecoration.copyWith(labelText: 'Title'),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Title is required'
                  : null,
            ),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('concept-info-brief-field'),
              controller: _brief,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: denseDecoration.copyWith(
                labelText: 'Brief',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const Key('concept-info-notes-field'),
              controller: _notes,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              decoration: denseDecoration.copyWith(
                labelText: 'Shoot notes',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const Key('concept-info-location-field'),
              controller: _location,
              textCapitalization: TextCapitalization.words,
              decoration: denseDecoration.copyWith(
                labelText: 'Location',
                prefixIcon: const Icon(Icons.location_on_outlined, size: 18),
                prefixIconColor: colors.subtle,
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 34,
                  minHeight: 34,
                ),
              ),
            ),
            const SizedBox(height: 6),
            InkWell(
              key: const Key('concept-info-date-field'),
              onTap: _saving ? null : _pickDate,
              borderRadius: BorderRadius.circular(7),
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: colors.surfaceAlt,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.calendar_today_outlined,
                        size: 14, color: colors.subtle),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _shootDate == null
                            ? 'Add shoot date'
                            : DateFormat.yMMMd().format(_shootDate!),
                        style: TextStyle(color: colors.text, fontSize: 13),
                      ),
                    ),
                    if (_shootDate != null)
                      IconButton(
                        tooltip: 'Clear date',
                        onPressed: _saving
                            ? null
                            : () => setState(() => _shootDate = null),
                        icon: const Icon(Icons.close, size: 14),
                        color: colors.subtle,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (_saveError != null) ...[
              const SizedBox(height: 4),
              Text(
                _saveError!,
                key: const Key('concept-info-save-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  key: const Key('concept-info-cancel'),
                  onPressed: _saving ? null : _cancelEditing,
                  style: TextButton.styleFrom(
                    foregroundColor: colors.subtle,
                    textStyle: const TextStyle(fontSize: 12),
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 4),
                OutlinedButton(
                  key: const Key('concept-info-save'),
                  onPressed: _saving ? null : _save,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.text,
                    backgroundColor: colors.surfaceAlt,
                    textStyle: const TextStyle(fontSize: 12),
                    side: BorderSide(color: colors.border),
                    minimumSize: const Size(0, 30),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(_saving ? 'Saving…' : 'Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.initiallyExpanded = false,
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 8),
      minTileHeight: 36,
      dense: true,
      initiallyExpanded: initiallyExpanded,
      iconColor: colors.text,
      collapsedIconColor: colors.subtle,
      shape: Border(bottom: BorderSide(color: colors.border)),
      collapsedShape: Border(bottom: BorderSide(color: colors.border)),
      title: Text(
        title,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      trailing: trailing,
      children: [Align(alignment: Alignment.centerLeft, child: child)],
    );
  }
}
