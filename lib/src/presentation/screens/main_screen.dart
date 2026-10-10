import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:iconsax/iconsax.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:photographers_reference_app/src/mini-apps/color_harmony_game.dart';
import 'package:photographers_reference_app/src/mini-apps/hang_photos_game_screen.dart';
import 'package:photographers_reference_app/src/mini-apps/photo_magnet_game_screen.dart';
import 'package:photographers_reference_app/src/domain/entities/category.dart';
import 'package:photographers_reference_app/src/presentation/bloc/category_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/session_bloc.dart';
import 'package:photographers_reference_app/src/presentation/helpers/categories_helpers.dart';
import 'package:photographers_reference_app/src/presentation/screens/upload_screen.dart';
import 'package:photographers_reference_app/src/presentation/widgets/category_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/settings_dialog.dart';
import 'package:photographers_reference_app/src/presentation/screens/macos_main_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/concepts_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/camera_viewfinder_screen.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/utils/platform_utils.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int logoTapCount = 0;
  Timer? _tapTimer;
  final PageController _sectionPageController = PageController();

  String? _appVersion;
  bool _showConcepts = false;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _appVersion = info.version;
        });
      }
    } catch (_) {
      // в случае ошибки просто оставим null
    }
  }

  @override
  void dispose() {
    _tapTimer?.cancel();
    _sectionPageController.dispose();
    super.dispose();
  }

  void _showHomeSection(BuildContext context, bool showConcepts) {
    if (_showConcepts == showConcepts) return;
    setState(() => _showConcepts = showConcepts);

    final page = showConcepts ? 1 : 0;
    if (!_sectionPageController.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _sectionPageController.hasClients) {
          _sectionPageController.jumpToPage(page);
        }
      });
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _sectionPageController.jumpToPage(page);
      return;
    }
    _sectionPageController.animateToPage(
      page,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
  }

  void _openSettings(BuildContext context) {
    showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: context.appThemeColors.overlay.withValues(alpha: 0.7),
      builder: (dialogCtx) {
        return SettingsDialog(appVersion: _appVersion);
      },
    );
  }

  Widget _buildAddCategoryButton(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => CategoriesHelpers.showAddCategoryDialog(context),
          style: TextButton.styleFrom(
            foregroundColor: context.appThemeColors.subtle,
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          icon: const Icon(Iconsax.add, size: 17),
          label: const Text('Add new category'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isDesktopPlatform) {
      return MacosMainScreen(onOpenSettings: () => _openSettings(context));
    }
    return Scaffold(
      appBar: AppBar(
        // Упрощённый заголовок: логотип + тройной тап для приватного режима
        title: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            GestureDetector(
              onTap: () {
                logoTapCount++;
                _tapTimer?.cancel();
                _tapTimer = Timer(const Duration(seconds: 1), () {
                  logoTapCount = 0;
                });

                if (logoTapCount >= 3) {
                  context.read<SessionBloc>().add(ToggleShowPrivateEvent());
                  logoTapCount = 0;
                  _tapTimer?.cancel();

                  final showPrivate =
                      context.read<SessionBloc>().state.showPrivate;

                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        showPrivate
                            ? 'Private mode enabled'
                            : 'Private mode disabled',
                        style: const TextStyle(
                          color: Color.fromARGB(255, 190, 190, 190),
                        ),
                        textAlign: TextAlign.center,
                      ),
                      duration: const Duration(seconds: 1),
                      backgroundColor: const Color.fromARGB(255, 47, 47, 47),
                      behavior: SnackBarBehavior.floating,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      elevation: 10,
                    ),
                  );
                }
              },
              onLongPress: () {
                // Сбрасываем счётчик кликов, чтобы не конфликтовал
                logoTapCount = 0;
                _tapTimer?.cancel();

                final rnd = Random();

                // Список доступных мини-игр
                final games = [
                  const PhotoMagnetGameScreen(),
                  const HangPhotosGameScreen(),
                  const ColorHarmonyGame(),
                ];

                // Выбираем одну рандомно
                final selectedGame = games[rnd.nextInt(games.length)];

                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => selectedGame,
                  ),
                );
              },
              child: BlocBuilder<SessionBloc, SessionState>(
                builder: (context, sessionState) {
                  final bool showPrivate = sessionState.showPrivate;
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: showPrivate
                            ? const Color.fromARGB(255, 82, 82, 82)
                            : Colors.transparent,
                        width: 1.0,
                      ),
                      borderRadius: BorderRadius.circular(8.0),
                    ),
                    child: Image.asset(
                      'assets/refma-logo.png',
                      height: 22,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Iconsax.add),
            tooltip: 'Add photos/videos',
            onPressed: () {
              Navigator.push(
                context,
                PageRouteBuilder(
                  pageBuilder: (context, animation, secondaryAnimation) =>
                      const UploadScreen(),
                  transitionsBuilder:
                      (context, animation, secondaryAnimation, child) {
                    return child;
                  },
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Iconsax.gallery),
            tooltip: 'All photos gallery',
            onPressed: () {
              Navigator.pushNamed(context, '/all_photos');
            },
          ),
          IconButton(
            icon: const Icon(Iconsax.grid_3),
            tooltip: 'My collages',
            onPressed: () {
              Navigator.pushNamed(context, '/my_collages');
            },
          ),
          IconButton(
            icon: const Icon(Iconsax.camera),
            tooltip: 'Camera',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                    builder: (_) => const CameraViewfinderScreen()),
              );
            },
          ),
          IconButton(
            icon: const Icon(Iconsax.tag_2),
            onPressed: () {
              Navigator.pushNamed(context, '/all_tags');
            },
            tooltip: 'All Tags',
          ),
          IconButton(
            icon: const Icon(Iconsax.setting_2),
            tooltip: 'Settings',
            onPressed: () => _openSettings(context),
          ),
        ],
      ),
      body: BlocBuilder<CategoryBloc, CategoryState>(
        builder: (context, categoryState) {
          return BlocBuilder<PhotoBloc, PhotoState>(
            builder: (context, photoState) {
              if (categoryState is CategoryLoading ||
                  photoState is PhotoLoading) {
                return const Center(child: CircularProgressIndicator());
              }

              if (categoryState is CategoryLoaded &&
                  photoState is PhotoLoaded) {
                final categories = categoryState.categories;
                final photos = photoState.photos;

                if ((categories.isEmpty ||
                        (categories.length == 1 &&
                            categories.first.name == "General")) &&
                    photos.isEmpty) {
                  return _homeBody(
                    context,
                    categories: categories,
                    isEmpty: true,
                  );
                }

                return _homeBody(context, categories: categories);
              }

              return const Center(child: Text('Failed to load content.'));
            },
          );
        },
      ),
    );
  }

  Widget _homeBody(
    BuildContext context, {
    required List<Category> categories,
    bool isEmpty = false,
  }) =>
      Column(
        children: [
          _HomeSectionTabs(
            showConcepts: _showConcepts,
            onChanged: (showConcepts) =>
                _showHomeSection(context, showConcepts),
          ),
          Expanded(
            child: PageView(
              controller: _sectionPageController,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                KeyedSubtree(
                  key: const PageStorageKey<String>('home-folders-page'),
                  child: Column(
                    children: [
                      _buildAddCategoryButton(context),
                      Expanded(
                        child: isEmpty
                            ? ListView(
                                key: const PageStorageKey<String>(
                                    'home-folders-empty-list'),
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 80, 16, 16),
                                    child: Column(
                                      children: [
                                        const Text(
                                          'Welcome to Refma!\n\nUpload your first image or create a category to get started.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(fontSize: 16),
                                        ),
                                        const SizedBox(height: 20),
                                        ElevatedButton(
                                          onPressed: () => Navigator.pushNamed(
                                              context, '/upload'),
                                          child: const Text('Upload'),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              )
                            : ListView(
                                key: const PageStorageKey<String>(
                                    'home-folders-list'),
                                children: [
                                  for (final category in categories)
                                    CategoryWidget(category: category),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
                const KeyedSubtree(
                  key: PageStorageKey<String>('home-concepts-page'),
                  child: ConceptsScreen(embedded: true),
                ),
              ],
            ),
          ),
        ],
      );
}

/// A deliberately quiet, full-width navigation rail. It keeps the library
/// visible first; only the active label receives a small accent underline.
class _HomeSectionTabs extends StatelessWidget {
  const _HomeSectionTabs({
    required this.showConcepts,
    required this.onChanged,
  });

  final bool showConcepts;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;

    return Container(
      height: 43,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(
          bottom: BorderSide(color: colors.border.withValues(alpha: .45)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: _HomeSectionTab(
              label: 'FOLDERS',
              selected: !showConcepts,
              onTap: () => onChanged(false),
            ),
          ),
          Expanded(
            child: _HomeSectionTab(
              label: 'CONCEPTS',
              selected: showConcepts,
              onTap: () => onChanged(true),
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeSectionTab extends StatelessWidget {
  const _HomeSectionTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.appThemeColors;
    final labelColor = selected ? colors.text : colors.subtle;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: labelColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.7,
                    ),
                  ),
                ),
                if (selected)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      height: 2,
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      decoration: BoxDecoration(
                        color: colors.accent,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
