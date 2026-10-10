import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:iconsax/iconsax.dart';
import 'package:photographers_reference_app/src/domain/entities/category.dart';
import 'package:photographers_reference_app/src/domain/entities/folder.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/presentation/bloc/category_bloc.dart';
import 'package:photographers_reference_app/src/presentation/bloc/folder_bloc.dart';
import 'package:photographers_reference_app/src/presentation/widgets/add_to_destination_dialog.dart';

class FoldersHelpers {
  static void deleteFolderAfterConfirmation(
      BuildContext context, Folder folder) {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Folder'),
        content: const Text('Are you sure you want to delete this folder?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              context.read<FolderBloc>().add(DeleteFolder(folder.id));
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  static void showEditFolderDialog(BuildContext context, Folder folder) {
    final controller = TextEditingController(text: folder.name);
    var isPrivate = folder.isPrivate ?? false;
    var selectedCategoryId = folder.categoryId;
    showDialog(
      context: context,
      builder: (dialogContext) => BlocBuilder<CategoryBloc, CategoryState>(
        builder: (context, categoryState) {
          final categories = categoryState is CategoryLoaded
              ? List<Category>.from(categoryState.categories)
              : <Category>[];
          categories.sort(
              (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
          final canMoveCategory =
              categories.any((category) => category.id == selectedCategoryId);
          return StatefulBuilder(
            builder: (context, setState) => AlertDialog(
              title: const Text('Edit Folder'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: controller,
                    decoration: const InputDecoration(hintText: 'Folder Name'),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: canMoveCategory ? selectedCategoryId : null,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final category in categories)
                        DropdownMenuItem(
                            value: category.id, child: Text(category.name)),
                    ],
                    onChanged: canMoveCategory
                        ? (value) {
                            if (value != null) {
                              setState(() => selectedCategoryId = value);
                            }
                          }
                        : null,
                  ),
                  const SizedBox(height: 16),
                  CheckboxListTile(
                    title: const Text('Is Private (3 taps on logo to show'),
                    value: isPrivate,
                    contentPadding: EdgeInsets.zero,
                    onChanged: (value) =>
                        setState(() => isPrivate = value ?? false),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  icon: const Icon(Iconsax.trash, color: Colors.red),
                  tooltip: 'Delete folder (No media will be lost)',
                  onPressed: () {
                    Navigator.of(dialogContext).pop();
                    deleteFolderAfterConfirmation(context, folder);
                  },
                ),
                TextButton(
                  onPressed: () {
                    final name = controller.text.trim();
                    if (name.isEmpty) return;
                    context.read<FolderBloc>().add(UpdateFolder(folder.copyWith(
                          name: name,
                          categoryId: selectedCategoryId,
                          isPrivate: isPrivate,
                        )));
                    Navigator.of(dialogContext).pop();
                  },
                  child: const Text('OK'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Compatibility name for existing actions. The only implementation is the
  /// staged, explicit `Add to…` destination picker.
  static Future<bool> showAddToFolderDialog(
    BuildContext context,
    List<Photo> photos,
  ) =>
      showAddToDestinationDialog(context, photos);
}
