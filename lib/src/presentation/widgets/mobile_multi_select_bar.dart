import 'package:flutter/material.dart';
import 'package:iconsax/iconsax.dart';

import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/presentation/helpers/images_helpers.dart';
import 'package:photographers_reference_app/src/presentation/helpers/tags_helpers.dart';
import 'package:photographers_reference_app/src/presentation/screens/photo_viewer_screen.dart';
import 'package:photographers_reference_app/src/presentation/screens/video_generator.dart';
import 'package:photographers_reference_app/src/presentation/widgets/add_to_folder_widget.dart';
import 'package:photographers_reference_app/src/presentation/widgets/collage_photo.dart';

/// The shared mobile action bar used whenever a masonry/gallery surface is in
/// multi-select mode. Keeping the shell here prevents each feature from
/// inventing a visually similar but behaviourally different popover.
class MobileMultiSelectBar extends StatelessWidget {
  const MobileMultiSelectBar({
    super.key,
    required this.actions,
  });

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          color: Colors.black54,
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: actions,
            ),
          ),
        ),
      );
}

/// The production actions shared by every mobile media-selection surface.
///
/// A Concept holds references rather than duplicating Photos, but its selected
/// references still resolve to the same [Photo] values. Keeping this toolbar
/// here guarantees that a selection in a folder, All images, or a Concept
/// exposes the exact same useful operations and does not grow a parallel UI.
class GalleryMultiSelectActions extends StatelessWidget {
  const GalleryMultiSelectActions({
    super.key,
    required this.photos,
    required this.allPhotos,
    required this.onSelectionConsumed,
    this.extraActions = const <Widget>[],
  });

  final List<Photo> photos;
  final List<Photo> allPhotos;
  final VoidCallback onSelectionConsumed;
  final List<Widget> extraActions;

  Future<void> _editTags(BuildContext context) async {
    final changed = await TagsHelpers.showAddTagToImagesDialog(context, photos);
    if (changed && context.mounted) onSelectionConsumed();
  }

  Future<void> _share(BuildContext context) async {
    final shared = await ImagesHelpers.sharePhotos(context, photos);
    if (shared && context.mounted) onSelectionConsumed();
  }

  Future<void> _delete(BuildContext context) async {
    final deleted = await ImagesHelpers.deleteImagesWithConfirmation(
      context,
      photos,
    );
    if (deleted && context.mounted) onSelectionConsumed();
  }

  @override
  Widget build(BuildContext context) => MobileMultiSelectBar(
        actions: [
          IconButton(
            icon: const Icon(Iconsax.eye, color: Colors.white),
            tooltip: 'View chosen media in Fullscreen',
            onPressed: () {
              if (photos.isEmpty) return;
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PhotoViewerScreen(
                    photos: photos,
                    initialIndex: 0,
                  ),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Iconsax.tag, color: Colors.white),
            tooltip: 'Add / remove tag for selected photos',
            onPressed: () => _editTags(context),
          ),
          AddToFolderWidget(
            photos: photos,
            onFolderAdded: onSelectionConsumed,
          ),
          IconButton(
            icon: const Icon(Iconsax.video_add, color: Colors.white),
            tooltip: 'Create video slideshow',
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => VideoGeneratorWidget(photos: photos),
            ),
          ),
          IconButton(
            icon: const Icon(Iconsax.grid_3, color: Colors.white),
            tooltip: 'Create free collage',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  body: PhotoCollageWidget(
                    key: const ValueKey('photo_collage_widget'),
                    photos: photos,
                    allPhotos: allPhotos,
                    startWithSelectedPhotos: true,
                  ),
                ),
              ),
            ),
          ),
          ...extraActions,
          IconButton(
            icon: const Icon(Iconsax.export, color: Colors.white),
            tooltip: 'Share chosen media',
            onPressed: () => _share(context),
          ),
          IconButton(
            icon: const Icon(Iconsax.trash, color: Color(0xFFFF0000)),
            tooltip: 'Delete chosen media',
            onPressed: () => _delete(context),
          ),
        ],
      );
}
