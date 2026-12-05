import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/data/datasources/local/official_novelai_token_store.dart';
import 'package:nai_huishi/data/datasources/remote/official_novelai_api_service.dart';
import 'package:nai_huishi/data/datasources/remote/wd_tagger_api_service.dart';
import 'package:nai_huishi/domain/entities/api_endpoint.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/domain/entities/image_tag_result.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/pages/image_tag_page.dart';
import 'package:nai_huishi/presentation/pages/settings_page.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/image_tag_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/settings_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/image_tag_workspace.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/chat_memory_fake.dart';

const _capturePreview = bool.fromEnvironment('FRONTEND_CAPTURE');

void main() {
  late Directory directory;
  var picks = 0;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('image-tag-workspace-');
    picks = 0;
  });

  tearDown(() async {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    directory.deleteSync(recursive: true);
    if (sl.isRegistered<ImageTagViewModel>()) {
      sl.unregister<ImageTagViewModel>();
    }
    if (sl.isRegistered<SharedPreferences>()) {
      sl.unregister<SharedPreferences>();
    }
    if (sl.isRegistered<GenerationViewModel>()) {
      sl.unregister<GenerationViewModel>();
    }
  });

  Future<void> openWorkspace(
    WidgetTester tester, {
    String? path,
    bool blur = true,
    bool busy = false,
    AppearanceMode appearance = AppearanceMode.dark,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiAppearanceTheme(
        appearance,
        frostedGlassEnabled: blur,
      ),
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          children: [
            ImageTagWorkspace(
              imagePath: path,
              busy: busy,
              onPickImage: () => picks++,
            ),
          ],
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> settleImages(WidgetTester tester) async {
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      final images = tester.widgetList<RawImage>(find.byType(RawImage));
      if (images.isNotEmpty && images.every((image) => image.image != null)) {
        await tester.pump();
        return;
      }
    }
    fail('Workspace image did not load');
  }

  testWidgets('empty workspace renders compact card and opens image picker',
      (tester) async {
    await openWorkspace(tester);
    final frame = find.byKey(const ValueKey('image-tag-workspace'));
    final size = tester.getSize(frame);
    expect(size.width, 361);
    expect(size.height, closeTo(224, 4));
    await tester.tap(find.text('点击选择图片'));
    expect(picks, 1);
    expect(tester.takeException(), isNull);
  });

  for (final dimensions in [
    const Size(240, 360),
    const Size(360, 180),
    const Size(300, 300),
    const Size(480, 270),
    const Size(120, 600),
  ]) {
    testWidgets(
      'rounded border fits $dimensions exactly without letterboxing gaps',
      (tester) async {
        final file = File(
          '${directory.path}/preview_${dimensions.width.toInt()}x${dimensions.height.toInt()}.png',
        )..writeAsBytesSync(img.encodePng(img.Image(
            width: dimensions.width.toInt(),
            height: dimensions.height.toInt(),
          )));
        await openWorkspace(tester, path: file.path);
        await settleImages(tester);
        final foreground =
            find.byKey(ValueKey('image-tag-preview-${file.path}'));
        final frame = find.byKey(const ValueKey('image-tag-workspace'));

        final frameSize = tester.getSize(frame);
        final imageSize = tester.getSize(foreground);
        final expectedAspect = dimensions.width / dimensions.height;
        final actualAspect = frameSize.width / frameSize.height;

        expect(tester.widget<Image>(foreground).fit, BoxFit.cover);
        expect(imageSize.width, closeTo(frameSize.width, 0.5));
        expect(imageSize.height, closeTo(frameSize.height, 0.5));
        expect(frameSize.height, lessThanOrEqualTo(852 * 0.62 + 1));
        expect(frameSize.width, lessThanOrEqualTo(361.5));
        // For non-extreme ratios, frame aspect matches image aspect exactly
        if (expectedAspect >= 0.25 && expectedAspect <= 4.0) {
          expect(actualAspect, closeTo(expectedAspect, 0.03));
        }
        expect(
          find.ancestor(of: foreground, matching: find.byType(ClipRRect)),
          findsOneWidget,
        );
        expect(find.byType(ImageFiltered), findsNothing);
        await tester.tap(foreground);
        expect(picks, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('busy state blocks replacement across light/coffeePaper themes',
      (tester) async {
    final file = File('${directory.path}/preview.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 120, height: 180)));
    await openWorkspace(
      tester,
      path: file.path,
      blur: false,
      busy: true,
      appearance: AppearanceMode.coffeePaper,
    );
    await settleImages(tester);
    expect(find.byType(ImageFiltered), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('image-tag-workspace')));
    expect(picks, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing image offers replacement without a broken layout',
      (tester) async {
    await openWorkspace(tester, path: '${directory.path}/missing.png');
    for (var i = 0;
        i < 60 && find.text('无法读取图片，点击重新选择').evaluate().isEmpty;
        i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.tap(find.text('无法读取图片，点击重新选择'));
    expect(picks, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'ImageTagPage displays metadata directly without per-tag selection chips',
      (tester) async {
    final file = File('${directory.path}/sample.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 160, height: 240)));

    const cachedResult = ImageTagResult(
      source: TagSource.comfyuiMetadata,
      general: [
        TagEntry(tag: '1girl', confidence: 1.0),
        TagEntry(tag: 'starlit sky', confidence: 1.0),
      ],
      rawPrompt: '1girl, starlit sky, watercolor',
      negativePrompt: 'lowres, blurry',
      modelName: 'illustriousXL_v2',
      metadata: {
        'seed': 424242,
        'steps': 30,
        'scale': 6.5,
        'sampler': 'dpmpp_2m_sde',
        'width': 1024,
        'height': 1536,
      },
      loras: [
        ParsedLora(
          name: 'watercolor_dream',
          weight: 0.85,
          clipWeight: 0.7,
          hash: '9f8e7d6c',
        ),
      ],
      characters: [
        CharacterSpec(
          prompt: 'girl, white dress',
          uc: 'hat',
          centerX: 0.3,
          centerY: 0.5,
        ),
      ],
      useCoords: true,
      rawMetadata: '{"7":{"class_type":"KSampler"}}',
    );

    SharedPreferences.setMockInitialValues({
      AppConstants.keyImageTagImagePath: file.path,
      AppConstants.keyImageTagMode: TagAnalysisMode.naiMetadata.index,
      AppConstants.keyImageTagResultJson: jsonEncode(cachedResult.toJson()),
    });
    final prefs = await SharedPreferences.getInstance();
    sl.registerSingleton<SharedPreferences>(prefs);
    sl.registerSingleton<ImageTagViewModel>(
      ImageTagViewModel(
        useCase: FakeAnalyzeImageTagsUseCase(const WdTaggerResult()),
      ),
    );

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
      home: const ImageTagPage(),
    ));
    await tester.pumpAndSettle();

    // Unified mode selector replaces separate NAI / SD toggles
    expect(find.text('原图元数据解析'), findsOneWidget);
    expect(find.text('SD 原图分析'), findsNothing);

    // No per-tag selection buttons exist
    expect(find.text('全选'), findsNothing);
    expect(find.text('反选'), findsNothing);
    expect(find.text('复制全部选中'), findsNothing);

    // Direct structured metadata cards render cleanly
    await tester.scrollUntilVisible(
      find.text('illustriousXL_v2'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('ComfyUI'), findsOneWidget);
    expect(find.text('1girl, starlit sky, watercolor'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('lowres, blurry'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('负向提示词'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('watercolor_dream'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('#9f8e7d6c'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('原始元数据'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('原始元数据'));
    await tester.pumpAndSettle();
    expect(find.text('{"7":{"class_type":"KSampler"}}'), findsNothing);
    await tester.tap(find.text('原始元数据'));
    await tester.pumpAndSettle();
    expect(find.text('{"7":{"class_type":"KSampler"}}'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('capture tools and image analysis visual previews',
      (tester) async {
    Future<void> captureBoundary(GlobalKey key, String name) async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
      final bytes = await tester
          .runAsync(() => image!.toByteData(format: ui.ImageByteFormat.png));
      image!.dispose();
      final outDir = Directory('build/frontend-preview')
        ..createSync(recursive: true);
      File('${outDir.path}/$name.png')
          .writeAsBytesSync(bytes!.buffer.asUint8List());
    }

    img.Image gradientArt(int w, int h, bool warm) {
      final canvas = img.Image(width: w, height: h);
      for (var y = 0; y < h; y++) {
        final ty = y / h;
        for (var x = 0; x < w; x++) {
          final tx = x / w;
          final r = warm
              ? (40 + 185 * tx + 30 * (1 - ty)).round().clamp(0, 255)
              : (26 + 85 * tx + 110 * (1 - ty)).round().clamp(0, 255);
          final g = warm
              ? (55 + 95 * (1 - tx) + 75 * ty).round().clamp(0, 255)
              : (90 + 115 * (1 - ty) + 35 * tx).round().clamp(0, 255);
          final b = warm
              ? (95 + 110 * (1 - ty) + 40 * tx).round().clamp(0, 255)
              : (140 + 95 * (1 - tx * 0.5)).round().clamp(0, 255);
          canvas.setPixelRgba(x, y, r, g, b, 255);
        }
      }
      return canvas;
    }

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    // 1. Tools Page across all 3 themes
    if (sl.isRegistered<SettingsViewModel>()) sl.unregister<SettingsViewModel>();
    if (sl.isRegistered<OfficialNovelAiTokenStore>()) {
      sl.unregister<OfficialNovelAiTokenStore>();
    }
    if (sl.isRegistered<OfficialNovelAiApiService>()) {
      sl.unregister<OfficialNovelAiApiService>();
    }
    final fakeSettings = _PreviewSettingsFake();
    sl.registerSingleton<SettingsViewModel>(fakeSettings);
    sl.registerSingleton<OfficialNovelAiTokenStore>(_PreviewTokenStore());
    sl.registerSingleton<OfficialNovelAiApiService>(_PreviewOfficialApi());
    addTearDown(() {
      if (sl.isRegistered<SettingsViewModel>()) sl.unregister<SettingsViewModel>();
      if (sl.isRegistered<OfficialNovelAiTokenStore>()) {
        sl.unregister<OfficialNovelAiTokenStore>();
      }
      if (sl.isRegistered<OfficialNovelAiApiService>()) {
        sl.unregister<OfficialNovelAiApiService>();
      }
      fakeSettings.dispose();
    });

    for (final mode in AppearanceMode.values) {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildNaiHuishiAppearanceTheme(mode),
          home: SettingsPage(
            appearanceMode: mode,
            onAppearanceChanged: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await captureBoundary(key, 'tools-${mode.name}');
    }

    // 2. Image Analysis page (wide + portrait + metadata cards)
    final wideFile = File('${directory.path}/wide.png')
      ..writeAsBytesSync(img.encodePng(gradientArt(640, 360, false)));
    final portraitFile = File('${directory.path}/portrait.png')
      ..writeAsBytesSync(img.encodePng(gradientArt(420, 620, true)));

    const sampleResult = ImageTagResult(
      source: TagSource.comfyuiMetadata,
      general: [
        TagEntry(tag: '1girl', confidence: 1.0),
        TagEntry(tag: 'blue hair', confidence: 1.0),
        TagEntry(tag: 'starlit sky', confidence: 1.0),
      ],
      rawPrompt:
          '1girl, solo, blue hair, starlit sky, watercolor lighting, masterpiece, best quality',
      negativePrompt: 'lowres, bad anatomy, blurry, extra fingers',
      modelName: 'illustriousXL_v2',
      metadata: {
        'seed': 42424299,
        'steps': 28,
        'scale': 6.5,
        'sampler': 'dpmpp_2m_sde',
        'noise_schedule': 'karras',
        'width': 1024,
        'height': 1536,
      },
      loras: [
        ParsedLora(
          name: 'watercolor_dream_v2',
          weight: 0.85,
          clipWeight: 0.7,
          hash: '9f8e7d6c',
        ),
      ],
      characters: [
        CharacterSpec(
          prompt: 'girl, silver dress, looking at viewer, gentle smile',
          uc: 'hat, glasses',
          centerX: 0.5,
          centerY: 0.5,
        ),
      ],
      useCoords: true,
      rawMetadata: '{"7":{"class_type":"KSampler","inputs":{"steps":28}}}',
    );

    SharedPreferences.setMockInitialValues({
      AppConstants.keyImageTagImagePath: wideFile.path,
      AppConstants.keyImageTagMode: TagAnalysisMode.naiMetadata.index,
      AppConstants.keyImageTagResultJson: jsonEncode(sampleResult.toJson()),
    });
    final prefs = await SharedPreferences.getInstance();
    sl.registerSingleton<SharedPreferences>(prefs);
    final tagVm = ImageTagViewModel(
      useCase: FakeAnalyzeImageTagsUseCase(const WdTaggerResult()),
    );
    sl.registerSingleton<ImageTagViewModel>(tagVm);

    for (final mode in AppearanceMode.values) {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildNaiHuishiAppearanceTheme(mode),
          home: const ImageTagPage(),
        ),
      ));
      await tester.pumpAndSettle();
      await settleImages(tester);
      await captureBoundary(key, 'image-tag-${mode.name}-wide');
      if (mode == AppearanceMode.dark) {
        await tester.drag(find.byType(ListView).first, const Offset(0, -680));
        await tester.pumpAndSettle();
        await captureBoundary(key, 'image-tag-dark-metadata');
      }
    }

    // Portrait rounded border capture
    await tagVm.setImagePath(portraitFile.path);
    final portraitKey = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: portraitKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
        home: const ImageTagPage(),
      ),
    ));
    await tester.pumpAndSettle();
    await settleImages(tester);
    await captureBoundary(portraitKey, 'image-tag-dark-portrait');
  }, skip: !_capturePreview);
}

class _PreviewSettingsFake extends ChangeNotifier implements SettingsViewModel {
  @override
  List<ApiEndpoint> endpoints(ImageProviderType provider) => const [];

  @override
  Future<void> loadSettings() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PreviewTokenStore extends OfficialNovelAiTokenStore {
  @override
  Future<String?> read() async => 'preview-token';
}

class _PreviewOfficialApi extends OfficialNovelAiApiService {
  @override
  Future<OfficialNovelAiV5Usage?> fetchV5Usage(String token) async =>
      OfficialNovelAiV5Usage(
        percent: 68,
        isNegative: false,
        tier: 3,
        fixedTrainingStepsLeft: 4079,
        expiresAt: DateTime.utc(2026, 12, 13, 17, 0),
      );
}
