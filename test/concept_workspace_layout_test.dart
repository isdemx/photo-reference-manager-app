import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_desktop_workspace.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_workspace_layout.dart';
import 'package:photographers_reference_app/src/presentation/drag/concept_reference_drag_payload.dart';
import 'package:photographers_reference_app/src/presentation/screens/concept_detail_screen.dart';
import 'package:photographers_reference_app/src/domain/entities/concept.dart';
import 'package:photographers_reference_app/src/presentation/widgets/concept_info_panel.dart';
import 'package:photographers_reference_app/src/services/concept_workspace_preferences.dart';

void main() {
  group('ConceptWorkspaceLayoutState', () {
    test('starts with all panes and 16/34/32/18 proportions', () {
      const state = ConceptWorkspaceLayoutState();
      expect(state.visiblePanes, conceptWorkspacePaneOrder);
      expect(state.conceptsWeight, .16);
      expect(state.galleryWeight, .34);
      expect(state.canvasWeight, .32);
      expect(state.infoWeight, .18);
    });

    test('supports all fifteen non-empty visibility combinations', () {
      const initial = ConceptWorkspaceLayoutState();
      final combinations = <Set<ConceptWorkspacePane>>{};
      for (var mask = 1; mask < 16; mask++) {
        final state = ConceptWorkspaceLayoutState(
          conceptsVisible: mask & 1 != 0,
          galleryVisible: mask & 2 != 0,
          canvasVisible: mask & 4 != 0,
          infoVisible: mask & 8 != 0,
        );
        combinations.add(state.visiblePanes.toSet());
      }
      expect(combinations, hasLength(15));
      final onlyGallery = initial
          .toggle(ConceptWorkspacePane.concepts)
          .toggle(ConceptWorkspacePane.canvas)
          .toggle(ConceptWorkspacePane.info);
      expect(
        identical(
          onlyGallery,
          onlyGallery.toggle(ConceptWorkspacePane.gallery),
        ),
        isTrue,
      );
    });

    test('clamps resize to hard minimums', () {
      const state = ConceptWorkspaceLayoutState();
      final resized = state.resizeAdjacent(
        leading: ConceptWorkspacePane.gallery,
        trailing: ConceptWorkspacePane.canvas,
        delta: 10000,
        availableWidth: 1190,
      );
      final widths = resized.resolveWidths(1190);
      expect(widths[ConceptWorkspacePane.canvas], 320);
      expect(widths[ConceptWorkspacePane.gallery], greaterThanOrEqualTo(280));
      expect(widths[ConceptWorkspacePane.info], greaterThanOrEqualTo(240));
    });

    test('compact collapse hides Info first without changing state', () {
      const state = ConceptWorkspaceLayoutState();
      expect(
        state.effectivePanes(700),
        [ConceptWorkspacePane.gallery, ConceptWorkspacePane.canvas],
      );
      expect(
        state.effectivePanes(580),
        [ConceptWorkspacePane.gallery],
      );
      expect(state.visiblePanes, conceptWorkspacePaneOrder);
      expect(
        state.effectivePanes(1200),
        conceptWorkspacePaneOrder,
      );
    });

    test('single foreground pane uses emergency available width', () {
      const state = ConceptWorkspaceLayoutState(
        conceptsVisible: false,
        canvasVisible: false,
        infoVisible: false,
      );
      expect(
        state.resolveWidths(180)[ConceptWorkspacePane.gallery],
        180,
      );
    });

    test('hidden Canvas gives its full share to Gallery and vice versa', () {
      const state = ConceptWorkspaceLayoutState();
      final all = state.resolveWidths(1400);
      final withoutCanvas =
          state.toggle(ConceptWorkspacePane.canvas).resolveWidths(1400);
      final withoutGallery =
          state.toggle(ConceptWorkspacePane.gallery).resolveWidths(1400);

      expect(
        withoutCanvas[ConceptWorkspacePane.gallery],
        closeTo(
          all[ConceptWorkspacePane.gallery]! +
              all[ConceptWorkspacePane.canvas]!,
          1e-9,
        ),
      );
      expect(
        withoutGallery[ConceptWorkspacePane.canvas],
        closeTo(
          all[ConceptWorkspacePane.gallery]! +
              all[ConceptWorkspacePane.canvas]!,
          1e-9,
        ),
      );
      expect(withoutCanvas[ConceptWorkspacePane.concepts],
          all[ConceptWorkspacePane.concepts]);
      expect(withoutGallery[ConceptWorkspacePane.info],
          all[ConceptWorkspacePane.info]);
    });
  });

  test('preferences round-trip visibility and weights', () async {
    final store = _MemoryStore();
    final preferences = ConceptWorkspacePreferences(store);
    const state = ConceptWorkspaceLayoutState(
      conceptsVisible: false,
      conceptsWeight: .10,
      galleryVisible: false,
      galleryWeight: .30,
      canvasWeight: .45,
      infoWeight: .25,
    );
    await preferences.save(state);
    final restored = preferences.load();
    expect(restored.galleryVisible, isFalse);
    expect(restored.conceptsVisible, isFalse);
    expect(restored.conceptsWeight, .10);
    expect(restored.canvasWeight, .45);
    expect(restored.infoWeight, .25);
  });

  testWidgets('toolbar toggles panes and prevents an empty workspace',
      (tester) async {
    final preferences = ConceptWorkspacePreferences(_MemoryStore());
    await tester.binding.setSurfaceSize(const Size(1400, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ConceptDesktopWorkspace(
          preferences: preferences,
          toolbarLeadingInset: 82,
          concepts: const ColoredBox(color: Colors.blueGrey),
          gallery: const ColoredBox(color: Colors.black),
          canvas: const ColoredBox(color: Colors.grey),
          info: const ColoredBox(color: Colors.white),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('concept-workspace-gallery-pane')), findsOne);
    expect(find.byKey(const Key('concept-workspace-concepts-pane')), findsOne);
    expect(find.byKey(const Key('concept-workspace-canvas-pane')), findsOne);
    expect(find.byKey(const Key('concept-workspace-info-pane')), findsOne);
    for (final pane in ConceptWorkspacePane.values) {
      final clip = tester.widget<ClipRect>(
        find.byKey(Key('concept-workspace-${pane.name}-clip')),
      );
      expect(clip.clipBehavior, Clip.hardEdge);
    }
    expect(find.byKey(const Key('concept-workspace-divider-gallery-canvas')),
        findsOne);
    expect(find.byKey(const Key('concept-workspace-divider-concepts-gallery')),
        findsOne);
    expect(find.byKey(const Key('concept-workspace-divider-canvas-info')),
        findsOne);

    final galleryLeft = tester
        .getTopLeft(find.byKey(const Key('concept-workspace-gallery-pane')))
        .dx;
    final infoLeft = tester
        .getTopLeft(find.byKey(const Key('concept-workspace-info-pane')))
        .dx;
    final canvasLeft = tester
        .getTopLeft(find.byKey(const Key('concept-workspace-canvas-pane')))
        .dx;
    expect(galleryLeft, lessThan(canvasLeft));
    expect(canvasLeft, lessThan(infoLeft));

    expect(
      tester
          .getSize(
            find.byKey(const Key('concept-workspace-toolbar-leading-inset')),
          )
          .width,
      82,
    );
    final galleryToggle = tester.widget<IconButton>(
      find.byKey(const Key('concept-workspace-toggle-gallery')),
    );
    expect(galleryToggle.style, isNull);

    final canvasBefore = tester.getSize(
      find.byKey(const Key('concept-workspace-canvas-pane')),
    );
    await tester.tap(
      find.byKey(const Key('concept-workspace-divider-canvas-info')),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final canvasAfter = tester.getSize(
      find.byKey(const Key('concept-workspace-canvas-pane')),
    );
    expect(canvasAfter.width, greaterThan(canvasBefore.width));

    await tester.tap(find.byKey(const Key('concept-workspace-toggle-info')));
    await tester.pump();
    expect(find.byKey(const Key('concept-workspace-info-pane')), findsNothing);
    await tester.tap(find.byKey(const Key('concept-workspace-toggle-canvas')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('concept-workspace-toggle-gallery')));
    await tester.pump();
    expect(
        find.byKey(const Key('concept-workspace-gallery-pane')), findsNothing);
    expect(find.byKey(const Key('concept-workspace-concepts-pane')), findsOne);
    await tester
        .tap(find.byKey(const Key('concept-workspace-toggle-concepts')));
    await tester.pump();
    expect(find.byKey(const Key('concept-workspace-concepts-pane')), findsOne);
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

  testWidgets('Info edits and saves Concept metadata in place', (tester) async {
    final now = DateTime(2026, 10, 12);
    final concept = Concept(
      id: 'concept',
      title: 'Editorial noir',
      createdAt: now,
      updatedAt: now,
    );
    Concept? saved;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 320,
          child: ConceptInfoPanel(
            concept: concept,
            selectedCount: 0,
            onSave: (value) async => saved = value,
            cover: const SizedBox(),
            memo: const SizedBox(height: 48),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('concept-info-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('concept-info-editor')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('concept-info-title-field')),
      'Updated concept',
    );
    await tester.enterText(
      find.byKey(const Key('concept-info-location-field')),
      'Studio 12',
    );
    await tester.tap(find.byKey(const Key('concept-info-save')));
    await tester.pumpAndSettle();

    expect(saved?.title, 'Updated concept');
    expect(saved?.location, 'Studio 12');
    expect(find.byKey(const Key('concept-info-editor')), findsNothing);
  });

  testWidgets('leaving Canvas cancels a pending reference drop',
      (tester) async {
    var entered = 0;
    var left = 0;
    var dropped = 0;
    final reference = ConceptReference(
      id: 'reference',
      conceptId: 'concept',
      photoId: 'photo',
      order: 0,
    );
    final payload = ConceptReferenceDragPayload([reference]);
    await tester.pumpWidget(MaterialApp(
      home: ConceptCanvasDropRegion(
        onDragEntered: (_, __) => entered++,
        onDragMoved: (_) {},
        onDropped: (_) => dropped++,
        onDragLeft: () => left++,
        child: const SizedBox.expand(key: Key('drop-region')),
      ),
    ));

    final target = tester.widget<DragTarget<ConceptReferenceDragPayload>>(
      find.byType(DragTarget<ConceptReferenceDragPayload>),
    );
    expect(
      target.onWillAcceptWithDetails!(
        DragTargetDetails(data: payload, offset: const Offset(300, 200)),
      ),
      isTrue,
    );
    target.onLeave!(payload);

    expect(entered, 1);
    expect(left, 1);
    expect(dropped, 0);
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
