import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/data/datasources/local/inpaint_workspace_draft_store.dart';
import 'package:nai_huishi/domain/entities/inpaint_workspace.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences preferences;
  late InpaintWorkspaceDraftStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    store = InpaintWorkspaceDraftStore(preferences);
  });

  test('saves and restores a full inpaint workspace draft faithfully',
      () async {
    const draft = InpaintWorkspaceDraft(
      sourcePath: '/docs/generated_images/inpaint_source_100.png',
      worldBox: InpaintViewport(x: 12.5, y: 24.0, width: 512.0, height: 768.0),
      strokes: [
        InpaintStroke(
          target: InpaintPaintTarget.mask,
          mode: InpaintStrokeMode.paint,
          type: InpaintStrokeType.path,
          size: 48.0,
          points: [InpaintPoint(10, 20), InpaintPoint(30.5, 40.25)],
          start: InpaintPoint(10, 20),
          square: false,
        ),
        InpaintStroke(
          target: InpaintPaintTarget.image,
          mode: InpaintStrokeMode.erase,
          type: InpaintStrokeType.rectangle,
          size: 32.0,
          color: 0xff112233,
          opacity: 0.75,
          square: true,
          points: [InpaintPoint(50, 60)],
          rectangle: Rect.fromLTWH(5, 6, 70, 80),
        ),
      ],
      resultLayers: [
        InpaintResultLayer(
          id: 'layer-1',
          name: '重绘 1',
          imagePath: '/docs/generated_images/inpaint_layer_101_1.png',
          width: 512,
          height: 768,
          worldRect: InpaintViewport(x: 10, y: 20, width: 512, height: 768),
          visible: true,
        ),
        InpaintResultLayer(
          id: 'layer-2',
          name: '重绘 2',
          imagePath: '/docs/generated_images/inpaint_layer_102_1.png',
          width: 512,
          height: 512,
          worldRect: InpaintViewport(x: 30, y: 40, width: 512, height: 512),
          visible: false,
        ),
      ],
      candidates: [
        InpaintReviewCandidate(
          InpaintCandidate(
            id: 'cand-1',
            imagePath: '/docs/generated_images/nai_101.png',
            baseImagePath: '/docs/generated_images/inpaint_101_w1_base.png',
            workspaceImagePath: '/docs/generated_images/inpaint_source_100.png',
            maskImagePath: '/docs/generated_images/inpaint_101_w1_mask.png',
            worldRect: InpaintViewport(x: 12.5, y: 24, width: 512, height: 768),
            status: InpaintCandidateStatus.kept,
            seed: 424242,
          ),
          '/docs/generated_images/inpaint_layer_101_1.png',
          '/docs/generated_images/inpaint_compare_101_w1_1.png',
          '/docs/generated_images/inpaint_101_w1_before.png',
          512,
          768,
        ),
      ],
      selectedCandidateId: 'cand-1',
      reviewOpen: true,
      layerSequence: 2,
      expandPixels: 14,
      featherPixels: 18,
      inpaintStrength: 0.72,
      disabledOriginalImage: true,
      colorCorrect: false,
      squareBrush: true,
      brushSizeLevel: 7,
      showMask: false,
    );

    await store.save(draft);
    final loaded = store.load();
    expect(loaded, draft);

    await store.clear();
    expect(store.load(), isNull);
  });

  test('returns null cleanly on malformed or incomplete stored payloads',
      () async {
    await preferences.setString(
      AppConstants.keyInpaintWorkspaceDraft,
      '{corrupt-json',
    );
    expect(store.load(), isNull);

    await preferences.setString(
      AppConstants.keyInpaintWorkspaceDraft,
      '{"strokes":[]}',
    );
    expect(store.load(), isNull);
  });

  test('clamps out-of-range numeric settings and skips corrupt array items',
      () async {
    await preferences.setString(
      AppConstants.keyInpaintWorkspaceDraft,
      '''
      {
        "sourcePath": "/docs/generated_images/inpaint_source_1.png",
        "strokes": ["bad", {"size": 16, "points": [[1, 2]]}],
        "resultLayers": [{"id": "bad"}, {"id": "l1", "name": "重绘 1", "imagePath": "/a.png", "width": 64, "height": 64, "worldRect": {"x": 0, "y": 0, "width": 64, "height": 64}}],
        "expandPixels": 999,
        "featherPixels": -5,
        "inpaintStrength": 2.5,
        "brushSizeLevel": 99
      }
      ''',
    );

    final loaded = store.load();
    expect(loaded, isNotNull);
    expect(loaded!.strokes, hasLength(1));
    expect(loaded.strokes.single.points, [const InpaintPoint(1, 2)]);
    expect(loaded.resultLayers, hasLength(1));
    expect(loaded.resultLayers.single.id, 'l1');
    expect(loaded.expandPixels, 32);
    expect(loaded.featherPixels, 0);
    expect(loaded.inpaintStrength, 1.0);
    expect(loaded.brushSizeLevel, 10);
  });
}
