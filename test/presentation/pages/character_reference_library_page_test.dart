import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:nai_huishi/data/repositories/character_reference_catalog_repository.dart';
import 'package:nai_huishi/domain/entities/character_reference_asset.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/pages/character_reference_library_page.dart';
import 'package:path/path.dart' as p;

const _orbit = CharacterReferenceAsset(
  id: 'orbit',
  game: '银河纪行',
  category: '角色',
  name: '旅人',
  variant: '默认衣装',
  width: 720,
  height: 1280,
  bytes: 1024 * 1024,
  thumbnailUrls: [],
  downloadUrls: [],
  aliases: ['Traveler', 'トラベラー'],
);

const _orbitAlt = CharacterReferenceAsset(
  id: 'orbit-alt',
  game: '银河纪行',
  category: '服装',
  name: '旅人',
  variant: '礼服',
  width: 720,
  height: 1280,
  bytes: 2 * 1024 * 1024,
  thumbnailUrls: [],
  downloadUrls: [],
  aliases: ['Traveler', 'トラベラー'],
);

const _forest = CharacterReferenceAsset(
  id: 'forest',
  game: '星林物语',
  category: '角色',
  name: '林间使者',
  variant: '',
  width: 600,
  height: 960,
  bytes: 1024,
  thumbnailUrls: [],
  downloadUrls: [],
);

const _local = CharacterReferenceAsset(
  id: 'local',
  game: '其他',
  category: '本地导入',
  name: '本机旅人',
  variant: '',
  width: 2,
  height: 2,
  bytes: 1,
  thumbnailUrls: [],
  downloadUrls: [],
);

void main() {
  late Directory fixtures;
  late File fixtureImage;

  setUp(() {
    fixtures = Directory.systemTemp.createTempSync('reference-library-');
    fixtureImage = File(p.join(fixtures.path, 'reference.png'))
      ..writeAsBytesSync(img.encodePng(img.Image(width: 2, height: 2)));
  });

  tearDown(() {
    fixtureImage.deleteSync();
    fixtures.deleteSync();
  });

  testWidgets('multilingual search and scoped filters survive switching tabs',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)..store(_forest);
    await _openLibrary(tester, repository);

    final orbit = find.byKey(const ValueKey('orbit'));
    final alt = find.byKey(const ValueKey('orbit-alt'));
    final forest = find.byKey(const ValueKey('forest'));
    expect(orbit, findsOneWidget);
    expect(alt, findsOneWidget);
    expect(tester.getTopLeft(orbit).dy, tester.getTopLeft(alt).dy);

    final search = find.byKey(const ValueKey('reference-search-online'));
    await tester.enterText(search, 'トラベラー');
    await tester.pumpAndSettle();
    expect(orbit, findsOneWidget);
    expect(alt, findsOneWidget);
    expect(forest, findsNothing);
    await _tap(tester, find.byKey(const ValueKey('reference-online-filter-toggle')));
    await _select(tester, 'reference-game-filter', '银河纪行');
    await _select(tester, 'reference-category-filter', '服装');
    expect(orbit, findsNothing);
    expect(alt, findsOneWidget);

    await _tap(tester, find.text('已保存'));
    expect(forest, findsOneWidget);
    await _tap(tester, find.text('在线目录'));
    expect(tester.widget<TextField>(search).controller!.text, 'トラベラー');
    expect(alt, findsOneWidget);
    expect(orbit, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('batch download continues from saved files after cancellation',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)..cancelId = _orbitAlt.id;
    await _openLibrary(tester, repository);

    await _tap(tester, find.byKey(const ValueKey('reference-online-filter-toggle')));
    await _select(tester, 'reference-game-filter', '银河纪行');
    await _select(tester, 'reference-category-filter', '角色');
    await _tap(tester, find.text('下载整部作品'));
    expect(find.textContaining('2 张参考图待下载，约 3.0 MB'), findsOneWidget);
    await _tap(tester, find.text('开始下载'));
    expect(repository.downloads, ['orbit', 'orbit-alt']);
    expect(find.textContaining('正在下载 2/2'), findsOneWidget);
    await _tap(tester, find.text('取消下载'));
    expect(repository.saved.keys, ['orbit']);
    expect(find.text('已取消下载，本次保存 1 张'), findsOneWidget);

    repository.cancelId = null;
    await _tap(tester, find.text('下载整部作品'));
    expect(find.textContaining('1 张参考图待下载，约 2.0 MB'), findsOneWidget);
    await _tap(tester, find.text('开始下载'));
    expect(repository.downloads, ['orbit', 'orbit-alt', 'orbit-alt']);
    expect(repository.saved.keys, ['orbit', 'orbit-alt']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved references remain available when online loading fails',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)
      ..offline = true
      ..store(_orbit);
    await _openLibrary(tester, repository);
    expect(find.text('网络暂不可用'), findsOneWidget);
    await _tap(tester, find.byTooltip('目录来源'));
    expect(find.text(CharacterReferenceCatalogRepository.sourceName),
        findsOneWidget);
    expect(find.text(CharacterReferenceCatalogRepository.sourceResources),
        findsOneWidget);
    await _tap(tester, find.text('关闭'));

    await _tap(tester, find.text('已保存'));
    await _tap(tester, find.byKey(const ValueKey('orbit')));
    expect(find.textContaining('已保存，可离线使用'), findsOneWidget);
    expect(repository.previews, isEmpty);
    await _tap(tester, find.byTooltip('移除已保存的参考图'));
    await _tap(tester, find.text('取消'));
    expect(repository.saved.keys, ['orbit']);
    await _tap(tester, find.byTooltip('移除已保存的参考图'));
    await _tap(tester, find.text('移除'));
    expect(repository.saved, isEmpty);
    expect(find.textContaining('还没有已保存的参考图'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picked images are named and grouped in the saved tab',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path);
    await _openLibrary(tester, repository, picker: _PickerFake());
    await _tap(tester, find.text('已保存'));
    await _tap(tester, find.byKey(const ValueKey('reference-saved-actions-menu')));
    await _tap(tester, find.text('导入图片'));
    expect(find.text('已选 2 张图片，角色名取自文件名。'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('reference-import-game')), '  我的小队  ');
    await _tap(tester, find.text('导入'));

    expect(repository.imports, [
      (p.join('chapter', '新角色.png'), '新角色', '我的小队', '本地导入'),
      (p.join('chapter', '替补.jpg'), '替补', '我的小队', '本地导入'),
    ]);
    expect(find.text('新角色'), findsOneWidget);
    expect(find.text('替补'), findsOneWidget);
    expect(
      repository.saved.values.every(
        (item) => item.asset.game == '我的小队' && item.asset.category == '本地导入',
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('saved folder mixes image sources and copies its stored prompt',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)
      ..store(_orbit)
      ..store(_local)
      ..store(_forest);
    await _openLibrary(tester, repository);
    await _tap(tester, find.text('已保存'));
    await _tap(tester, find.byKey(const ValueKey('reference-saved-actions-menu')));
    await _tap(tester, find.text('整理图片'));
    await _tap(tester, find.byKey(const ValueKey('orbit')), settle: false);
    await _tap(tester, find.byKey(const ValueKey('local')), settle: false);
    await _tap(tester, find.text('移动到文件夹'), settle: false);
    await _tap(
      tester,
      find.descendant(
          of: find.byType(AlertDialog), matching: find.text('新建文件夹')),
      settle: false,
    );
    await tester.enterText(
        find.byKey(const ValueKey('reference-folder-name')), '旅人的多套衣装');
    const prompt =
        'silver hair, blue eyes,\nblack coat,\nred ribbon,\nshort boots';
    await tester.enterText(
        find.byKey(const ValueKey('reference-folder-prompt')), prompt);
    await _tap(tester, find.text('保存'));

    final folder = repository.folders.values.single;
    expect(folder.name, '旅人的多套衣装');
    expect(repository.membership, {'orbit': folder.id, 'local': folder.id});

    final window = find.byKey(ValueKey('reference-folder-window-${folder.id}'));
    expect(window, findsOneWidget);
    expect(
      find.descendant(of: window, matching: find.byKey(const ValueKey('orbit'))),
      findsOneWidget,
    );
    expect(
      find.descendant(of: window, matching: find.byKey(const ValueKey('local'))),
      findsOneWidget,
    );
    expect(
      find.descendant(
          of: window, matching: find.byKey(const ValueKey('forest'))),
      findsNothing,
    );

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? clipboard;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _tap(tester, find.byTooltip('复制角色描述提示词'));
    expect(clipboard, prompt);

    // Closing the folder window reveals the stacked folder card alongside
    // standalone saved images, without duplicating folder contents in the main grid.
    await _tap(tester, find.byTooltip('关闭文件夹'));
    expect(window, findsNothing);
    final folderCard = find.byKey(ValueKey('reference-folder-${folder.id}'));
    final forestCard = find.byKey(const ValueKey('forest'));
    expect(folderCard, findsOneWidget);
    expect(forestCard, findsOneWidget);
    expect(tester.getTopLeft(folderCard).dy, tester.getTopLeft(forestCard).dy);
    expect(find.byKey(const ValueKey('orbit')), findsNothing);
    expect(find.byKey(const ValueKey('local')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'picker shows stacked folder inline, expands popup window and imports only checked images',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)
      ..store(_orbit)
      ..store(_local)
      ..store(_orbitAlt)
      ..store(_forest);
    final folder = await repository.saveFolder(name: '旅人', prompt: '');
    await repository.assignToFolder(['orbit', 'local', 'orbit-alt'], folder.id);
    final selected = <String>[];
    bool? result;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              result = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => CharacterReferenceLibraryPage(
                    repository: repository,
                    startOnSaved: true,
                    maxPreciseSelection: 2,
                    onApplyPreciseSelection: (references) async {
                      selected.addAll(references.map((item) => item.asset.id));
                      return true;
                    },
                  ),
                ),
              );
            },
            child: const Text('打开参考预设'),
          ),
        ),
      ),
    ));

    await _tap(tester, find.text('打开参考预设'));
    expect(repository.onlineLoads, 0);

    // Stacked folder card sits beside standalone image in the saved grid.
    final folderCard = find.byKey(ValueKey('reference-folder-${folder.id}'));
    final forestCard = find.byKey(const ValueKey('forest'));
    expect(folderCard, findsOneWidget);
    expect(forestCard, findsOneWidget);
    expect(tester.getTopLeft(folderCard).dy, tester.getTopLeft(forestCard).dy);
    expect(find.byKey(const ValueKey('orbit')), findsNothing);

    // Tap stacked folder card to expand floating folder window.
    await _tap(tester, folderCard);
    final window = find.byKey(ValueKey('reference-folder-window-${folder.id}'));
    expect(window, findsOneWidget);

    final orbit = find.descendant(
        of: window, matching: find.byKey(const ValueKey('orbit')));
    final local = find.descendant(
        of: window, matching: find.byKey(const ValueKey('local')));
    final alt = find.descendant(
        of: window, matching: find.byKey(const ValueKey('orbit-alt')));
    final orbitCheck = find.descendant(
        of: window,
        matching: find.byKey(const ValueKey('reference-selected-orbit')));
    final localCheck = find.descendant(
        of: window,
        matching: find.byKey(const ValueKey('reference-selected-local')));
    final altCheck = find.descendant(
        of: window,
        matching: find.byKey(const ValueKey('reference-selected-orbit-alt')));

    await _tap(tester, orbit, settle: false);
    expect(orbitCheck, findsOneWidget);
    final flowingBorder = find.descendant(
      of: orbit,
      matching: find.byKey(const ValueKey('reference-flowing-border-orbit')),
    );
    expect(flowingBorder, findsOneWidget);
    expect(
      find.descendant(of: flowingBorder, matching: find.byType(CustomPaint)),
      findsAtLeastNWidgets(1),
    );

    // Closing the window preserves selection and shows selected count badge on folder deck.
    await _tap(tester, find.byTooltip('关闭文件夹'), settle: false);
    expect(window, findsNothing);
    expect(
      find.byKey(ValueKey('reference-folder-selected-badge-${folder.id}')),
      findsOneWidget,
    );
    expect(find.text('已选 1 张'), findsOneWidget);
    expect(find.text('导入所选'), findsOneWidget);

    // Re-open folder window, test selection limit, adjust choices, and import directly from window.
    await _tap(tester, folderCard, settle: false);
    expect(orbitCheck, findsOneWidget);
    await _tap(tester, local, settle: false);
    expect(localCheck, findsOneWidget);
    await _tap(tester, alt, settle: false);
    expect(altCheck, findsNothing);
    await _tap(tester, orbit, settle: false);
    expect(orbitCheck, findsNothing);
    await _tap(tester, alt, settle: false);
    expect(altCheck, findsOneWidget);

    await _tap(
      tester,
      find.descendant(of: window, matching: find.text('导入所选')),
    );
    expect(selected, ['local', 'orbit-alt']);
    expect(result, isTrue);
    expect(find.text('打开参考预设'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('folder window supports removing images out and deleting folder',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)
      ..store(_orbit)
      ..store(_local)
      ..store(_forest);
    final folder = await repository.saveFolder(
      name: '旅人合集',
      prompt: 'silver hair',
    );
    await repository.assignToFolder(['orbit', 'local'], folder.id);

    await _openLibrary(tester, repository);
    await _tap(tester, find.text('已保存'));
    await _tap(tester, find.byKey(ValueKey('reference-folder-${folder.id}')));
    final window = find.byKey(ValueKey('reference-folder-window-${folder.id}'));
    expect(window, findsOneWidget);

    // Organize inside window and move one image out of the folder.
    await _tap(
      tester,
      find.descendant(of: window, matching: find.text('整理图片')),
    );
    await _tap(
      tester,
      find.descendant(of: window, matching: find.byKey(const ValueKey('local'))),
      settle: false,
    );
    await _tap(
      tester,
      find.descendant(of: window, matching: find.text('移出文件夹')),
    );
    expect(repository.membership, {'orbit': folder.id});
    expect(
      find.descendant(of: window, matching: find.byKey(const ValueKey('local'))),
      findsNothing,
    );

    // Delete folder from inside the window; window dismisses and images remain saved.
    await _tap(tester, find.byTooltip('删除文件夹'));
    await _tap(tester, find.text('删除'));
    expect(window, findsNothing);
    expect(repository.folders, isEmpty);
    expect(find.byKey(const ValueKey('orbit')), findsOneWidget);
    expect(find.byKey(const ValueKey('local')), findsOneWidget);
    expect(find.byKey(const ValueKey('forest')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('async apply guards back, stays on cancel and returns on success',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)..store(_orbit);
    final response = Completer<bool>();
    var didReturn = false;
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () async {
                didReturn = await Navigator.of(context).push<bool>(
                      MaterialPageRoute<bool>(
                        builder: (libraryContext) =>
                            CharacterReferenceLibraryPage(
                          repository: repository,
                          onApplyPrecise: (saved) async {
                            calls++;
                            expect(saved.asset, _orbit);
                            if (calls == 1) return response.future;
                            return await showDialog<bool>(
                                  context: libraryContext,
                                  builder: (dialogContext) => AlertDialog(
                                    title: const Text('切换为角色精确参考？'),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.of(dialogContext)
                                                .pop(true),
                                        child: const Text('确认切换'),
                                      ),
                                    ],
                                  ),
                                ) ==
                                true;
                          },
                        ),
                      ),
                    ) ==
                    true;
              },
              child: const Text('打开工作台预设'),
            ),
          ),
        ),
      ),
    ));

    await _tap(tester, find.text('打开工作台预设'));
    await _tap(tester, find.text('已保存'));
    await _tap(tester, find.byKey(const ValueKey('orbit')));
    final apply = find.text('用作角色精确参考');
    expect(find.text('用作氛围转移'), findsNothing);
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pump();
    expect(calls, 1);
    expect(find.text('正在应用参考图…'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(apply, findsOneWidget);
    response.complete(false);
    await tester.pumpAndSettle();
    expect(apply, findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(didReturn, isFalse);

    await tester.tap(apply);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('切换为角色精确参考？'), findsOneWidget);
    await _tap(tester, find.text('确认切换'));
    expect(calls, 2);
    expect(didReturn, isTrue);
    expect(find.text('打开工作台预设'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders cleanly across all three appearance modes',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)
      ..store(_orbit)
      ..store(_orbitAlt)
      ..store(_local)
      ..store(_forest);
    final folder = await repository.saveFolder(
      name: '旅人 · 多套衣装',
      prompt: 'silver hair, golden eyes, flowing white cloak, starlight',
    );
    await repository.assignToFolder(['orbit', 'orbit-alt', 'local'], folder.id);

    for (final mode in AppearanceMode.values) {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildNaiHuishiAppearanceTheme(mode),
        home: CharacterReferenceLibraryPage(
          key: ValueKey('theme-${mode.name}'),
          repository: repository,
          startOnSaved: true,
          maxPreciseSelection: 4,
          onApplyPreciseSelection: (_) async => true,
        ),
      ));
      await tester.pumpAndSettle();
      final folderCard = find.byKey(ValueKey('reference-folder-${folder.id}'));
      expect(folderCard, findsOneWidget);
      expect(find.byKey(const ValueKey('forest')), findsOneWidget);

      await _tap(tester, folderCard);
      final window =
          find.byKey(ValueKey('reference-folder-window-${folder.id}'));
      expect(window, findsOneWidget);
      expect(find.text('角色描述提示词'), findsOneWidget);
      await _tap(
        tester,
        find.descendant(
            of: window, matching: find.byKey(const ValueKey('orbit'))),
        settle: false,
      );
      expect(
        find.descendant(of: window, matching: find.text('已选 1 张')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: window, matching: find.text('导入所选')),
        findsOneWidget,
      );
      await _tap(tester, find.byTooltip('关闭文件夹'), settle: false);
      expect(
        find.byKey(ValueKey('reference-folder-selected-badge-${folder.id}')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('omits header title and activates progressive blur on scroll',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path);
    for (var i = 0; i < 10; i++) {
      repository.store(
        CharacterReferenceAsset(
          id: 'item-$i',
          game: '作品',
          category: '角色',
          name: '角色 $i',
          variant: '',
          width: 720,
          height: 1280,
          bytes: 1024,
          thumbnailUrls: const [],
          downloadUrls: const [],
        ),
      );
    }

    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
      home: CharacterReferenceLibraryPage(
        repository: repository,
        startOnSaved: true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('参考预设'), findsNothing);
    expect(find.byTooltip('返回'), findsOneWidget);
    final blurHost = find.byKey(const ValueKey('reference-top-blur'));
    expect(blurHost, findsOneWidget);
    expect(
      find.descendant(of: blurHost, matching: find.byType(BackdropFilter)),
      findsNothing,
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(
      find.descendant(of: blurHost, matching: find.byType(BackdropFilter)),
      findsNWidgets(4),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'folder card hides prompt, uses borderless count, and top-right menu edits or deletes',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)
      ..store(_orbit)
      ..store(_orbitAlt);
    final folder = await repository.saveFolder(
      name: '清宵',
      prompt: '1girl, blue hair, long hair',
    );
    await repository.assignToFolder(['orbit', 'orbit-alt'], folder.id);

    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
      home: CharacterReferenceLibraryPage(
        repository: repository,
        startOnSaved: true,
      ),
    ));
    await tester.pumpAndSettle();

    final folderCard = find.byKey(ValueKey('reference-folder-${folder.id}'));
    expect(folderCard, findsOneWidget);
    expect(find.text('清宵'), findsOneWidget);
    expect(find.textContaining('1girl, blue hair'), findsNothing);
    expect(
      find.descendant(of: folderCard, matching: find.text('2')),
      findsOneWidget,
    );

    final menuButton = find.byKey(ValueKey('reference-folder-menu-${folder.id}'));
    expect(menuButton, findsOneWidget);

    // Opening top-right menu does not open folder window and reveals Edit/Delete.
    await _tap(tester, menuButton);
    expect(
      find.byKey(ValueKey('reference-folder-window-${folder.id}')),
      findsNothing,
    );
    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    await _tap(tester, find.text('编辑'));
    await tester.enterText(
      find.byKey(const ValueKey('reference-folder-name')),
      '清宵 · 更新',
    );
    await _tap(tester, find.text('保存'));
    expect(repository.folders[folder.id]?.name, '清宵 · 更新');
    expect(find.text('清宵 · 更新'), findsOneWidget);

    await _tap(tester, menuButton);
    await _tap(tester, find.text('删除'));
    await _tap(tester, find.text('删除'));
    expect(repository.folders, isEmpty);
    expect(find.byKey(const ValueKey('orbit')), findsOneWidget);
    expect(find.byKey(const ValueKey('orbit-alt')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'selected card activates flowing highlight border and respects disableAnimations',
      (tester) async {
    _usePhoneViewport(tester);
    final repository = _CatalogFake(fixtureImage.path)..store(_orbit);

    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
      home: CharacterReferenceLibraryPage(
        repository: repository,
        startOnSaved: true,
        maxPreciseSelection: 4,
        onApplyPreciseSelection: (_) async => true,
      ),
    ));
    await tester.pumpAndSettle();

    await _tap(tester, find.byKey(const ValueKey('orbit')), settle: false);
    final flowing = find.byKey(const ValueKey('reference-flowing-border-orbit'));
    expect(flowing, findsOneWidget);
    final customPaint = tester.widget<CustomPaint>(
      find.descendant(of: flowing, matching: find.byType(CustomPaint)).first,
    );
    expect(customPaint.foregroundPainter, isNotNull);

    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump(const Duration(milliseconds: 440));
    expect(tester.takeException(), isNull);

    // With disableAnimations enabled, selection settles immediately.
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(
        size: Size(390, 844),
        disableAnimations: true,
      ),
      child: MaterialApp(
        theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
        home: CharacterReferenceLibraryPage(
          repository: repository,
          startOnSaved: true,
          maxPreciseSelection: 4,
          onApplyPreciseSelection: (_) async => true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('orbit')));
    expect(
      find.byKey(const ValueKey('reference-selected-orbit')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'adaptive detail preview removes letterboxing for wide landscape sheets',
      (tester) async {
    _usePhoneViewport(tester);
    final wideFile = File(p.join(fixtures.path, 'wide.png'))
      ..writeAsBytesSync(img.encodePng(img.Image(width: 167, height: 94)));
    addTearDown(() {
      if (wideFile.existsSync()) wideFile.deleteSync();
    });
    const wideSheet = CharacterReferenceAsset(
      id: 'wide-sheet',
      game: '其他',
      category: '本地导入',
      name: '1000088663',
      variant: '',
      width: 1672,
      height: 941,
      bytes: 2 * 1024 * 1024,
      thumbnailUrls: [],
      downloadUrls: [],
    );
    final repository = _CatalogFake(fixtureImage.path)
      ..store(wideSheet, path: wideFile.path);

    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
      home: CharacterReferenceLibraryPage(
        repository: repository,
        startOnSaved: true,
      ),
    ));
    await tester.pumpAndSettle();

    await _tap(tester, find.byKey(const ValueKey('wide-sheet')));
    final frameFinder =
        find.byKey(const ValueKey('reference-preview-frame-wide-sheet'));
    expect(frameFinder, findsOneWidget);
    final size = tester.getSize(frameFinder);
    expect(size.width, greaterThan(size.height));
    expect(size.width / size.height, closeTo(1672 / 941, 0.05));
    final previewImage = tester.widget<Image>(
      find.descendant(of: frameFinder, matching: find.byType(Image)).first,
    );
    expect(previewImage.fit, BoxFit.cover);
    expect(tester.takeException(), isNull);
  });

  testWidgets('capture reference library previews across themes',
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
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    String sample(String name) {
      final f = File('assets/style_presets/$name');
      return f.existsSync() ? f.absolute.path : fixtureImage.path;
    }

    final widePreview = File(p.join(fixtures.path, 'wide-sheet.png'))
      ..writeAsBytesSync(
        img.encodePng(
          img.Image(width: 640, height: 360)
            ..clear(img.ColorRgba8(165, 208, 240, 255)),
        ),
      );
    addTearDown(() {
      if (widePreview.existsSync()) widePreview.deleteSync();
    });

    const starlight = CharacterReferenceAsset(
      id: 'starlight',
      game: '星海协奏',
      category: '角色',
      name: '星夜歌姬',
      variant: '演出服',
      width: 720,
      height: 1280,
      bytes: 1500 * 1024,
      thumbnailUrls: [],
      downloadUrls: [],
    );
    const starlightCasual = CharacterReferenceAsset(
      id: 'starlight-casual',
      game: '星海协奏',
      category: '服装',
      name: '星夜歌姬',
      variant: '日常私服',
      width: 720,
      height: 1280,
      bytes: 1400 * 1024,
      thumbnailUrls: [],
      downloadUrls: [],
    );
    const solitary = CharacterReferenceAsset(
      id: 'solitary',
      game: '白雾庭院',
      category: '角色',
      name: '雾中少女',
      variant: '立绘',
      width: 720,
      height: 1280,
      bytes: 1300 * 1024,
      thumbnailUrls: [],
      downloadUrls: [],
    );
    const wideSheet = CharacterReferenceAsset(
      id: 'wide-sheet',
      game: '其他',
      category: '本地导入',
      name: '四视图参考卡',
      variant: '',
      width: 1672,
      height: 941,
      bytes: 2 * 1024 * 1024,
      thumbnailUrls: [],
      downloadUrls: [],
    );

    final repository = _CatalogFake(sample('style_001.jpg'))
      ..store(_orbit, path: sample('style_001.jpg'))
      ..store(_orbitAlt, path: sample('style_002.jpg'))
      ..store(_local, path: sample('style_003.jpg'))
      ..store(starlight, path: sample('style_004.jpg'))
      ..store(starlightCasual, path: sample('style_001.jpg'))
      ..store(_forest, path: sample('style_007.jpg'))
      ..store(solitary, path: sample('style_003.jpg'))
      ..store(wideSheet, path: widePreview.path);

    final folder = await repository.saveFolder(
      name: '旅人 · 多套衣装',
      prompt: '1girl, silver long hair, blue eyes, starry cloak, white ribbon',
    );
    await repository.assignToFolder(['orbit', 'orbit-alt', 'local'], folder.id);

    final folder2 = await repository.saveFolder(
      name: '星夜歌姬',
      prompt: '1girl, violet hair, stage dress, glowing notes',
    );
    await repository.assignToFolder(
      ['starlight', 'starlight-casual'],
      folder2.id,
    );

    final boundaryKey = GlobalKey();
    Future<void> settleImages() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        });
        await tester.pump(const Duration(milliseconds: 120));
      }
    }

    Future<void> capture(String name) async {
      await settleImages();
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
            home: CharacterReferenceLibraryPage(
              key: ValueKey('capture-${mode.name}'),
              repository: repository,
              startOnSaved: true,
              maxPreciseSelection: 4,
              onApplyPreciseSelection: (_) async => true,
            ),
          ),
        ),
      );
      await _pumpTransition(tester, total: const Duration(milliseconds: 450));

      // Open folder popup window, select one reference (flowing border), and capture.
      await _tap(
        tester,
        find.byKey(ValueKey('reference-folder-${folder.id}')),
        settle: false,
      );
      await _pumpTransition(tester, total: const Duration(milliseconds: 700));
      final window =
          find.byKey(ValueKey('reference-folder-window-${folder.id}'));
      await _tap(
        tester,
        find.descendant(
            of: window, matching: find.byKey(const ValueKey('orbit'))),
        settle: false,
      );
      await capture('reference-library-${mode.name}-folder-window.png');

      // Close popup and capture unified saved grid showing glass folders + cards + selection badge.
      await _tap(tester, find.byTooltip('关闭文件夹'), settle: false);
      await capture('reference-library-${mode.name}-saved-grid.png');

      if (mode == AppearanceMode.dark) {
        await tester.tap(
          find.byKey(const ValueKey('reference-saved-actions-menu')),
        );
        await tester.pumpAndSettle();
        final menuItem = find.text('导入图片');
        final pressGesture = await tester.startGesture(tester.getCenter(menuItem));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 220));
        await capture('reference-library-dark-saved-menu-pressed.png');
        await pressGesture.cancel();
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(10, 200));
        await tester.pumpAndSettle();

        await tester.drag(find.byType(CustomScrollView), const Offset(0, -140));
        await _pumpTransition(tester, total: const Duration(milliseconds: 300));
        await capture('reference-library-dark-saved-grid-scrolled.png');
      }

      // Switch to online catalog and capture updated online grid.
      await _tap(tester, find.text('在线目录'), settle: false);
      await capture('reference-library-${mode.name}-online-grid.png');
    }

    // Also capture wide landscape adaptive preview in Dark mode.
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildNaiHuishiAppearanceTheme(AppearanceMode.dark),
          home: CharacterReferenceLibraryPage(
            key: const ValueKey('capture-detail-wide'),
            repository: repository,
            startOnSaved: true,
          ),
        ),
      ),
    );
    await _pumpTransition(tester, total: const Duration(milliseconds: 450));
    await _tap(tester, find.byKey(const ValueKey('wide-sheet')), settle: false);
    await capture('reference-library-dark-detail-wide.png');

    expect(tester.takeException(), isNull);
  });
}

class _CatalogFake extends CharacterReferenceCatalogRepository {
  _CatalogFake(this.imagePath);

  final String imagePath;
  bool offline = false;
  String? cancelId;
  final saved = <String, SavedCharacterReference>{};
  final folders = <String, CharacterReferenceFolder>{};
  final membership = <String, String>{};
  int onlineLoads = 0;
  final downloads = <String>[];
  final previews = <String>[];
  final imports = <(String, String, String, String)>[];

  SavedCharacterReference store(CharacterReferenceAsset asset, {String? path}) =>
      saved[asset.id] =
          SavedCharacterReference(asset: asset, path: path ?? imagePath);

  @override
  Future<List<CharacterReferenceAsset>> load({bool refresh = false}) async {
    onlineLoads++;
    if (offline) throw StateError('网络暂不可用');
    return const [_orbit, _orbitAlt, _forest];
  }

  @override
  Future<List<SavedCharacterReference>> listSaved() async =>
      saved.values.toList();

  @override
  Future<CharacterReferenceLibraryOrganization> loadOrganization() async =>
      CharacterReferenceLibraryOrganization(
        folders: folders.values.toList(),
        folderByReferenceId: Map.of(membership),
      );

  @override
  Future<CharacterReferenceFolder> saveFolder({
    String? id,
    required String name,
    required String prompt,
    Iterable<String> referenceIds = const [],
  }) async {
    final folderId = id ?? 'user-folder-${folders.length}';
    await assignToFolder(referenceIds, folderId);
    return folders[folderId] =
        CharacterReferenceFolder(id: folderId, name: name, prompt: prompt);
  }

  @override
  Future<void> removeFolder(String folderId) async {
    folders.remove(folderId);
    membership.removeWhere((_, value) => value == folderId);
  }

  @override
  Future<void> assignToFolder(
      Iterable<String> referenceIds, String? folderId) async {
    for (final id in referenceIds) {
      if (folderId == null) {
        membership.remove(id);
      } else {
        membership[id] = folderId;
      }
    }
  }

  @override
  Future<String?> previewPath(CharacterReferenceAsset asset) async {
    previews.add(asset.id);
    return offline ? null : imagePath;
  }

  @override
  Future<SavedCharacterReference> download(
    CharacterReferenceAsset asset, {
    CancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    downloads.add(asset.id);
    onProgress?.call(1, 2);
    if (asset.id == cancelId) throw await cancelToken!.whenCancel;
    return store(asset);
  }

  @override
  Future<SavedCharacterReference> importLocal({
    required String path,
    required String name,
    String game = '其他',
    String category = '本地导入',
    String variant = '',
  }) async {
    imports.add((path, name, game, category));
    return store(CharacterReferenceAsset(
      id: path,
      game: game,
      category: category,
      name: name,
      variant: variant,
      width: 2,
      height: 2,
      bytes: 1,
      thumbnailUrls: const [],
      downloadUrls: const [],
    ));
  }

  @override
  Future<void> remove(SavedCharacterReference reference) async {
    saved.remove(reference.asset.id);
  }
}

class _PickerFake extends ImagePicker {
  @override
  Future<List<XFile>> pickMultiImage({
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    int? limit,
    bool requestFullMetadata = true,
  }) async =>
      [
        XFile(p.join('chapter', '新角色.png')),
        XFile(p.join('chapter', '替补.jpg')),
      ];
}

Future<void> _openLibrary(WidgetTester tester, _CatalogFake repository,
    {ImagePicker? picker}) async {
  await tester.pumpWidget(MaterialApp(
    home: CharacterReferenceLibraryPage(repository: repository, picker: picker),
  ));
  await tester.pumpAndSettle();
}

void _usePhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpTransition(
  WidgetTester tester, {
  Duration total = const Duration(milliseconds: 450),
}) async {
  const step = Duration(milliseconds: 50);
  var elapsed = Duration.zero;
  while (elapsed < total) {
    await tester.pump(step);
    elapsed += step;
  }
}

Future<void> _tap(
  WidgetTester tester,
  Finder finder, {
  bool settle = true,
}) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await _pumpTransition(tester);
  }
}

Future<void> _select(WidgetTester tester, String key, String value) async {
  final control = find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.byType(DropdownButton<String>),
  );
  await _tap(tester, control);
  await _tap(tester, find.text(value).last);
}
