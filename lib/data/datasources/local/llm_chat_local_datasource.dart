import 'dart:convert';

import 'package:flutter/foundation.dart' show compute;
import 'package:sqflite/sqflite.dart';
import 'package:nai_huishi/core/utils/image_utils.dart';
import 'package:nai_huishi/domain/agents/agent_event.dart';
import 'package:nai_huishi/domain/entities/llm_message.dart';
import 'package:nai_huishi/domain/entities/llm_session.dart';
import 'package:nai_huishi/domain/entities/llm_session_search_result.dart';
import 'package:nai_huishi/domain/entities/llm_interaction.dart';
import 'package:nai_huishi/domain/entities/nai_prompt_version.dart';

class LlmChatLocalDatasource {
  final Database _db;
  static const _sessionOrder =
      '(pinned_at IS NOT NULL) DESC, updated_at DESC, id ASC';

  LlmChatLocalDatasource(this._db);

  /// 删除本地图片文件（若存在），失败不阻塞。
  Future<void> _deleteImageFile(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      for (final file in LlmMessage.decodeImagePaths(path)) {
        await ImageUtils.deleteImage(file);
      }
    } catch (_) {
      // 忽略文件删除失败
    }
  }

  /// 查询指定会话内某些消息的 image_path 列表。
  Future<List<String>> _listImagePaths(String sessionId,
      {String? whereClause, List<Object?>? whereArgs}) async {
    final sql = StringBuffer(
        'SELECT image_path FROM llm_messages WHERE session_id = ?');
    final args = <Object?>[sessionId];
    if (whereClause != null && whereClause.isNotEmpty) {
      sql.write(' AND $whereClause');
      if (whereArgs != null) args.addAll(whereArgs);
    }
    final rows = await _db.rawQuery(sql.toString(), args);
    return rows
        .map((r) => r['image_path'] as String?)
        .where((p) => p != null && p.isNotEmpty)
        .cast<String>()
        .toList();
  }

  Future<List<LlmSession>> listSessions() async {
    final rows = await _db.query(
      'llm_sessions',
      orderBy: _sessionOrder,
    );
    return rows.map(_sessionFromRow).toList();
  }

  Future<List<LlmSessionSearchResult>> searchSessions(String query) async {
    final keyword = query.trim();
    if (keyword.isEmpty) {
      return (await listSessions())
          .map((session) => LlmSessionSearchResult(session: session))
          .toList();
    }
    final escaped = keyword
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    final pattern = '%$escaped%';
    // 用索引按会话找最新命中的消息，正文只在 SQLite 中处理。
    // LOWER 与 LIKE 均支持 ASCII 忽略大小写，中文按原文匹配。
    final rows = await _db.rawQuery(r'''
      SELECT s.*,
        substr(m.content,
          max(1, instr(lower(m.content), lower(?)) - 40), 160) AS snippet
      FROM llm_sessions AS s
      LEFT JOIN llm_messages AS m ON m.id = (
        SELECT matched.id FROM llm_messages AS matched
        WHERE matched.session_id = s.id
          AND matched.content LIKE ? ESCAPE '\'
        ORDER BY matched.created_at DESC, matched.id DESC
        LIMIT 1
      )
      WHERE s.title LIKE ? ESCAPE '\' OR m.id IS NOT NULL
      ORDER BY (s.pinned_at IS NOT NULL) DESC, s.updated_at DESC, s.id ASC
    ''', [keyword, pattern, pattern]);
    return rows
        .map((row) => LlmSessionSearchResult(
              session: _sessionFromRow(row),
              snippet: row['snippet'] as String?,
            ))
        .toList();
  }

  Future<void> setSessionPinned(String id, bool pinned) async {
    if (pinned) {
      await _db.rawUpdate(
        'UPDATE llm_sessions SET pinned_at = COALESCE(pinned_at, ?) WHERE id = ?',
        [DateTime.now().millisecondsSinceEpoch, id],
      );
    } else {
      await _db.update(
        'llm_sessions',
        {'pinned_at': null},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
  }

  Future<LlmSession?> getSession(String id) async {
    final rows = await _db.query(
      'llm_sessions',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _sessionFromRow(rows.first);
  }

  Future<LlmSession?> findSessionByContextKey(String contextKey) async {
    final rows = await _db.query(
      'llm_sessions',
      where: 'context_key = ?',
      whereArgs: [contextKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _sessionFromRow(rows.first);
  }

  Future<void> insertSession(LlmSession session) async {
    await _db.insert('llm_sessions', {
      'id': session.id,
      'title': session.title,
      'scope': session.scope,
      'context_key': session.contextKey,
      'prompt_version': session.promptVersion.value,
      'created_at': session.createdAt.millisecondsSinceEpoch,
      'updated_at': session.updatedAt.millisecondsSinceEpoch,
      'pinned_at': session.pinnedAt?.millisecondsSinceEpoch,
    });
  }

  Future<void> updateSession(LlmSession session) async {
    // 置顶由 setSessionPinned 独立更新，避免并发的消息/标题更新覆盖置顶状态。
    await _db.update(
      'llm_sessions',
      {
        'title': session.title,
        'scope': session.scope,
        'context_key': session.contextKey,
        'prompt_version': session.promptVersion.value,
        'updated_at': session.updatedAt.millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [session.id],
    );
  }

  Future<void> touchSession(String id, DateTime when) async {
    await _db.update(
      'llm_sessions',
      {'updated_at': when.millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deleteSession(String id) async {
    final paths = await _listImagePaths(id);
    await _db.delete('llm_messages', where: 'session_id = ?', whereArgs: [id]);
    await _db.delete('llm_sessions', where: 'id = ?', whereArgs: [id]);
    for (final p in paths) {
      await _deleteImageFile(p);
    }
  }

  Future<void> deleteAllSessions() async {
    final rows = await _db.query('llm_messages', columns: ['image_path']);
    final paths = rows
        .map((r) => r['image_path'] as String?)
        .where((p) => p != null && p.isNotEmpty)
        .cast<String>()
        .toList();
    await _db.delete('llm_messages');
    await _db.delete('llm_sessions');
    for (final p in paths) {
      await _deleteImageFile(p);
    }
  }

  Future<bool> hasSingleMessage(String sessionId) async {
    final rows = await _db.query(
      'llm_messages',
      columns: ['id'],
      where: 'session_id = ?',
      whereArgs: [sessionId],
      limit: 2,
    );
    return rows.length == 1;
  }

  Future<List<LlmMessage>> listMessages(String sessionId) async {
    final rows = await _db.query(
      'llm_messages',
      where: 'session_id = ?',
      whereArgs: [sessionId],
      orderBy: 'created_at ASC, id ASC',
    );
    // Tool transcripts and interactions require JSON deserialization.
    if (rows.length >= 64 ||
        rows.any((row) =>
            ((row['tool_calls'] as String?)?.length ?? 0) >= 64 * 1024)) {
      return compute(_decodeMessages, rows);
    }
    return _decodeMessages(rows);
  }

  static List<LlmMessage> _decodeMessages(List<Map<String, Object?>> rows) =>
      rows.map(_messageFromRow).toList();

  Map<String, Object?> _messageContent(LlmMessage message) {
    final toolCallsJson = message.toolCallsJson ??
        (message.agentTimeline != null && message.agentTimeline!.isNotEmpty
            ? AgentEvent.toJsonList(message.agentTimeline!)
            : null);
    return {
      'content': message.content,
      'image_path': message.imagePaths.isNotEmpty
          ? jsonEncode(message.imagePaths)
          : message.imagePath,
      'tool_calls': toolCallsJson,
      'interaction_json': message.interaction?.toJsonString(),
    };
  }

  Future<int> insertMessage(LlmMessage message) => _db.insert('llm_messages', {
        'session_id': message.sessionId,
        'role': message.roleString,
        ..._messageContent(message),
        'created_at': message.createdAt.millisecondsSinceEpoch,
      });

  Future<LlmMessage> replaceAssistantReply(
    int id,
    LlmMessage replacement, {
    required bool keepReplyContent,
  }) async {
    final details = _messageContent(replacement);
    final content =
        keepReplyContent ? {'tool_calls': details['tool_calls']} : details;
    final (previous, saved) = await _db.transaction((txn) async {
      const where = 'id = ? AND session_id = ? AND role = ?';
      final args = [id, replacement.sessionId, 'assistant'];
      final rows = await txn.query(
        'llm_messages',
        where: where,
        whereArgs: args,
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('原回复不存在');
      final row = rows.single;
      await txn.update('llm_messages', content, where: where, whereArgs: args);
      await txn.update(
        'llm_sessions',
        {'updated_at': replacement.createdAt.millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [replacement.sessionId],
      );
      return (_messageFromRow(row), _messageFromRow({...row, ...content}));
    });

    for (final path in previous.allImagePaths.toSet().difference(
          saved.allImagePaths.toSet(),
        )) {
      // One remote image file may be used by more than one reply.
      try {
        final references = await _db.query(
          'llm_messages',
          columns: ['id'],
          where: 'image_path = ? OR instr(image_path, ?) > 0',
          whereArgs: [path, jsonEncode(path)],
          limit: 1,
        );
        if (references.isEmpty) await _deleteImageFile(path);
      } catch (_) {
        // The reply is already saved. Attachment cleanup is best effort.
      }
    }
    return saved;
  }

  Future<void> deleteMessage(int id) async {
    final rows = await _db.query('llm_messages',
        columns: ['image_path'], where: 'id = ?', whereArgs: [id]);
    final path = rows.isNotEmpty ? rows.first['image_path'] as String? : null;
    await _db.delete('llm_messages', where: 'id = ?', whereArgs: [id]);
    await _deleteImageFile(path);
  }

  Future<LlmMessage?> answerInteraction({
    required String sessionId,
    required int messageId,
    required String interactionId,
    String? optionId,
    String? customAnswer,
  }) async {
    return _db.transaction((txn) async {
      final rows = await txn.query(
        'llm_messages',
        where: 'id = ? AND session_id = ? AND role = ?',
        whereArgs: [messageId, sessionId, 'assistant'],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final current = _messageFromRow(rows.first);
      final interaction = current.interaction;
      if (interaction == null ||
          interaction.id != interactionId ||
          interaction.isAnswered) {
        return null;
      }

      final next = optionId != null
          ? interaction.answerOption(optionId)
          : interaction.answerCustom(customAnswer ?? '');
      final content = next.userReply;
      if (!next.isAnswered || content == null) return null;

      await txn.update(
        'llm_messages',
        {'interaction_json': next.toJsonString()},
        where: 'id = ?',
        whereArgs: [messageId],
      );
      final now = DateTime.now();
      final userId = await txn.insert('llm_messages', {
        'session_id': sessionId,
        'role': 'user',
        'content': content,
        'created_at': now.millisecondsSinceEpoch,
      });
      await txn.update(
        'llm_sessions',
        {'updated_at': now.millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [sessionId],
      );
      return LlmMessage(
        id: userId,
        sessionId: sessionId,
        role: LlmMessageRole.user,
        content: content,
        createdAt: now,
      );
    });
  }

  /// 删除指定消息及之后的所有消息（按 id >= messageId 条件）
  Future<int> deleteMessagesFrom(int messageId, String sessionId) async {
    final paths = await _listImagePaths(sessionId,
        whereClause: 'id >= ?', whereArgs: [messageId]);
    final count = await _db.delete(
      'llm_messages',
      where: 'session_id = ? AND id >= ?',
      whereArgs: [sessionId, messageId],
    );
    for (final p in paths) {
      await _deleteImageFile(p);
    }
    return count;
  }

  LlmSession _sessionFromRow(Map<String, Object?> row) {
    return LlmSession(
      id: row['id'] as String,
      title: row['title'] as String,
      scope: row['scope'] as String? ?? 'general',
      contextKey: row['context_key'] as String?,
      promptVersion:
          NaiPromptVersion.fromValue(row['prompt_version'] as String?),
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
      pinnedAt: row['pinned_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(row['pinned_at'] as int),
    );
  }

  static LlmMessage _messageFromRow(Map<String, Object?> row) {
    final toolCallsJson = row['tool_calls'] as String?;
    final imagePaths =
        LlmMessage.decodeImagePaths(row['image_path'] as String?);
    final interaction = LlmInteraction.fromJsonString(
      row['interaction_json'] as String?,
    );
    return LlmMessage(
      id: row['id'] as int?,
      sessionId: row['session_id'] as String,
      role: LlmMessage.roleFromString(row['role'] as String),
      content: row['content'] as String,
      imagePath: imagePaths.firstOrNull,
      imagePaths: imagePaths,
      toolCallsJson: toolCallsJson,
      agentTimeline: AgentEvent.fromJsonList(toolCallsJson),
      interaction: interaction,
      createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
    );
  }
}
