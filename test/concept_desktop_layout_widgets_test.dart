import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_desktop_workspace.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_info_panel.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_workspace_layout.dart';
import 'package:photographers_reference_app/src/services/concept_workspace_preferences.dart';

void main() {
  testWidgets(
      'desktop workspace is Concepts, Gallery, Canvas, Info with flat controls',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ConceptDesktopWorkspace(
            preferences: ConceptWorkspacePreferences(_MemoryStore()),
            toolbarLeadingInset: 82,
            concepts: const ColoredBox(color: Colors.blueGrey),
            gallery: const ColoredBox(color: Colors.black),
            info: const ColoredBox(color: Colors.white),
            canvas: const ColoredBox(color: Colors.grey),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final concepts = find.byKey(const Key('concept-workspace-concepts-pane'));
    final gallery = find.byKey(const Key('concept-workspace-gallery-pane'));
    final info = find.byKey(const Key('concept-workspace-info-pane'));
    final canvas = find.byKey(const Key('concept-workspace-canvas-pane'));
    expect(
      tester.getTopLeft(concepts).dx,
      lessThan(tester.getTopLeft(gallery).dx),
    );
    expect(
        tester.getTopLeft(gallery).dx, lessThan(tester.getTopLeft(canvas).dx));
    expect(tester.getTopLeft(canvas).dx, lessThan(tester.getTopLeft(info).dx));
    expect(
      find.byKey(const Key('concept-workspace-divider-concepts-gallery')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('concept-workspace-divider-gallery-canvas')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('concept-workspace-divider-canvas-info')),
      findsOneWidget,
    );
    expect(
      tester
          .getSize(
            find.byKey(const Key('concept-workspace-toolbar-leading-inset')),
          )
          .width,
      82,
    );
    for (final pane in conceptWorkspacePaneOrder) {
      final button = tester.widget<IconButton>(
        find.byKey(Key('concept-workspace-toggle-${pane.name}')),
      );
      expect(button.style, isNull);
    }
    expect(
      find.byKey(const Key('concept-workspace-show-all')),
      findsNothing,
    );

    await tester.tap(find.byKey(const Key('concept-workspace-toggle-info')));
    await tester.pump();
    expect(info, findsNothing);
    expect(
      find.byKey(const Key('concept-workspace-divider-gallery-canvas')),
      findsOneWidget,
    );
    expect(
        tester.getTopLeft(gallery).dx, lessThan(tester.getTopLeft(canvas).dx));
  });

  testWidgets('shared chrome receives centered pane controls without toolbar',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: ConceptDesktopWorkspace(
          preferences: ConceptWorkspacePreferences(_MemoryStore()),
          concepts: const SizedBox(),
          gallery: const SizedBox(),
          canvas: const SizedBox(),
          info: const SizedBox(),
          chromeBuilder: (_, controls, workspace) => Scaffold(
            appBar: AppBar(
              centerTitle: true,
              title: controls,
            ),
            body: workspace,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('concept-workspace-pane-controls')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('concept-workspace-toolbar')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('concept-workspace-show-all')),
      findsNothing,
    );
    for (final pane in conceptWorkspacePaneOrder) {
      expect(
        find.byKey(Key('concept-workspace-toggle-${pane.name}')),
        findsOneWidget,
      );
    }
  });

  testWidgets('Info owns compact cover, title, notes, and memo',
      (tester) async {
    final now = DateTime(2026, 10, 12);
    final concept = Concept(
      id: 'concept',
      title: 'Editorial noir',
      shortBrief: 'Low-key studio study',
      shootNotes: 'Keep the key light narrow.',
      createdAt: now,
      updatedAt: now,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: ConceptInfoPanel(
              concept: concept,
              selectedCount: 0,
              cover: const ColoredBox(
                key: Key('injected-compact-cover'),
                color: Colors.black,
              ),
              memo: const SizedBox(
                key: Key('injected-shoot-memo'),
                height: 48,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('concept-info-title')), findsOneWidget);
    expect(find.text('Editorial noir'), findsOneWidget);
    expect(find.text('Low-key studio study'), findsOneWidget);
    expect(find.byKey(const Key('concept-info-shoot-notes')), findsOneWidget);
    expect(find.text('Keep the key light narrow.'), findsOneWidget);
    expect(find.byKey(const Key('injected-shoot-memo')), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('concept-info-cover'))),
      const Size(64, 48),
    );
  });
}

class _MemoryStore implements ConceptWorkspacePreferenceStore {
  final Map<String, Object> values = {};

  @override
  bool? getBool(String key) => values[key] as bool?;

  @override
  double? getDouble(String key) => values[key] as double?;

  @override
  Future<bool> setBool(String key, bool value) async {
    values[key] = value;
    return true;
  }

  @override
  Future<bool> setDouble(String key, double value) async {
    values[key] = value;
    return true;
  }
}
