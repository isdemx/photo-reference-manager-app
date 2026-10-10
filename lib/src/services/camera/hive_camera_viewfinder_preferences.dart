import 'package:hive/hive.dart';
import 'package:photographers_reference_app/src/services/camera/camera_viewfinder_controls.dart';
import 'package:photographers_reference_app/src/storage/concept_storage_contract.dart';

/// Durable user-level `CameraPreferences` backed by the dedicated Concept
/// Hive box. That box is already part of the application backup contract, so
/// lens/format choices survive both restart and Refma backup/restore without
/// becoming properties of a Concept or a source Photo.
class HiveCameraViewfinderPreferencesStore
    implements CameraViewfinderPreferencesStore {
  const HiveCameraViewfinderPreferencesStore({this.boxResolver});

  final Box<dynamic> Function()? boxResolver;

  static const _formatKey = 'viewfinder.format';
  static const _portraitGuideKey = 'viewfinder.portraitGuide';
  static const _customWidthKey = 'viewfinder.customWindow.width';
  static const _customHeightKey = 'viewfinder.customWindow.height';
  static const _quickLensesKey = 'viewfinder.quickLenses';
  static const _customLensesKey = 'viewfinder.customLenses';
  static const _selectedLensKey = 'viewfinder.selectedLens';

  Box<dynamic> get _box =>
      boxResolver?.call() ??
      Hive.box<dynamic>(ConceptHiveBoxes.cameraPreferences);

  @override
  Future<CameraViewfinderPreferences> load() async {
    final box = _box;
    final storedFormat = box.get(_formatKey);
    final format = FilmWindowFormat.values.where(
      (value) => value.name == storedFormat,
    );
    final width = _asDouble(box.get(_customWidthKey));
    final height = _asDouble(box.get(_customHeightKey));
    final customWindow =
        width != null && height != null && width > 0 && height > 0
            ? CameraFilmWindow(widthMm: width, heightMm: height)
            : null;
    final storedQuickLenses = _readLensList(box.get(_quickLensesKey),
        fallback: standardFilmFocalLengths);
    return CameraViewfinderPreferences(
      format: format.isEmpty ? FilmWindowFormat.format135 : format.first,
      portraitGuide: box.get(_portraitGuideKey) == true,
      customWindow: customWindow,
      quickLenses: _upgradeLegacyDefaultRack(storedQuickLenses),
      customLenses: _readLensList(box.get(_customLensesKey)),
      selectedLensMm: _asDouble(box.get(_selectedLensKey)) ?? 35,
    );
  }

  @override
  Future<void> save(CameraViewfinderPreferences value) async {
    final box = _box;
    await box.putAll(<String, Object?>{
      _formatKey: value.format.name,
      _portraitGuideKey: value.portraitGuide,
      _selectedLensKey: value.selectedLensMm,
      _quickLensesKey: _writeLensList(value.quickLenses),
      _customLensesKey: _writeLensList(value.customLenses),
      _customWidthKey: value.customWindow?.widthMm,
      _customHeightKey: value.customWindow?.heightMm,
    });
  }

  static List<double> _readLensList(
    Object? raw, {
    List<double> fallback = const <double>[],
  }) {
    if (raw is! Iterable) return List<double>.of(fallback);
    final values = <double>{
      ...raw.map(_asDouble).whereType<double>().where((value) => value > 0),
    }.toList()
      ..sort();
    return values.isEmpty ? List<double>.of(fallback) : values;
  }

  static List<double> _writeLensList(Iterable<double> values) {
    final sorted = <double>{
      ...values.where((value) => value.isFinite && value > 0),
    }.toList()
      ..sort();
    return sorted;
  }

  /// Existing installs stored the original stock rack before 13 mm and
  /// 135 mm existed. Upgrade only that exact default, never a photographer's
  /// deliberately curated rack.
  static List<double> _upgradeLegacyDefaultRack(List<double> values) {
    const legacyDefault = <double>[16, 18, 24, 28, 35, 50, 55, 85, 105, 110];
    final isLegacyDefault = values.length == legacyDefault.length &&
        values.every(legacyDefault.contains);
    return isLegacyDefault ? List<double>.of(standardFilmFocalLengths) : values;
  }

  static double? _asDouble(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : null;
}
