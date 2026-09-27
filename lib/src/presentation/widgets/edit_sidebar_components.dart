import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

double editSidebarMinimumWidth(double maximumWidth) => maximumWidth / 1.5;

double clampEditSidebarWidth(double width, double maximumWidth) =>
    width.clamp(editSidebarMinimumWidth(maximumWidth), maximumWidth).toDouble();

class ResizableEditSidebar extends StatefulWidget {
  final double maximumWidth;
  final Widget child;
  final ValueChanged<double>? onWidthChanged;

  const ResizableEditSidebar({
    super.key,
    required this.maximumWidth,
    required this.child,
    this.onWidthChanged,
  });

  @override
  State<ResizableEditSidebar> createState() => _ResizableEditSidebarState();
}

class _ResizableEditSidebarState extends State<ResizableEditSidebar> {
  late double _width = widget.maximumWidth;
  bool _hoveringResizeEdge = false;

  @override
  void didUpdateWidget(covariant ResizableEditSidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.maximumWidth != widget.maximumWidth) {
      _width = clampEditSidebarWidth(_width, widget.maximumWidth);
    }
  }

  void _resizeUpdate(DragUpdateDetails details) {
    final nextWidth = clampEditSidebarWidth(
      _width - details.delta.dx,
      widget.maximumWidth,
    );
    if (nextWidth == _width) return;
    setState(() => _width = nextWidth);
    widget.onWidthChanged?.call(nextWidth);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const ValueKey('edit-sidebar-width'),
      width: _width,
      child: Row(
        children: [
          MouseRegion(
            cursor: SystemMouseCursors.resizeLeftRight,
            onEnter: (_) => setState(() => _hoveringResizeEdge = true),
            onExit: (_) => setState(() => _hoveringResizeEdge = false),
            child: GestureDetector(
              key: const ValueKey('edit-sidebar-resize-handle'),
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.start,
              onHorizontalDragUpdate: _resizeUpdate,
              child: SizedBox(
                width: 8,
                child: Center(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: 2,
                    height: _hoveringResizeEdge ? 32 : 20,
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .outlineVariant
                          .withValues(alpha: _hoveringResizeEdge ? 0.8 : 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(child: widget.child),
        ],
      ),
    );
  }
}

class EditMediaInfo extends StatelessWidget {
  final String fileName;
  final String? sizeLabel;
  final String? compressedSizeLabel;
  final List<String> metadata;

  const EditMediaInfo({
    super.key,
    required this.fileName,
    this.sizeLabel,
    this.compressedSizeLabel,
    this.metadata = const [],
  });

  @override
  Widget build(BuildContext context) {
    final textColor = Theme.of(context).colorScheme.onSurface;
    final subtleColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final detailItems = <String>[
      if (sizeLabel != null && sizeLabel!.isNotEmpty)
        compressedSizeLabel == null || compressedSizeLabel!.isEmpty
            ? sizeLabel!
            : '$sizeLabel → $compressedSizeLabel',
      ...metadata.where((item) => item.trim().isNotEmpty),
    ];
    final trimmedName = fileName.trim();
    final displayName = trimmedName.isEmpty ? 'Untitled media' : trimmedName;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: displayName,
            child: Text(
              displayName,
              key: const ValueKey('edit-media-file-name'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: TextStyle(
                color: textColor,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (detailItems.isNotEmpty) ...[
            const SizedBox(height: 2),
            Wrap(
              spacing: 8,
              runSpacing: 2,
              children: [
                for (final item in detailItems)
                  Text(
                    item,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: subtleColor, fontSize: 10.5),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
