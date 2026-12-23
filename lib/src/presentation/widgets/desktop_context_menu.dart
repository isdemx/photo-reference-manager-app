import 'dart:async';

import 'package:flutter/material.dart';

class DesktopContextMenuEntry<T> {
  const DesktopContextMenuEntry.item({
    required this.label,
    required this.value,
    this.enabled = true,
    this.destructive = false,
  })  : children = const [],
        divider = false;

  const DesktopContextMenuEntry.submenu({
    required this.label,
    required this.children,
    this.enabled = true,
  })  : value = null,
        destructive = false,
        divider = false;

  const DesktopContextMenuEntry.divider()
      : label = '',
        value = null,
        enabled = false,
        destructive = false,
        children = const [],
        divider = true;

  final String label;
  final T? value;
  final bool enabled;
  final bool destructive;
  final List<DesktopContextMenuEntry<T>> children;
  final bool divider;

  bool get hasChildren => children.isNotEmpty;
}

/// Shows a compact desktop context menu anchored at the pointer position.
class DesktopContextMenu {
  DesktopContextMenu._();

  static const TextStyle _itemTextStyle = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w400,
    height: 1.05,
    letterSpacing: 0,
  );

  static RelativeRect _menuPosition(
      BuildContext context, Offset globalPosition) {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final origin = overlay.globalToLocal(globalPosition);
    return RelativeRect.fromLTRB(
      origin.dx,
      origin.dy,
      overlay.size.width - origin.dx,
      overlay.size.height - origin.dy,
    );
  }

  static Future<T?> show<T>({
    required BuildContext context,
    required Offset globalPosition,
    required List<PopupMenuEntry<T>> items,
    double? elevation,
    ShapeBorder? shape,
    Color? color,
    String? semanticLabel,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final backgroundColor =
        color ?? (isDark ? const Color(0xF21F1F1F) : scheme.surface);
    final borderColor = isDark
        ? const Color(0xFF4A4A4A)
        : scheme.outlineVariant.withValues(alpha: 0.9);

    return showMenu<T>(
      context: context,
      position: _menuPosition(context, globalPosition),
      items: items,
      elevation: elevation ?? 10,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.18),
      surfaceTintColor: Colors.transparent,
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      constraints: const BoxConstraints(minWidth: 196, maxWidth: 320),
      shape: shape ??
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(color: borderColor, width: 1),
          ),
      color: backgroundColor,
      semanticLabel: semanticLabel,
      popUpAnimationStyle: AnimationStyle.noAnimation,
      requestFocus: false,
    );
  }

  /// Shows a native-style cascading menu. Submenus open on hover and remain
  /// visible beside their parent instead of replacing it.
  static Future<T?> showHierarchical<T>({
    required BuildContext context,
    required Offset globalPosition,
    required List<DesktopContextMenuEntry<T>> entries,
    String? semanticLabel,
  }) {
    final overlay = Overlay.of(context, rootOverlay: true);
    final overlayBox = overlay.context.findRenderObject() as RenderBox;
    final origin = overlayBox.globalToLocal(globalPosition);
    final completer = Completer<T?>();
    late OverlayEntry overlayEntry;

    void close([T? value]) {
      if (!overlayEntry.mounted) return;
      overlayEntry.remove();
      if (!completer.isCompleted) completer.complete(value);
    }

    overlayEntry = OverlayEntry(
      builder: (overlayContext) => _DesktopHierarchicalContextMenu<T>(
        origin: origin,
        overlaySize: overlayBox.size,
        entries: entries,
        semanticLabel: semanticLabel,
        onSelected: close,
        onDismissed: close,
      ),
    );
    overlay.insert(overlayEntry);
    return completer.future;
  }

  static PopupMenuItem<T> item<T>({
    required BuildContext context,
    required T value,
    required String label,
    bool destructive = false,
    bool enabled = true,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final textColor = destructive
        ? scheme.error
        : (theme.popupMenuTheme.textStyle?.color ?? scheme.onSurface);
    final hoverColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : scheme.primary.withValues(alpha: 0.10);

    return PopupMenuItem<T>(
      value: value,
      enabled: enabled,
      height: 28,
      padding: EdgeInsets.zero,
      child: _DesktopContextMenuItemLabel(
        label: label,
        textStyle: _itemTextStyle.copyWith(color: textColor),
        hoverColor: hoverColor,
      ),
    );
  }

  static PopupMenuDivider divider<T>() {
    return const PopupMenuDivider(height: 7);
  }
}

class _DesktopHierarchicalContextMenu<T> extends StatefulWidget {
  const _DesktopHierarchicalContextMenu({
    required this.origin,
    required this.overlaySize,
    required this.entries,
    required this.onSelected,
    required this.onDismissed,
    this.semanticLabel,
  });

  final Offset origin;
  final Size overlaySize;
  final List<DesktopContextMenuEntry<T>> entries;
  final ValueChanged<T?> onSelected;
  final VoidCallback onDismissed;
  final String? semanticLabel;

  @override
  State<_DesktopHierarchicalContextMenu<T>> createState() =>
      _DesktopHierarchicalContextMenuState<T>();
}

class _DesktopHierarchicalContextMenuState<T>
    extends State<_DesktopHierarchicalContextMenu<T>> {
  static const _menuWidth = 208.0;
  static const _rowHeight = 28.0;
  static const _dividerHeight = 7.0;
  static const _menuPadding = 6.0;

  int? _submenuIndex;

  double _heightOf(List<DesktopContextMenuEntry<T>> entries) =>
      _menuPadding * 2 +
      entries.fold<double>(
        0,
        (sum, entry) => sum + (entry.divider ? _dividerHeight : _rowHeight),
      );

  double _offsetBefore(int index) {
    var result = _menuPadding;
    for (var i = 0; i < index; i++) {
      result += widget.entries[i].divider ? _dividerHeight : _rowHeight;
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final rootHeight = _heightOf(widget.entries);
    final rootLeft = widget.origin.dx
        .clamp(8.0, widget.overlaySize.width - _menuWidth - 8.0)
        .toDouble();
    final rootTop = widget.origin.dy
        .clamp(8.0, widget.overlaySize.height - rootHeight - 8.0)
        .toDouble();
    final submenuEntry =
        _submenuIndex == null ? null : widget.entries[_submenuIndex!];
    final submenuHeight =
        submenuEntry == null ? 0.0 : _heightOf(submenuEntry.children);
    final openToRight =
        rootLeft + _menuWidth * 2 - 2 <= widget.overlaySize.width - 8;
    final submenuLeft =
        openToRight ? rootLeft + _menuWidth - 2 : rootLeft - _menuWidth + 2;
    final desiredSubmenuTop = _submenuIndex == null
        ? rootTop
        : rootTop + _offsetBefore(_submenuIndex!);
    final submenuTop = desiredSubmenuTop
        .clamp(8.0, widget.overlaySize.height - submenuHeight - 8.0)
        .toDouble();

    return Semantics(
      label: widget.semanticLabel,
      scopesRoute: true,
      explicitChildNodes: true,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const Key('desktop-context-menu-dismiss-layer'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onDismissed,
              child: const ColoredBox(color: Colors.transparent),
            ),
          ),
          Positioned(
            left: rootLeft,
            top: rootTop,
            width: _menuWidth,
            child: _buildPanel(widget.entries, root: true),
          ),
          if (submenuEntry != null)
            Positioned(
              key: const Key('desktop-context-submenu'),
              left: submenuLeft,
              top: submenuTop,
              width: _menuWidth,
              child: _buildPanel(submenuEntry.children, root: false),
            ),
        ],
      ),
    );
  }

  Widget _buildPanel(
    List<DesktopContextMenuEntry<T>> entries, {
    required bool root,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final backgroundColor = isDark ? const Color(0xF21F1F1F) : scheme.surface;
    final borderColor = isDark
        ? const Color(0xFF4A4A4A)
        : scheme.outlineVariant.withValues(alpha: 0.9);
    return Material(
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: isDark ? 0.45 : 0.18),
      color: backgroundColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: _menuPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < entries.length; index++)
              if (entries[index].divider)
                Divider(height: _dividerHeight, color: borderColor)
              else
                _buildEntry(entries[index], root ? index : null),
          ],
        ),
      ),
    );
  }

  Widget _buildEntry(DesktopContextMenuEntry<T> entry, int? rootIndex) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final textColor = entry.destructive
        ? scheme.error
        : entry.enabled
            ? (theme.popupMenuTheme.textStyle?.color ?? scheme.onSurface)
            : scheme.onSurface.withValues(alpha: .38);
    final hoverColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : scheme.primary.withValues(alpha: 0.10);
    final active = rootIndex != null && _submenuIndex == rootIndex;

    return MouseRegion(
      onEnter: (_) {
        if (rootIndex == null) return;
        setState(() => _submenuIndex = entry.hasChildren ? rootIndex : null);
      },
      child: InkWell(
        key: ValueKey('desktop-context-entry-${entry.label}'),
        onTap: !entry.enabled
            ? null
            : entry.hasChildren
                ? () => setState(() => _submenuIndex = rootIndex)
                : () => widget.onSelected(entry.value),
        hoverColor: hoverColor,
        child: Container(
          height: _rowHeight,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          color: active ? hoverColor : Colors.transparent,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  entry.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DesktopContextMenu._itemTextStyle.copyWith(
                    color: textColor,
                  ),
                ),
              ),
              if (entry.hasChildren)
                Icon(Icons.chevron_right, size: 16, color: textColor),
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopContextMenuItemLabel extends StatefulWidget {
  final String label;
  final TextStyle textStyle;
  final Color hoverColor;

  const _DesktopContextMenuItemLabel({
    required this.label,
    required this.textStyle,
    required this.hoverColor,
  });

  @override
  State<_DesktopContextMenuItemLabel> createState() =>
      _DesktopContextMenuItemLabelState();
}

class _DesktopContextMenuItemLabelState
    extends State<_DesktopContextMenuItemLabel> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        width: double.infinity,
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.centerLeft,
        color: _hovered ? widget.hoverColor : Colors.transparent,
        child: Text(
          widget.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: widget.textStyle,
        ),
      ),
    );
  }
}
