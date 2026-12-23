import 'package:photographers_reference_app/src/presentation/widgets/concept_workspace_layout.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class ConceptWorkspacePreferenceStore {
  bool? getBool(String key);
  double? getDouble(String key);
  Future<bool> setBool(String key, bool value);
  Future<bool> setDouble(String key, double value);
}

class SharedPreferencesConceptWorkspaceStore
    implements ConceptWorkspacePreferenceStore {
  SharedPreferencesConceptWorkspaceStore(this.preferences);

  final SharedPreferences preferences;

  @override
  bool? getBool(String key) => preferences.getBool(key);

  @override
  double? getDouble(String key) => preferences.getDouble(key);

  @override
  Future<bool> setBool(String key, bool value) =>
      preferences.setBool(key, value);

  @override
  Future<bool> setDouble(String key, double value) =>
      preferences.setDouble(key, value);
}

class ConceptWorkspacePreferences {
  ConceptWorkspacePreferences(this.store);

  static const _prefix = 'concept.desktop.workspace.v1';
  final ConceptWorkspacePreferenceStore store;

  static Future<ConceptWorkspacePreferences> create() async {
    final preferences = await SharedPreferences.getInstance();
    return ConceptWorkspacePreferences(
      SharedPreferencesConceptWorkspaceStore(preferences),
    );
  }

  ConceptWorkspaceLayoutState load() {
    return ConceptWorkspaceLayoutState(
      conceptsVisible: store.getBool('$_prefix.concepts.visible') ?? true,
      galleryVisible: store.getBool('$_prefix.gallery.visible') ?? true,
      canvasVisible: store.getBool('$_prefix.canvas.visible') ?? true,
      infoVisible: store.getBool('$_prefix.info.visible') ?? true,
      conceptsWeight: _validWeight(
        store.getDouble('$_prefix.concepts.weight'),
        .16,
      ),
      galleryWeight: _validWeight(
        store.getDouble('$_prefix.gallery.weight'),
        .34,
      ),
      canvasWeight: _validWeight(
        store.getDouble('$_prefix.canvas.weight'),
        .32,
      ),
      infoWeight: _validWeight(
        store.getDouble('$_prefix.info.weight'),
        .18,
      ),
    );
  }

  Future<void> save(ConceptWorkspaceLayoutState state) async {
    await Future.wait([
      store.setBool('$_prefix.concepts.visible', state.conceptsVisible),
      store.setBool('$_prefix.gallery.visible', state.galleryVisible),
      store.setBool('$_prefix.canvas.visible', state.canvasVisible),
      store.setBool('$_prefix.info.visible', state.infoVisible),
      store.setDouble('$_prefix.concepts.weight', state.conceptsWeight),
      store.setDouble('$_prefix.gallery.weight', state.galleryWeight),
      store.setDouble('$_prefix.canvas.weight', state.canvasWeight),
      store.setDouble('$_prefix.info.weight', state.infoWeight),
    ]);
  }

  double _validWeight(double? value, double fallback) {
    if (value == null || !value.isFinite || value <= 0 || value > 1) {
      return fallback;
    }
    return value;
  }
}
