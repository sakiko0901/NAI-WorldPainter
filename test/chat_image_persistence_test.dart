import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:nai_huishi/core/utils/image_utils.dart';
import 'package:nai_huishi/data/datasources/local/llm_chat_local_datasource.dart';
import 'package:nai_huishi/data/datasources/remote/llm_api_service.dart';
import 'package:nai_huishi/data/repositories/llm_chat_repository_impl.dart';
import 'package:nai_huishi/domain/agents/agent_event.dart';
import 'package:nai_huishi/domain/entities/prompt_draft_snapshot.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('background attachment encoding preserves order and large image bytes',
      () async {
    final dir = await Directory.systemTemp.createTemp('chat-encode-');
    addTearDown(() => dir.delete(recursive: true));
    final large = Uint8List(128 * 1024)..last = 42;
    final first = await File('${dir.path}/one').writeAsBytes(large);
    final second = await File('${dir.path}/two').writeAsBytes([1, 2, 3]);
    final encoded =
        await ImageUtils.readBase64Images([first.path, second.path]);
    expect(encoded.last, 'AQID');
    expect(await ImageUtils.decodeBase64Image(encoded.first), large);
  });
  test('multiple attachments survive reload and are cleaned with their message',
      () async {
    sqfliteFfiInit();
    final directory =
        await Directory.systemTemp.createTemp('chat-images-test-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => directory.path);
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    try {
      await db.execute(
          'CREATE TABLE llm_sessions (id TEXT PRIMARY KEY, title TEXT, scope TEXT, context_key TEXT, prompt_version TEXT, created_at INTEGER, updated_at INTEGER, pinned_at INTEGER)');
      await db.execute(
          'CREATE TABLE llm_messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT, role TEXT, content TEXT, image_path TEXT, tool_calls TEXT, interaction_json TEXT, created_at INTEGER)');
      final local = LlmChatLocalDatasource(db);
      final repo =
          LlmChatRepositoryImpl(local: local, api: LlmApiService(Dio()));
      final session = await repo.createSession();
      final id = await repo.saveUserMessage(
          sessionId: session.id,
          userText: '两张参考图',
          imageBase64s: ['AQIDBA==', 'BQYHCA==']);
      final reloaded = (await local.listMessages(session.id)).single;
      expect(reloaded.allImagePaths, hasLength(2));
      expect(reloaded.imagePath, reloaded.allImagePaths.first);
      expect(await File(reloaded.allImagePaths[0]).readAsBytes(), [1, 2, 3, 4]);
      expect(await File(reloaded.allImagePaths[1]).readAsBytes(), [5, 6, 7, 8]);
      PromptDraftSnapshot draft(String tags) => PromptDraftSnapshot(
          positive: tags,
          negative: '',
          inpaintPositive: '',
          inpaintNegative: '',
          characters: [],
          inpainting: false,
          version: 0);
      final operation = AgentEvent(
          toolName: 'write_prompt',
          toolCallId: '1',
          arguments: {},
          status: 'done',
          createdAt: DateTime.now());
      final reply = await repo.saveAgentRunResult(
          sessionId: session.id,
          assistantText: '已识别',
          toolCallsJson: AgentEvent.toJsonList([operation],
              promptDraftChange: PromptDraftChange(
                before: draft('原词'),
                after: draft('新词'),
              )));
      final stored = (await repo.listMessages(session.id)).last;
      expect(stored.promptDraftChange?.before.positive, '原词');
      expect(stored.promptDraftChange?.after.positive, '新词');
      expect(stored.agentTimeline?.single.toolName, 'write_prompt');
      final nextId =
          await repo.saveUserMessage(sessionId: session.id, userText: '修改构图');
      final branch =
          await repo.forkSession(session.id, reply.id!, includeMessage: true);
      expect((await repo.listMessages(session.id)).last.id, nextId);
      expect(branch.parentSessionId, session.id);
      final branchMessages = await repo.listMessages(branch.id);
      expect(branchMessages, hasLength(2));
      expect(branchMessages.last.content, '已识别');
      expect(branchMessages.last.promptDraftChange, isNull);
      expect(
          branchMessages.last.agentTimeline?.single.toolName, 'write_prompt');
      expect(branchMessages.first.allImagePaths, isNot(reloaded.allImagePaths));
      final retried = await repo.saveAgentRunResult(
          sessionId: session.id,
          assistantText: '重试后已识别',
          replaceReplyId: reply.id);
      expect(retried.id, reply.id);
      expect(retried.createdAt, stored.createdAt);
      expect(retried.promptDraftChange, isNull);
      final updated = await repo.listMessages(session.id);
      expect(updated.map((m) => m.id), [id, reply.id, nextId]);
      expect(updated[1].content, '重试后已识别');
      expect(updated.first.allImagePaths, reloaded.allImagePaths);
      expect((await repo.listMessages(branch.id)).last.content, '已识别');
      await repo.deleteMessagesFrom(id, session.id);
      for (final path in branchMessages.first.allImagePaths) {
        expect(await File(path).exists(), isTrue);
      }
      await repo.deleteSession(branch.id);
      for (final path in branchMessages.first.allImagePaths) {
        expect(await File(path).exists(), isFalse);
      }
      expect(await local.listMessages(session.id), isEmpty);
      for (final path in reloaded.allImagePaths) {
        expect(await File(path).exists(), isFalse);
      }
    } finally {
      await db.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await directory.delete(recursive: true);
    }
  });
}
