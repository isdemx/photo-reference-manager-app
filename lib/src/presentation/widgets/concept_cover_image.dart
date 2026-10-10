import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/domain/entities/photo.dart';
import 'package:photographers_reference_app/src/domain/repositories/concept_repository.dart';
import 'package:photographers_reference_app/src/presentation/bloc/photo_bloc.dart';
import 'package:photographers_reference_app/src/presentation/theme/app_theme.dart';
import 'package:photographers_reference_app/src/utils/photo_path_helper.dart';

/// Shared read-only Concept cover rendering for list, editor and detail.
/// Keeping resolution here avoids a screen-to-screen dependency cycle.
class ConceptCoverImage extends StatelessWidget {
  const ConceptCoverImage({super.key, required this.concept});

  final Concept concept;

  @override
  Widget build(BuildContext context) {
    final repository = context.read<ConceptRepository>();
    return FutureBuilder<_CoverFile?>(
      future: _resolveConceptCoverFile(
        repository,
        concept,
        conceptPhotosFromContext(context),
      ),
      builder: (context, snapshot) {
        final cover = snapshot.data;
        if (cover == null) return const _NeutralCover();
        return Image.file(
          File(cover.path),
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const _NeutralCover(),
        );
      },
    );
  }
}

List<Photo> conceptPhotosFromContext(BuildContext context) {
  final state = context.watch<PhotoBloc>().state;
  return state is PhotoLoaded ? state.photos : const <Photo>[];
}

Future<_CoverFile?> _resolveConceptCoverFile(
  ConceptRepository repository,
  Concept concept,
  List<Photo> photos,
) async {
  final resolved = await repository.getResolvedCover(concept.id);
  if (resolved.usesNeutralPlaceholder ||
      resolved.source == null ||
      resolved.sourceId == null) {
    return null;
  }
  String? photoId;
  switch (resolved.source!) {
    case ConceptCoverSource.conceptReference:
      final references = await repository.getReferences(concept.id);
      final reference =
          references.where((it) => it.id == resolved.sourceId).firstOrNull;
      photoId = reference?.photoId;
    case ConceptCoverSource.photo:
      photoId = resolved.sourceId;
    case ConceptCoverSource.managedMedia:
      final assets = await repository.getManagedMediaAssets();
      final asset =
          assets.where((it) => it.id == resolved.sourceId).firstOrNull;
      if (asset == null) return null;
      final documents = await getApplicationDocumentsDirectory();
      return _CoverFile(p.join(documents.path, asset.relativePath));
  }
  if (photoId == null) return null;
  final photo = photos.where((it) => it.id == photoId).firstOrNull;
  if (photo == null || !isConceptPhotoAvailable(photo)) return null;
  return _CoverFile(resolvedConceptPhotoPath(photo));
}

String resolvedConceptPhotoPath(Photo photo) => photo.isStoredInApp
    ? PhotoPathHelper().getFullPath(photo.fileName)
    : photo.path;

bool isConceptPhotoAvailable(Photo photo) =>
    File(resolvedConceptPhotoPath(photo)).existsSync();

class _CoverFile {
  const _CoverFile(this.path);

  final String path;
}

class _NeutralCover extends StatelessWidget {
  const _NeutralCover();

  @override
  Widget build(BuildContext context) => Container(
        color: context.appThemeColors.surfaceAlt,
        alignment: Alignment.center,
        child: Icon(
          Icons.image_outlined,
          size: 32,
          color: context.appThemeColors.subtle,
        ),
      );
}
