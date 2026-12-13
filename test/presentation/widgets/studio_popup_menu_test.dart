import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/navigation/studio_page_route.dart';
import 'package:nai_huishi/presentation/widgets/left_to_right_reveal.dart';
import 'package:nai_huishi/presentation/widgets/studio_background.dart';
import 'package:nai_huishi/presentation/widgets/studio_popup_menu.dart';

void main() {
  testWidgets(
      'StudioPopupMenuButton clips menu and renders rounded-rectangle item inkwell',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
        home: Scaffold(
          body: Center(
            child: StudioPopupMenuButton<String>(
              key: const ValueKey('test-studio-menu'),
              itemBuilder: (_) => const [
                StudioPopupMenuItem<String>(
                  value: 'import',
                  child: Text('导入图片'),
                ),
                StudioPopupMenuItem<String>(
                  value: 'folder',
                  selected: true,
                  child: Text('新建文件夹'),
                ),
                studioPopupMenuDivider,
                StudioPopupMenuItem<String>(
                  value: 'organize',
                  child: Text('整理图片'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('test-studio-menu')));
    await tester.pumpAndSettle();

    final itemText = find.text('导入图片');
    expect(itemText, findsOneWidget);

    final inkWell = tester.widget<InkWell>(
      find.ancestor(of: itemText, matching: find.byType(InkWell)).first,
    );
    expect(inkWell.borderRadius, BorderRadius.circular(10));
    expect(
      inkWell.customBorder,
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    );

    final selectedMaterial = tester.widget<Material>(
      find
          .ancestor(
            of: find.text('新建文件夹'),
            matching: find.byWidgetPredicate(
              (w) => w is Material && w.type == MaterialType.canvas,
            ),
          )
          .first,
    );
    expect(selectedMaterial.borderRadius, BorderRadius.circular(10));
    expect(selectedMaterial.clipBehavior, Clip.antiAlias);
    expect(selectedMaterial.color, isNot(Colors.transparent));

    final menuMaterial = tester.widget<Material>(
      find
          .ancestor(
            of: itemText,
            matching: find.byWidgetPredicate(
              (w) => w is Material && w.type == MaterialType.card,
            ),
          )
          .first,
    );
    expect(menuMaterial.clipBehavior, Clip.antiAlias);
    expect(
      menuMaterial.shape,
      isA<RoundedRectangleBorder>().having(
        (s) => s.borderRadius,
        'borderRadius',
        BorderRadius.circular(16),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('studioPageRoute respects disableAnimations and slides horizontally',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('route-reduced'),
        home: Builder(
          builder: (outerContext) => MediaQuery(
            data: MediaQuery.of(outerContext).copyWith(disableAnimations: true),
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/second',
                      builder: (_) => const Scaffold(body: Text('第二页')),
                    ),
                  ),
                  child: const Text('跳转'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('跳转'));
    await tester.pump();
    expect(find.text('第二页'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        key: const ValueKey('route-animated'),
        home: Builder(
          builder: (outerContext) => MediaQuery(
            data:
                MediaQuery.of(outerContext).copyWith(disableAnimations: false),
            child: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/second-animated',
                      builder: (_) => const Scaffold(body: Text('动画页')),
                    ),
                  ),
                  child: const Text('动画跳转'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('动画跳转'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.ancestor(
        of: find.text('动画页'),
        matching: find.byType(SlideTransition),
      ),
      findsWidgets,
    );
    await tester.pumpAndSettle();
    expect(find.text('动画页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'LeftToRightReveal clips only while moving, without a shader layer',
      (tester) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 300),
    );
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LeftToRightReveal(
            animation: controller,
            start: 0.0,
            end: 1.0,
            reduceMotion: true,
            child: const Text('无动画内容'),
          ),
        ),
      ),
    );
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.text('无动画内容'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LeftToRightReveal(
            animation: controller,
            start: 0.0,
            end: 1.0,
            reduceMotion: false,
            child: const Text('渐显内容'),
          ),
        ),
      ),
    );
    controller.value = 0.5;
    await tester.pump();
    expect(find.byType(ShaderMask), findsNothing);
    final clip = find.descendant(
      of: find.byType(LeftToRightReveal),
      matching: find.byType(ClipRect),
    );
    expect(tester.widget<ClipRect>(clip).clipBehavior, Clip.hardEdge);

    controller.value = 1.0;
    await tester.pump();
    expect(tester.widget<ClipRect>(clip).clipBehavior, Clip.none);
    expect(find.byType(ShaderMask), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'capture pressed StudioPopupMenu highlight previews across themes',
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
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final boundaryKey = GlobalKey();
    for (final mode in AppearanceMode.values) {
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildNaiHuishiAppearanceTheme(mode),
            home: Scaffold(
              body: Stack(
                children: [
                  const Positioned.fill(child: StudioBackground()),
                  SafeArea(
                    child: Align(
                      alignment: Alignment.topRight,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 58, right: 16),
                        child: StudioPopupMenuButton<String>(
                          key: ValueKey('capture-menu-${mode.name}'),
                          offset: const Offset(0, 6),
                          borderRadius: BorderRadius.circular(14),
                          itemBuilder: (_) => const [
                            StudioPopupMenuItem<String>(
                              value: 'import',
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.add_photo_alternate_outlined,
                                      size: 18),
                                  SizedBox(width: 10),
                                  Text('导入图片'),
                                ],
                              ),
                            ),
                            StudioPopupMenuItem<String>(
                              value: 'folder',
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.create_new_folder_outlined,
                                      size: 18),
                                  SizedBox(width: 10),
                                  Text('新建文件夹'),
                                ],
                              ),
                            ),
                            StudioPopupMenuItem<String>(
                              value: 'organize',
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.checklist_rounded, size: 18),
                                  SizedBox(width: 10),
                                  Text('整理图片'),
                                ],
                              ),
                            ),
                          ],
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              color: Colors.grey.withValues(alpha: 0.2),
                            ),
                            child: const Icon(Icons.apps_rounded, size: 20),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(ValueKey('capture-menu-${mode.name}')));
      await tester.pumpAndSettle();

      final pressPos = tester.getCenter(find.text('导入图片'));
      final gesture = await tester.startGesture(pressPos);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pump(const Duration(milliseconds: 220));

      final boundary = boundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file =
            File('build/frontend-preview/popup-menu-${mode.name}-pressed.png');
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });

      await gesture.up();
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });
}
