import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:iconsax/iconsax.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:photographers_reference_app/src/presentation/bloc/collage_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/session_bloc.dart';
import 'package:photographers_reference_app/src/presentation/screens/upload_screen.dart';
import 'package:photographers_reference_app/src/presentation/widgets/macos/macos_ui.dart';
import 'package:photographers_reference_app/src/presentation/screens/main_screen.dart';
import 'package:photographers_reference_app/src/presentation/widgets/settings_dialog.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';
import 'package:photographers_reference_app/src/services/navigation_history_service.dart';
import 'package:photographers_reference_app/src/services/window_service.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

class MyCollagesScreen extends StatefulWidget {
  const MyCollagesScreen({Key? key}) : super(key: key);

  @override
  State<MyCollagesScreen> createState() => _MyCollagesScreenState();
}

class _MyCollagesScreenState extends State<MyCollagesScreen> {
  static const _prefSidebarOpen = 'macos.sidebar.open';

  final _dateFormat = DateFormat('yyyy-MM-dd HH:mm');
  String? _supportDirPath;

  // Ширина превью (вся карточка тянется по высоте за счёт пропорции картинки).
  double _tileWidth = 160;
  static const double _minTileWidth = 120;
  static const double _maxTileWidth = 360;
  bool _sidebarOpen = true;
  final _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _searchQuery = '';

  bool get _isDesktop => isDesktopPlatform;

  @override
  void initState() {
    super.initState();
    _loadSidebarPref();
    _loadSupportDir();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      setState(() => _searchQuery = value.trim().toLowerCase());
    });
  }

  Future<void> _loadSidebarPref() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _sidebarOpen = prefs.getBool(_prefSidebarOpen) ?? true;
    });
  }

  Future<void> _toggleSidebar() async {
    final next = !_sidebarOpen;
    setState(() {
      _sidebarOpen = next;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefSidebarOpen, next);
  }

  void _openSettings() {
    showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: context.appThemeColors.overlay.withValues(alpha: 0.7),
      builder: (_) => const SettingsDialog(appVersion: null),
    );
  }

  Future<void> _loadSupportDir() async {
    final dir = await getApplicationSupportDirectory();
    if (!mounted) return;
    setState(() => _supportDirPath = dir.path);
  }

  String? _resolvePreviewPath(String collageId, String? previewPath) {
    if (previewPath != null &&
        previewPath.isNotEmpty &&
        File(previewPath).existsSync()) {
      return previewPath;
    }
    if (_supportDirPath == null) return null;

    final fallback = p.join(
      _supportDirPath!,
      'collages',
      'previews',
      'collage_$collageId.png',
    );
    if (File(fallback).existsSync()) {
      return fallback;
    }

    if (previewPath != null && previewPath.isNotEmpty) {
      final base = p.basename(previewPath);
      final byName = p.join(
        _supportDirPath!,
        'collages',
        'previews',
        base,
      );
      if (File(byName).existsSync()) {
        return byName;
      }
    }

    return null;
  }

  PreferredSizeWidget _desktopTopBar() {
    final navHistory = NavigationHistoryService.instance;
    final useSecondRow = MediaQuery.sizeOf(context).width < 900;
    final topBar = MacosTopBar(
      onToggleSidebar: _toggleSidebar,
      onOpenNewWindow: () {
        WindowService.openWindow(
          route: '/my_collages',
          args: {},
          title: 'Refma - Collages',
        );
      },
      onBack: () => navHistory.goBack(context),
      onForward: () => navHistory.goForward(context),
      canGoBack: true,
      canGoForward: true,
      onUpload: () => Navigator.push(
        context,
        PageRouteBuilder(
          pageBuilder: (_, __, ___) => const UploadScreen(),
          transitionsBuilder: (_, __, ___, child) => child,
        ),
      ),
      onAllPhotos: () => Navigator.pushNamed(context, '/all_photos'),
      onCollages: () {},
      onTags: () => Navigator.pushNamed(context, '/all_tags'),
      onSettings: _openSettings,
      title: 'Collages',
      centerActions: useSecondRow ? null : _buildTopBarControls(compact: true),
    );

    if (!useSecondRow) return topBar;

    return PreferredSize(
      preferredSize: const Size.fromHeight(MacosTopBar.barHeight + 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: MacosTopBar.barHeight, child: topBar),
          DecoratedBox(
            decoration: BoxDecoration(
              color: MacosPalette.topBar(context),
              border: Border(
                bottom: BorderSide(color: context.appThemeColors.border),
              ),
            ),
            child: SizedBox(
              height: 32,
              child: Center(child: _buildTopBarControls(compact: true)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopBody(Widget content) {
    return Row(
      children: [
        AnimatedContainer(
          width: _sidebarOpen ? MacosSidebar.preferredWidth : 0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          child: _sidebarOpen
              ? MacosSidebar(
                  onMain: () => Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(
                      builder: (_) => const MainScreen(),
                    ),
                    (_) => false,
                  ),
                  onAllPhotos: () =>
                      Navigator.pushNamed(context, '/all_photos'),
                  onCollages: () {},
                  onTags: () => Navigator.pushNamed(context, '/all_tags'),
                )
              : const SizedBox.shrink(),
        ),
        Expanded(child: content),
      ],
    );
  }

  Widget _buildPageScaffold({
    required Widget body,
    Widget? floatingActionButton,
  }) {
    if (_isDesktop) {
      return Scaffold(
        appBar: _desktopTopBar(),
        body: _desktopBody(body),
        floatingActionButton: floatingActionButton,
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Collages'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(38),
          child: SizedBox(
            height: 38,
            child: Center(child: _buildTopBarControls(compact: false)),
          ),
        ),
      ),
      body: body,
      floatingActionButton: floatingActionButton,
    );
  }

  Widget _buildTopBarControls({required bool compact}) {
    final colors = context.appThemeColors;
    final textSize = _isDesktop ? 12.0 : 13.0;
    final gap = compact ? 6.0 : 8.0;
    final targetWidth = compact ? 288.0 : 356.0;
    final availableWidth = (MediaQuery.sizeOf(context).width - 24)
        .clamp(208.0, targetWidth)
        .toDouble();
    final sliderWidth = (availableWidth * (compact ? 0.36 : 0.34))
        .clamp(compact ? 80.0 : 92.0, compact ? 112.0 : 138.0)
        .toDouble();
    final searchWidth = availableWidth - gap - sliderWidth;
    final sliderTheme = SliderTheme.of(context).copyWith(
      trackHeight: 2,
      activeTrackColor: colors.accent.withValues(alpha: 0.75),
      inactiveTrackColor: colors.subtle.withValues(alpha: 0.24),
      thumbColor: colors.text.withValues(alpha: 0.82),
      overlayColor: colors.accent.withValues(alpha: 0.10),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
    );

    final fieldHeight = compact ? 24.0 : 32.0;
    final iconBox = compact ? 26.0 : 30.0;
    final radius = BorderRadius.circular(compact ? 12 : 14);
    final noBorder = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide.none,
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: searchWidth,
          height: fieldHeight,
          child: TextField(
            controller: _searchController,
            onChanged: _onSearchChanged,
            style: TextStyle(
              color: colors.text,
              fontSize: compact ? 11 : textSize,
            ),
            cursorColor: colors.accent,
            decoration: InputDecoration(
              hintText: 'Search collages',
              hintStyle: TextStyle(
                color: colors.subtle,
                fontSize: compact ? 11 : textSize,
              ),
              prefixIcon: Icon(
                Iconsax.search_normal_1,
                size: compact ? 13 : 15,
                color: colors.subtle,
              ),
              prefixIconConstraints: BoxConstraints(
                minWidth: iconBox,
                minHeight: fieldHeight,
              ),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      padding: EdgeInsets.zero,
                      constraints: BoxConstraints(
                        minWidth: iconBox,
                        minHeight: fieldHeight,
                      ),
                      icon: Icon(
                        Icons.close,
                        size: compact ? 13 : 15,
                        color: colors.subtle,
                      ),
                      onPressed: () {
                        _searchController.clear();
                        _onSearchChanged('');
                        setState(() {});
                      },
                    ),
              suffixIconConstraints: BoxConstraints(
                minWidth: iconBox,
                minHeight: fieldHeight,
              ),
              filled: true,
              fillColor: colors.surface.withValues(alpha: 0.72),
              isDense: true,
              contentPadding: EdgeInsets.symmetric(
                horizontal: compact ? 8 : 10,
                vertical: compact ? 4 : 7,
              ),
              border: noBorder,
              enabledBorder: noBorder,
              focusedBorder: noBorder,
            ),
          ),
        ),
        SizedBox(width: gap),
        Tooltip(
          message: 'Thumbnail size',
          child: SizedBox(
            width: sliderWidth,
            height: fieldHeight,
            child: Row(
              children: [
                Icon(
                  Iconsax.search_zoom_in,
                  size: compact ? 12 : 14,
                  color: colors.subtle,
                ),
                Expanded(
                  child: SliderTheme(
                    data: sliderTheme,
                    child: Slider(
                      min: _minTileWidth,
                      max: _maxTileWidth,
                      value: _tileWidth,
                      onChanged: (v) => setState(() => _tileWidth = v),
                    ),
                  ),
                ),
                Icon(
                  Iconsax.search_zoom_out,
                  size: compact ? 12 : 14,
                  color: colors.subtle,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CollageBloc, CollageState>(
      builder: (context, state) {
        if (state is CollageLoading) {
          return _buildPageScaffold(
            body: const Center(child: CircularProgressIndicator()),
          );
        } else if (state is CollagesLoaded) {
          return BlocBuilder<PhotoBloc, PhotoState>(
            builder: (context, photoState) {
              if (photoState is PhotoLoading) {
                return _buildPageScaffold(
                  body: const Center(child: CircularProgressIndicator()),
                );
              } else if (photoState is PhotoLoaded) {
                final allPhotos = photoState.photos;
                final showPrivate =
                    context.watch<SessionBloc>().state.showPrivate;

                // Безопасная сортировка: берём dateUpdated ?? dateCreated ?? veryOld
                final veryOld = DateTime.fromMillisecondsSinceEpoch(0);
                final collages = state.collages
                    .where((c) => showPrivate || c.isPrivate != true)
                    .where((c) =>
                        _searchQuery.isEmpty ||
                        c.title.toLowerCase().contains(_searchQuery))
                    .toList()
                  ..sort((a, b) {
                    final aDate = (a.dateUpdated ?? a.dateCreated) ?? veryOld;
                    final bDate = (b.dateUpdated ?? b.dateCreated) ?? veryOld;
                    return bDate.compareTo(aDate); // новые первыми
                  });

                return _buildPageScaffold(
                  body: Column(
                    children: [
                      Expanded(
                        child: collages.isEmpty
                            ? Center(
                                child: Text(_searchQuery.isEmpty
                                    ? 'No collages yet'
                                    : 'No collages match your search'),
                              )
                            : LayoutBuilder(
                                builder: (context, constraints) {
                                  // Wrap сам переносит элементы по ширине
                                  final horizontalPadding = 12.0;
                                  final runSpacing = 12.0;
                                  final spacing = 12.0;

                                  return SingleChildScrollView(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 12,
                                    ),
                                    child: Wrap(
                                      spacing: spacing,
                                      runSpacing: runSpacing,
                                      children: collages.map((c) {
                                        final isUpdated =
                                            c.dateUpdated != null &&
                                                c.dateUpdated != c.dateCreated;
                                        final dateText = isUpdated
                                            ? 'Updated: ${_safeFormat(c.dateUpdated)}'
                                            : 'Created: ${_safeFormat(c.dateCreated)}';

                                        final resolvedPreviewPath =
                                            _resolvePreviewPath(
                                          c.id,
                                          c.previewPath,
                                        );
                                        final hasPreview =
                                            resolvedPreviewPath != null;

                                        Widget imageChild;
                                        if (hasPreview) {
                                          imageChild = Image.file(
                                            File(resolvedPreviewPath!),
                                            width: _tileWidth,
                                            fit: BoxFit
                                                .cover, // картинка целиком (по ширине она сама просчитает высоту)
                                          );
                                          // Важно: у Image с заданной width и без height
                                          // высота берётся по натуральному аспекту, т.е. контента не кропаем.
                                        } else {
                                          imageChild = Container(
                                            width: _tileWidth,
                                            color: Colors.grey.shade900,
                                            height: _tileWidth * 0.7,
                                            child: const Center(
                                              child: Icon(
                                                Icons.grid_on,
                                                color: Colors.white54,
                                                size: 32,
                                              ),
                                            ),
                                          );
                                        }

                                        return GestureDetector(
                                          onTap: () {
                                            Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (_) =>
                                                    PhotoCollageWidget(
                                                  key: ValueKey(c.id),
                                                  photos: [allPhotos.first],
                                                  allPhotos: allPhotos,
                                                  initialCollage: c,
                                                ),
                                              ),
                                            );
                                          },
                                          onLongPress: () => _confirmDelete(
                                              context, c.id, c.title),
                                          child: _MasonryCard(
                                            width: _tileWidth,
                                            image: imageChild,
                                            title: c.title,
                                            dateText: dateText,
                                            onDeleteTap: () => _confirmDelete(
                                                context, c.id, c.title),
                                          ),
                                        );
                                      }).toList(),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                  floatingActionButton: Padding(
                    padding: const EdgeInsets.only(right: 8, bottom: 4),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: context.appThemeColors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: context.appThemeColors.border,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: TextButton.icon(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => PhotoCollageWidget(
                                key: const ValueKey(
                                  'new_photo_collage_widget',
                                ),
                                photos: [allPhotos.first],
                                allPhotos: allPhotos,
                              ),
                            ),
                          );
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: context.appThemeColors.text,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.1,
                          ),
                        ),
                        icon: Icon(
                          Iconsax.add,
                          size: 16,
                          color: context.appThemeColors.text,
                        ),
                        label: const Text('New Collage'),
                      ),
                    ),
                  ),
                );
              } else {
                return _buildPageScaffold(
                  body: const Center(child: Text('No photos loaded.')),
                );
              }
            },
          );
        } else if (state is CollageError) {
          return _buildPageScaffold(
            body: Center(child: Text('Error: ${state.message}')),
          );
        } else {
          return _buildPageScaffold(
            body: const Center(child: Text('No data or unknown state')),
          );
        }
      },
    );
  }

  String _safeFormat(DateTime? dt) {
    if (dt == null) return '-';
    return _dateFormat.format(dt);
  }

  void _confirmDelete(BuildContext context, String collageId, String title) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Confirm Deletion'),
        content: Text('Do you really want to delete "$title"?'),
        actions: [
          TextButton(
            child: const Text('Cancel'),
            onPressed: () => Navigator.of(context).pop(),
          ),
          TextButton(
            child: const Text('Delete'),
            onPressed: () {
              Navigator.of(context).pop();
              context.read<CollageBloc>().add(DeleteCollage(collageId));
            },
          ),
        ],
      ),
    );
  }
}

/// Карточка масонри: изображение + подпись поверх снизу (градиент)
class _MasonryCard extends StatefulWidget {
  final double width;
  final Widget image;
  final String title;
  final String dateText;
  final VoidCallback onDeleteTap;

  const _MasonryCard({
    Key? key,
    required this.width,
    required this.image,
    required this.title,
    required this.dateText,
    required this.onDeleteTap,
  }) : super(key: key);

  @override
  State<_MasonryCard> createState() => _MasonryCardState();
}

class _MasonryCardState extends State<_MasonryCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        width: widget.width,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: _hover
              ? [
                  BoxShadow(
                      color: Colors.black.withOpacity(0.15), blurRadius: 8)
                ]
              : [],
        ),
        child: Material(
          elevation: 1.5,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              // изображение
              widget.image,

              // подпись (градиент + текст)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 250),
                  opacity: 1.0, // градиент всегда есть, чтобы текст читался
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [Colors.black54, Colors.transparent],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 250),
                          opacity: _hover ? 1.0 : 0.6,
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(height: 0),
                        AnimatedOpacity(
                          duration: const Duration(milliseconds: 250),
                          opacity: _hover ? 1.0 : 0.6,
                          child: Text(
                            widget.dateText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 9,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // кнопка удаления — появляется только при наведении
              Positioned(
                top: 6,
                right: 6,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: _hover ? 1.0 : 0.0,
                  child: IgnorePointer(
                    ignoring: !_hover,
                    child: Material(
                      color: Colors.black45,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: widget.onDeleteTap,
                        child: const Padding(
                          padding: EdgeInsets.all(6),
                          child: Icon(Iconsax.trash,
                              size: 18, color: Colors.white),
                        ),
                      ),
                    ),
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
