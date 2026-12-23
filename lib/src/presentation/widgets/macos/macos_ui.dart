import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';
import 'package:window_manager/window_manager.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/services/navigation_history_service.dart';

class MacosPalette {
  static Color canvas(BuildContext context) => context.appThemeColors.canvas;
  static Color surface(BuildContext context) => context.appThemeColors.surface;
  static Color surfaceAlt(BuildContext context) =>
      context.appThemeColors.surfaceAlt;
  static Color topBar(BuildContext context) {
    final colors = context.appThemeColors;
    final isLight = Theme.of(context).brightness == Brightness.light;
    if (!isLight) {
      return colors.surfaceAlt;
    }
    return Color.lerp(colors.surfaceAlt, colors.text, 0.14) ??
        colors.surfaceAlt;
  }

  static Color border(BuildContext context) => context.appThemeColors.border;
  static Color subtle(BuildContext context) => context.appThemeColors.subtle;
  static Color text(BuildContext context) => context.appThemeColors.text;
  static Color accent(BuildContext context) => context.appThemeColors.accent;
}

class MacosTypography {
  static TextStyle title(BuildContext context) => TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: MacosPalette.subtle(context),
        letterSpacing: 0.2,
      );

  static TextStyle section(BuildContext context) => TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: MacosPalette.subtle(context),
        letterSpacing: 0.2,
      );

  static TextStyle caption(BuildContext context) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: MacosPalette.subtle(context),
        letterSpacing: 0.2,
      );
}

class MacosTopBar extends StatelessWidget implements PreferredSizeWidget {
  static const double barHeight = 30.0;
  final VoidCallback onToggleSidebar;
  final VoidCallback onOpenNewWindow;
  final VoidCallback onBack;
  final VoidCallback onForward;
  final bool canGoBack;
  final bool canGoForward;
  final VoidCallback onUpload;
  final VoidCallback onAllPhotos;
  final VoidCallback onCollages;
  final VoidCallback? onConcepts;
  final VoidCallback onTags;
  final VoidCallback onSettings;
  final String title;
  final Widget? centerActions;
  final Widget? rightAfterSettings;

  const MacosTopBar({
    super.key,
    required this.onToggleSidebar,
    required this.onOpenNewWindow,
    required this.onBack,
    required this.onForward,
    required this.canGoBack,
    required this.canGoForward,
    required this.onUpload,
    required this.onAllPhotos,
    required this.onCollages,
    this.onConcepts,
    required this.onTags,
    required this.onSettings,
    this.title = 'Library',
    this.centerActions,
    this.rightAfterSettings,
  });

  @override
  Widget build(BuildContext context) {
    final leftInset = _macosLeftInset();
    final navHistory = NavigationHistoryService.instance;
    return SafeArea(
      bottom: false,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: MacosPalette.topBar(context),
          border: Border(
            bottom: BorderSide(
              color: MacosPalette.border(context),
              width: 1,
            ),
          ),
        ),
        child: SizedBox(
          height: barHeight,
          child: Padding(
            padding: EdgeInsets.fromLTRB(leftInset, 4, 14, 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      _TopBarIcon(
                        key: const Key('macos-toggle-sidebar'),
                        icon: Iconsax.sidebar_left,
                        onTap: onToggleSidebar,
                      ),
                      const SizedBox(width: 8),
                      _TopBarIcon(
                        icon: CupertinoIcons.arrow_up_right_square,
                        onTap: onOpenNewWindow,
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<int>(
                        valueListenable: navHistory.revision,
                        builder: (_, __, ___) => _TopBarIcon(
                          icon: Icons.arrow_back_rounded,
                          onTap: onBack,
                          enabled: canGoBack && navHistory.canGoBack(context),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<int>(
                        valueListenable: navHistory.revision,
                        builder: (_, __, ___) => _TopBarIcon(
                          icon: Icons.arrow_forward_rounded,
                          onTap: onForward,
                          enabled: canGoForward && navHistory.canGoForward(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: DragToMoveArea(child: SizedBox.expand()),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(title, style: MacosTypography.title(context)),
                          if (!kReleaseMode) ...[
                            const SizedBox(width: 6),
                            const _BuildBadge(),
                          ],
                          if (centerActions != null) ...[
                            const SizedBox(width: 8),
                            centerActions!,
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Stack(
                    alignment: Alignment.centerRight,
                    children: [
                      const Positioned.fill(
                        child: DragToMoveArea(child: SizedBox.expand()),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _TopBarIcon(icon: Iconsax.add, onTap: onUpload),
                              const SizedBox(width: 4),
                              _TopBarIcon(
                                icon: Iconsax.gallery,
                                onTap: onAllPhotos,
                              ),
                              const SizedBox(width: 4),
                              _TopBarIcon(
                                icon: Iconsax.grid_3,
                                onTap: onCollages,
                              ),
                              if (onConcepts != null) ...[
                                const SizedBox(width: 4),
                                _TopBarIcon(
                                  key: const Key('macos-concepts-action'),
                                  icon: Iconsax.lamp_on,
                                  onTap: onConcepts!,
                                ),
                              ],
                              const SizedBox(width: 4),
                              _TopBarIcon(icon: Iconsax.tag_2, onTap: onTags),
                              const SizedBox(width: 4),
                              _TopBarIcon(
                                icon: Iconsax.setting_2,
                                onTap: onSettings,
                              ),
                              if (rightAfterSettings != null) ...[
                                const SizedBox(width: 4),
                                rightAfterSettings!,
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Size get preferredSize => const Size.fromHeight(barHeight);
}

class _BuildBadge extends StatelessWidget {
  const _BuildBadge();

  @override
  Widget build(BuildContext context) {
    final label = kProfileMode ? 'PROFILE' : 'DEV';
    final color =
        kProfileMode ? const Color(0xFFB7791F) : const Color(0xFFB83232);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: color.withValues(alpha: 0.45),
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _TopBarIcon extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final bool enabled;

  const _TopBarIcon({
    super.key,
    required this.icon,
    required this.onTap,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 24,
        height: 24,
        child: Icon(
          icon,
          size: 15,
          color: enabled
              ? MacosPalette.subtle(context)
              : MacosPalette.subtle(context),
        ),
      ),
    );
  }
}

double _macosLeftInset() {
  if (!kIsWeb && Platform.isMacOS) {
    return 82;
  }
  return 16;
}

class MacosSectionHeader extends StatelessWidget {
  final String title;
  final int? count;
  final bool collapsible;
  final bool expanded;
  final VoidCallback? onToggle;
  final Widget? trailing;

  const MacosSectionHeader({
    super.key,
    required this.title,
    this.count,
    this.collapsible = true,
    this.expanded = true,
    this.onToggle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        InkWell(
          onTap: collapsible ? onToggle : null,
          borderRadius: BorderRadius.circular(8),
          child: Row(
            children: [
              if (collapsible) ...[
                Icon(
                  expanded ? Iconsax.arrow_down_1 : Iconsax.arrow_right_3,
                  size: 14,
                  color: MacosPalette.text(context),
                ),
                const SizedBox(width: 6),
              ],
              Text(title, style: MacosTypography.section(context)),
              if (count != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: MacosPalette.surfaceAlt(context),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    count.toString(),
                    style: MacosTypography.caption(context),
                  ),
                ),
              ],
            ],
          ),
        ),
        const Spacer(),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class MacosSidebar extends StatelessWidget {
  /// Desktop sidebar width (single source of truth for animated rails).
  static const double preferredWidth = 168;

  final VoidCallback onMain;
  final VoidCallback onAllPhotos;
  final VoidCallback onCollages;
  final VoidCallback? onConcepts;
  final VoidCallback onTags;

  const MacosSidebar({
    super.key,
    required this.onMain,
    required this.onAllPhotos,
    required this.onCollages,
    required this.onTags,
    this.onConcepts,
  });

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    if (!(Platform.isMacOS || Platform.isWindows || Platform.isLinux)) {
      return const SizedBox.shrink();
    }

    return Container(
      width: preferredWidth,
      decoration: BoxDecoration(
        color: MacosPalette.surface(context),
        border: Border(
          right: BorderSide(
            color: MacosPalette.border(context),
            width: 1,
          ),
        ),
      ),
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              children: [
                Text('Navigate', style: MacosTypography.section(context)),
                const SizedBox(height: 12),
                _SidebarItem(
                  icon: Iconsax.gallery,
                  label: 'All Photos',
                  onTap: onAllPhotos,
                ),
                _SidebarItem(
                  icon: Iconsax.grid_3,
                  label: 'Collages',
                  onTap: onCollages,
                ),
                if (onConcepts != null)
                  _SidebarItem(
                    icon: Iconsax.lamp_on,
                    label: 'Concepts',
                    onTap: onConcepts!,
                  ),
                _SidebarItem(
                  icon: Iconsax.tag_2,
                  label: 'Tags',
                  onTap: onTags,
                ),
                const SizedBox(height: 24),
                Text('Workspace', style: MacosTypography.section(context)),
                const SizedBox(height: 8),
                Text(
                  'Use Categories and Folders in the main view. Drag files anywhere to import.',
                  style: MacosTypography.caption(context),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              children: [
                Divider(height: 1, color: MacosPalette.border(context)),
                const SizedBox(height: 8),
                _SidebarItem(
                  icon: Iconsax.home,
                  label: 'Main Screen',
                  onTap: onMain,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        child: Row(
          children: [
            Icon(icon, size: 16, color: MacosPalette.text(context)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MacosTypography.caption(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
