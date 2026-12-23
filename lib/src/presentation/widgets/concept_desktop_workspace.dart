import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_workspace_layout.dart';
import 'package:photographers_reference_app/src/services/concept_workspace_preferences.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

class ConceptDesktopWorkspace extends StatefulWidget {
  const ConceptDesktopWorkspace({
    super.key,
    required this.concepts,
    required this.gallery,
    required this.canvas,
    required this.info,
    this.preferences,
    this.foregroundPane = ConceptWorkspacePane.gallery,
    this.toolbarLeadingInset,
    this.chromeBuilder,
  });

  final Widget concepts;
  final Widget gallery;
  final Widget canvas;
  final Widget info;
  final ConceptWorkspacePreferences? preferences;
  final ConceptWorkspacePane foregroundPane;

  /// Test/custom-chrome seam. By default macOS reserves the same leading
  /// title-bar space as [MacosTopBar], keeping controls clear of traffic lights.
  final double? toolbarLeadingInset;

  /// Lets the host place the pane controls in the application's shared
  /// topbar while this widget keeps ownership of persisted layout state.
  ///
  /// The fallback chrome remains useful for isolated widget tests and custom
  /// desktop hosts.
  final Widget Function(
    BuildContext context,
    Widget paneControls,
    Widget workspace,
  )? chromeBuilder;

  @override
  State<ConceptDesktopWorkspace> createState() =>
      _ConceptDesktopWorkspaceState();
}

class _ConceptDesktopWorkspaceState extends State<ConceptDesktopWorkspace> {
  ConceptWorkspaceLayoutState _layout = const ConceptWorkspaceLayoutState();
  ConceptWorkspacePreferences? _preferences;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPreferences());
  }

  Future<void> _loadPreferences() async {
    final preferences =
        widget.preferences ?? await ConceptWorkspacePreferences.create();
    if (!mounted) return;
    setState(() {
      _preferences = preferences;
      _layout = preferences.load();
      if (_layout.visiblePanes.isEmpty) {
        _layout = const ConceptWorkspaceLayoutState();
      }
    });
  }

  void _update(ConceptWorkspaceLayoutState next) {
    if (next.visiblePanes.isEmpty) return;
    setState(() => _layout = next);
    unawaited(_preferences?.save(next));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Builder(builder: (context) {
      final paneControls = _PaneControls(
        layout: _layout,
        onToggle: (pane) {
          final next = _layout.toggle(pane);
          if (identical(next, _layout)) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(
                content: Text(
                  'At least one workspace panel must remain visible',
                ),
              ),
            );
            return;
          }
          _update(next);
        },
      );
      final workspace = ColoredBox(
        key: const Key('concept-workspace-body'),
        color: colors.canvas,
        child: LayoutBuilder(builder: (context, bodyConstraints) {
          // Two panels at their hard minimums technically fit around 620 px,
          // but leave pinned Gallery controls clipped beneath the neighbouring
          // pane. Keep the foreground surface fully usable in that compact
          // band; persisted visibility is untouched and restores on resize.
          final effective = bodyConstraints.maxWidth < 650 &&
                  _layout.isVisible(widget.foregroundPane)
              ? <ConceptWorkspacePane>[widget.foregroundPane]
              : _layout.effectivePanes(
                  bodyConstraints.maxWidth,
                  foreground: widget.foregroundPane,
                );
          const dividerExtent = 10.0;
          final availableForPanes =
              bodyConstraints.maxWidth - dividerExtent * (effective.length - 1);
          final widths = _layout.resolveWidths(
            availableForPanes,
            panes: effective,
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < effective.length; index++) ...[
                SizedBox(
                  key: Key(
                    'concept-workspace-${effective[index].name}-pane',
                  ),
                  width: widths[effective[index]],
                  child: ClipRect(
                    key: Key(
                      'concept-workspace-${effective[index].name}-clip',
                    ),
                    clipBehavior: Clip.hardEdge,
                    child: switch (effective[index]) {
                      ConceptWorkspacePane.concepts => widget.concepts,
                      ConceptWorkspacePane.gallery => widget.gallery,
                      ConceptWorkspacePane.canvas => widget.canvas,
                      ConceptWorkspacePane.info => widget.info,
                    },
                  ),
                ),
                if (index < effective.length - 1)
                  _WorkspaceDivider(
                    key: Key(
                      'concept-workspace-divider-${effective[index].name}-${effective[index + 1].name}',
                    ),
                    leading: effective[index],
                    trailing: effective[index + 1],
                    onDelta: (delta) => _update(
                      _layout.resizeAdjacent(
                        leading: effective[index],
                        trailing: effective[index + 1],
                        delta: delta,
                        availableWidth: availableForPanes,
                        panes: effective,
                      ),
                    ),
                    onReset: () => _update(_layout.restoreDefaults()),
                    keyboardStep: availableForPanes * .02,
                    keyboardLargeStep: availableForPanes * .10,
                  ),
              ],
            ],
          );
        }),
      );
      final chromeBuilder = widget.chromeBuilder;
      if (chromeBuilder != null) {
        return chromeBuilder(context, paneControls, workspace);
      }
      return Column(
        children: [
          _WorkspaceToolbar(
            leadingInset:
                widget.toolbarLeadingInset ?? (isMacOSDesktopPlatform ? 82 : 8),
            controls: paneControls,
          ),
          Expanded(child: workspace),
        ],
      );
    });
  }
}

class _WorkspaceToolbar extends StatelessWidget {
  const _WorkspaceToolbar({
    required this.leadingInset,
    required this.controls,
  });

  final double leadingInset;
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    return Container(
      key: const Key('concept-workspace-toolbar'),
      height: 42,
      padding: const EdgeInsets.only(right: 8),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(bottom: BorderSide(color: colors.border)),
      ),
      child: Row(
        children: [
          SizedBox(
            key: const Key('concept-workspace-toolbar-leading-inset'),
            width: leadingInset,
          ),
          Expanded(child: Center(child: controls)),
          SizedBox(width: leadingInset),
        ],
      ),
    );
  }
}

class _PaneControls extends StatelessWidget {
  const _PaneControls({
    required this.layout,
    required this.onToggle,
  });

  final ConceptWorkspaceLayoutState layout;
  final ValueChanged<ConceptWorkspacePane> onToggle;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const Key('concept-workspace-pane-controls'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final pane in conceptWorkspacePaneOrder)
          _PaneToggle(
            pane: pane,
            selected: layout.isVisible(pane),
            onPressed: () => onToggle(pane),
          ),
      ],
    );
  }
}

class _PaneToggle extends StatelessWidget {
  const _PaneToggle({
    required this.pane,
    required this.selected,
    required this.onPressed,
  });

  final ConceptWorkspacePane pane;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final title = switch (pane) {
      ConceptWorkspacePane.concepts => 'Concepts',
      ConceptWorkspacePane.gallery => 'Gallery',
      ConceptWorkspacePane.canvas => 'Canvas',
      ConceptWorkspacePane.info => 'Info',
    };
    final icon = switch (pane) {
      ConceptWorkspacePane.concepts => Icons.view_list_outlined,
      ConceptWorkspacePane.gallery => Icons.photo_library_outlined,
      ConceptWorkspacePane.canvas => Icons.dashboard_outlined,
      ConceptWorkspacePane.info => Icons.info_outline,
    };
    return Semantics(
      button: true,
      toggled: selected,
      label: '${selected ? 'Hide' : 'Show'} $title',
      child: IconButton(
        key: Key('concept-workspace-toggle-${pane.name}'),
        tooltip: '${selected ? 'Hide' : 'Show'} $title',
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        color: selected ? colors.text : colors.subtle,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _WorkspaceDivider extends StatefulWidget {
  const _WorkspaceDivider({
    super.key,
    required this.leading,
    required this.trailing,
    required this.onDelta,
    required this.onReset,
    required this.keyboardStep,
    required this.keyboardLargeStep,
  });

  final ConceptWorkspacePane leading;
  final ConceptWorkspacePane trailing;
  final ValueChanged<double> onDelta;
  final VoidCallback onReset;
  final double keyboardStep;
  final double keyboardLargeStep;

  @override
  State<_WorkspaceDivider> createState() => _WorkspaceDividerState();
}

class _WorkspaceDividerState extends State<_WorkspaceDivider> {
  final FocusNode _focusNode = FocusNode();
  bool _hovered = false;
  bool _focused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      widget.onReset();
      return KeyEventResult.handled;
    }
    final direction = event.logicalKey == LogicalKeyboardKey.arrowLeft
        ? -1.0
        : event.logicalKey == LogicalKeyboardKey.arrowRight
            ? 1.0
            : null;
    if (direction == null) return KeyEventResult.ignored;
    final step = HardwareKeyboard.instance.isShiftPressed
        ? widget.keyboardLargeStep
        : widget.keyboardStep;
    widget.onDelta(direction * step);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final label =
        'Resize ${widget.leading.name} and ${widget.trailing.name} panels';
    return Semantics(
      label: label,
      focusable: true,
      child: Focus(
        focusNode: _focusNode,
        onFocusChange: (value) => setState(() => _focused = value),
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeColumn,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _focusNode.requestFocus,
            onHorizontalDragUpdate: (details) =>
                widget.onDelta(details.delta.dx),
            onDoubleTap: widget.onReset,
            child: SizedBox(
              width: 10,
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 100),
                  width: _hovered || _focused ? 2 : 1,
                  color: _hovered || _focused ? colors.text : colors.border,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
