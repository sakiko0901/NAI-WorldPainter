import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/data/datasources/local/database_helper.dart';
import 'package:nai_huishi/data/repositories/vibe_encoding_repository_impl.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('opens a v14 database missing the Vibe table and restores it', () async {
    final path = p.join(await getDatabasesPath(), AppConstants.dbName);
    await deleteDatabase(path);
    addTearDown(() => deleteDatabase(path));

    final legacyDb = await openDatabase(
      path,
      version: AppConstants.dbVersion,
      onCreate: (db, _) async {
        await db.execute(
            'CREATE TABLE generation_history (id INTEGER PRIMARY KEY)');
      },
    );
    await legacyDb.close();

    final db = await DatabaseHelper.instance.database;
    final table = await db.rawQuery('PRAGMA table_info(vibe_encodings)');

    expect(
        table.map((column) => column['name']),
        containsAll([
          'id',
          'thumbnail_path',
          'source_image_path',
          'encoded_vibe',
        ]));

    final folder = await Directory.systemTemp.createTemp('vibe-thumbnail-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => folder.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await folder.delete(recursive: true);
    });
    final source = File(p.join(folder.path, 'portrait.png'));
    await source
        .writeAsBytes(img.encodePng(img.Image(width: 600, height: 1200)));
    final repo = VibeEncodingRepositoryImpl(db);
    final created = await repo.createFromEncoding(
      title: 'portrait',
      sourceImagePath: source.path,
      encodedVibe: 'AQID',
    );
    final preview =
        img.decodeJpg(await File(created.thumbnailPath).readAsBytes())!;
    expect((preview.width, preview.height), (256, 512));
    expect((await repo.getAll()).single.encodedVibe, isEmpty);
    expect((await repo.getById(created.id!))!.encodedVibe, 'AQID');
    await repo.delete(created.id!);
    expect(await source.exists(), isTrue);
    expect(await File(created.thumbnailPath).exists(), isFalse);
  });
}
