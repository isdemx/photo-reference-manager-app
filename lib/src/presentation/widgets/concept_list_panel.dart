import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_cover_image.dart';
import 'package:photographers_reference_app/src/presentation/widgets/desktop_context_menu.dart';

/// Compact desktop navigator that keeps sibling Concepts one click away.
class ConceptListPanel extends StatelessWidget {
  const ConceptListPanel({
    super.key,
    required this.concepts,
    required this.activeConceptId,
    required this.onSelect,
    this.onAddConcept,
  });

  final List<Concept> concepts;
  final String activeConceptId;
  final ValueChanged<Concept> onSelect;
  final VoidCallback? onAddConcept;

  Future<void> _showEmptySpaceMenu(
    BuildContext context,
    Offset globalPosition,
  ) async {
    final onAddConcept = this.onAddConcept;
    if (onAddConcept == null) return;
    final selected = await DesktopContextMenu.show<bool>(
      context: context,
      globalPosition: globalPosition,
      semanticLabel: 'Concept list actions',
      items: const <PopupMenuEntry<bool>>[
        PopupMenuItem<bool>(value: true, child: Text('Add concept')),
      ],
    );
    if (selected == true) onAddConcept();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final ordered = List<Concept>.of(concepts)
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return ColoredBox(
      color: colors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.border)),
            ),
            child: Text(
              'Concepts  ${ordered.length}',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onSecondaryTapDown: (details) =>
                  _showEmptySpaceMenu(context, details.globalPosition),
              child: ordered.isEmpty
                  ? Center(
                      child: Text(
                        'No Concepts',
                        style: TextStyle(color: colors.subtle),
                      ),
                    )
                  : ListView.builder(
                      key: const Key('concept-quick-list'),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: ordered.length,
                      itemBuilder: (context, index) {
                        final concept = ordered[index];
                        final selected = concept.id == activeConceptId;
                        return _ConceptListItem(
                          concept: concept,
                          selected: selected,
                          onTap: selected ? null : () => onSelect(concept),
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConceptListItem extends StatelessWidget {
  const _ConceptListItem({
    required this.concept,
    required this.selected,
    required this.onTap,
  });

  final Concept concept;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: concept.title,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Material(
          color: selected
              ? colors.text.withValues(alpha: .08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            key: Key('concept-quick-open-${concept.id}'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: SizedBox(
                      width: 42,
                      height: 42,
                      child: ConceptCoverImage(concept: concept),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          concept.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: colors.text,
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          DateFormat.MMMd().format(concept.updatedAt),
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: colors.subtle,
                                  ),
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    Container(
                      key: const Key('active-concept-indicator'),
                      width: 3,
                      height: 24,
                      decoration: BoxDecoration(
                        color: colors.text,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
