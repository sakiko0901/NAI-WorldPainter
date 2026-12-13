import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/domain/entities/vibe_encoding.dart';
import 'package:nai_huishi/domain/repositories/vibe_encoding_repository.dart';
import 'package:nai_huishi/domain/usecases/manage_vibe_encodings.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/pages/vibe_encoding_library_page.dart';
import 'package:nai_huishi/presentation/viewmodels/vibe_encoding_viewmodel.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory fixtures;
  late File fixtureImage;
  late _FakeVibeEncodingRepository repo;
  late VibeEncodingViewModel vm;

  setUp(() async {
    await sl.reset();
    fixtures = Directory.systemTemp.createTempSync('vibe-library-');
    fixtureImage = File(p.join(fixtures.path, 'thumb.png'))
      ..writeAsBytesSync(
        img.encodePng(
          img.Image(width: 120, height: 160)
            ..clear(img.ColorRgba8(98, 134, 192, 255)),
        ),
      );
    repo = _FakeVibeEncodingRepository(fixtureImage.path);
    final useCase = ManageVibeEncodingsUseCase(repo);
    sl.registerSingleton<ManageVibeEncodingsUseCase>(useCase);
    vm = VibeEncodingViewModel(useCase);
  });

  tearDown(() async {
    await sl.reset();
    vm.dispose();
    if (fixtures.existsSync()) {
      fixtures.deleteSync(recursive: true);
    }
  });

  List<VibeEncoding> sampleEntries({String Function(String name)? pickThumb}) {
    String thumb(String name) => pickThumb?.call(name) ?? fixtureImage.path;
    final now = DateTime(2026, 11, 29, 18, 30);
    return [
      VibeEncoding(
        id: 1,
        title: '星夜水彩氛围',
        thumbnailPath: thumb('style_001.jpg'),
        encodedModel: 'nai-diffusion-5-full',
        informationExtracted: 0.85,
        createdAt: now.subtract(const Duration(days: 2)),
        updatedAt: now.subtract(const Duration(hours: 1)),
      ),
      VibeEncoding(
        id: 2,
        title: 'Azure Glow Rim',
        thumbnailPath: thumb('style_002.jpg'),
        encodedModel: 'nai-diffusion-4-5-full',
        informationExtracted: 1.0,
        createdAt: now.subtract(const Duration(days: 3)),
        updatedAt: now.subtract(const Duration(hours: 4)),
      ),
      VibeEncoding(
        id: 3,
        title: '晨雾柔和光影',
        thumbnailPath: thumb('style_003.jpg'),
        encodedModel: 'nai-diffusion-4-full',
        informationExtracted: 0.72,
        createdAt: now.subtract(const Duration(days: 5)),
        updatedAt: now.subtract(const Duration(days: 1)),
      ),
    ];
  }

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('entrance retains Vibe card, thumbnail and search field state',
      (tester) async {
    usePhoneViewport(tester);
    repo.items.addAll(sampleEntries());
    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
      home: VibeEncodingLibraryPage(viewModel: vm),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final card = find.byKey(const ValueKey('vibe-card-1'));
    final thumb = find.descendant(of: card, matching: find.byType(Image));
    final search = find.byKey(const ValueKey('vibe-library-search'));
    final initialCard = tester.state(card);
    final initialThumb = tester.state(thumb);
    final initialSearch = tester.state(search);
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.descendant(of: card, matching: find.byType(BackdropFilter)),
        findsNothing);
    await tester.pumpAndSettle();
    expect(tester.state(card), same(initialCard));
    expect(tester.state(thumb), same(initialThumb));
    expect(tester.state(search), same(initialSearch));
  });

  testWidgets('renders glass-shadow Vibe encoding cards, searches, and sorts',
      (tester) async {
    usePhoneViewport(tester);
    repo.items.addAll(sampleEntries());

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
        home: VibeEncodingLibraryPage(viewModel: vm),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Vibe 编码库'), findsOneWidget);
    expect(find.text('星夜水彩氛围'), findsOneWidget);
    expect(find.text('Azure Glow Rim'), findsOneWidget);
    expect(find.text('晨雾柔和光影'), findsOneWidget);
    expect(find.text('V5'), findsOneWidget);
    expect(find.text('V4.5'), findsOneWidget);
    expect(find.text('V4'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsWidgets);

    await tester.enterText(
      find.byKey(const ValueKey('vibe-library-search')),
      '星夜',
    );
    await tester.pumpAndSettle();
    expect(find.text('星夜水彩氛围'), findsOneWidget);
    expect(find.text('Azure Glow Rim'), findsNothing);
    expect(find.text('筛选结果 1 / 3'), findsOneWidget);

    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.text('共 3 个氛围编码'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('vibe-library-actions-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按名称排序').last);
    await tester.pumpAndSettle();

    final azureLeft =
        tester.getTopLeft(find.byKey(const ValueKey('vibe-card-2')));
    final starLeft =
        tester.getTopLeft(find.byKey(const ValueKey('vibe-card-1')));
    expect(azureLeft.dx, lessThan(starLeft.dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('card popup menu renames and deletes encoding cleanly',
      (tester) async {
    usePhoneViewport(tester);
    repo.items.addAll(sampleEntries());

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNaiHuishiAppearanceTheme(AppearanceMode.light),
        home: VibeEncodingLibraryPage(viewModel: vm),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('vibe-card-menu-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, '极光夜色氛围');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('极光夜色氛围'), findsOneWidget);
    expect(repo.items.firstWhere((e) => e.id == 1).title, '极光夜色氛围');

    await tester.tap(find.byKey(const ValueKey('vibe-card-menu-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('vibe-card-2')), findsNothing);
    expect(repo.items.any((e) => e.id == 2), isFalse);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'tapping a card opens frosted detail window and syncs rename and delete',
      (tester) async {
    usePhoneViewport(tester);
    repo.items.addAll(sampleEntries());

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNaiHuishiAppearanceTheme(AppearanceMode.coffeePaper),
        home: VibeEncodingLibraryPage(viewModel: vm),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('vibe-card-1')));
    await tester.pumpAndSettle();

    final window = find.byKey(const ValueKey('vibe-detail-window-1'));
    expect(window, findsOneWidget);
    final origin = tester.getTopLeft(window);
    final panel = tester.widget<Material>(window);
    for (var i = 0; i < 2; i++) {
      await tester.timedDragFrom(origin + const Offset(100, 24),
          const Offset(0, 48), const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(window), origin);
      expect(tester.widget<Material>(window), same(panel));
    }
    expect(
      find.descendant(of: window, matching: find.text('信息提取 0.85')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: window, matching: find.text('下载 .naiv4vibe')),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: window, matching: find.text('重命名')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '晴空银发氛围');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: window, matching: find.text('晴空银发氛围')),
      findsOneWidget,
    );

    await tester.tap(find.descendant(of: window, matching: find.text('删除')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(window, findsNothing);
    expect(find.byKey(const ValueKey('vibe-card-1')), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty state and disableAnimations render without ShaderMask',
      (tester) async {
    usePhoneViewport(tester);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: VibeEncodingLibraryPage(viewModel: vm),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('暂无已保存的氛围编码'), findsOneWidget);
    expect(find.text('导入 .naiv4vibe'), findsOneWidget);

    repo.items.addAll(sampleEntries());
    await vm.load();
    await tester.pumpAndSettle();
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.text('星夜水彩氛围'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capture vibe encoding library previews across themes',
      (tester) async {
    if (!const bool.fromEnvironment('FRONTEND_CAPTURE')) return;
    final fontPath = Platform.environment['FRONTEND_QA_FONT'];
    if (fontPath != null && File(fontPath).existsSync()) {
      final bytes = File(fontPath).readAsBytesSync();
      for (final family in ['Microsoft YaHei', 'Roboto']) {
        await (FontLoader(family)
              ..addFont(Future.value(ByteData.sublistView(bytes))))
            .load();
      }
    }
    final manifest =
        jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
    for (final family in manifest.cast<Map<String, dynamic>>()) {
      final loader = FontLoader(family['family'] as String);
      for (final font
          in (family['fonts'] as List).cast<Map<String, dynamic>>()) {
        loader.addFont(rootBundle.load(font['asset'] as String));
      }
      await loader.load();
    }

    usePhoneViewport(tester);

    String sample(String name) {
      final f = File('assets/style_presets/$name');
      return f.existsSync() ? f.absolute.path : fixtureImage.path;
    }

    final now = DateTime(2026, 11, 29, 19, 10);
    repo.items
      ..addAll(sampleEntries(pickThumb: sample))
      ..add(
        VibeEncoding(
          id: 4,
          title: '古风暮雪意境',
          thumbnailPath: sample('style_004.jpg'),
          encodedModel: 'nai-diffusion-5-full',
          informationExtracted: 0.90,
          createdAt: now.subtract(const Duration(days: 6)),
          updatedAt: now.subtract(const Duration(days: 2)),
        ),
      );

    final boundaryKey = GlobalKey();
    Future<void> capture(String name) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      final boundary = boundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/frontend-preview/$name');
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    }

    for (final mode in AppearanceMode.values) {
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildNaiHuishiAppearanceTheme(mode),
            home: VibeEncodingLibraryPage(
              key: ValueKey('vibe-capture-${mode.name}'),
              viewModel: vm,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 520));
      await capture('vibe-library-${mode.name}-grid.png');

      if (mode == AppearanceMode.dark) {
        await tester.tap(find.byKey(const ValueKey('vibe-card-menu-2')));
        await tester.pumpAndSettle();
        final pressGesture =
            await tester.startGesture(tester.getCenter(find.text('重命名')));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 220));
        await capture('vibe-library-dark-menu-pressed.png');
        await pressGesture.cancel();
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 200));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('vibe-card-1')));
        await tester.pump(const Duration(milliseconds: 600));
        await capture('vibe-library-dark-detail.png');
        await tester.tap(find.byTooltip('关闭详情'));
        await tester.pumpAndSettle();
      }
    }

    repo.items.clear();
    await vm.load();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
          home: VibeEncodingLibraryPage(
            key: const ValueKey('vibe-capture-empty'),
            viewModel: vm,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await capture('vibe-library-dark-empty.png');
    expect(tester.takeException(), isNull);
  });
}

class _FakeVibeEncodingRepository implements VibeEncodingRepository {
  _FakeVibeEncodingRepository(this.defaultThumbPath);

  final String defaultThumbPath;
  final List<VibeEncoding> items = [];

  @override
  Future<VibeEncoding> createFromEncoding({
    required String title,
    required String encodedVibe,
    required String sourceImagePath,
    String? encodedModel,
    double informationExtracted = 1.0,
    String? sourceHash,
  }) async {
    final now = DateTime.now();
    final created = VibeEncoding(
      id: items.length + 1,
      title: title,
      thumbnailPath: defaultThumbPath,
      sourceImagePath: sourceImagePath,
      encodedVibe: encodedVibe,
      encodedModel: encodedModel,
      informationExtracted: informationExtracted,
      sourceHash: sourceHash,
      createdAt: now,
      updatedAt: now,
    );
    items.add(created);
    return created;
  }

  @override
  Future<List<VibeEncoding>> createManyFromEncodings({
    required String titlePrefix,
    required String sourceImagePath,
    required List<String> encodedVibes,
    String? encodedModel,
    double informationExtracted = 1.0,
    String? sourceHash,
  }) async =>
      const [];

  @override
  Future<void> delete(int id) async {
    items.removeWhere((item) => item.id == id);
  }

  @override
  Future<VibeEncoding?> findBySourceImagePath(String path) async => null;

  @override
  Future<List<VibeEncoding>> getAll() async => List.of(items);

  @override
  Future<VibeEncoding?> getById(int id) async {
    for (final item in items) {
      if (item.id == id) return item;
    }
    return null;
  }

  @override
  Future<VibeEncoding> updateTitle(VibeEncoding encoding, String title) async {
    final index = items.indexWhere((item) => item.id == encoding.id);
    final updated = encoding.copyWith(title: title, updatedAt: DateTime.now());
    if (index >= 0) items[index] = updated;
    return updated;
  }
}
