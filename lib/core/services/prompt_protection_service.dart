import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nai_huishi/core/utils/prompt_protection.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Shared state & persistence for protected prompt ranges per prompt scope.
class PromptProtectionService extends ChangeNotifier {
  PromptProtectionService({bool loadPreferences = true})
      : _loadPreferences = loadPreferences;

  static final instance = PromptProtectionService();
  static const String prefScopesKey = 'prompt_protection.scopes_v1';

  final bool _loadPreferences;
  final Map<String, List<ProtectedPromptRange>> _scopes =
      <String, List<ProtectedPromptRange>>{};

  Future<void>? _initializing;
  bool _initialized = false;
  bool _disposed = false;

  Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    return _initializing ??= _load();
  }

  Future<void> _load() async {
    if (_loadPreferences) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(prefScopesKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              final key = entry.key?.toString() ?? '';
              final value = entry.value;
              if (key.isEmpty || value is! List || _scopes.containsKey(key)) {
                continue;
              }
              final parsed = <ProtectedPromptRange>[];
              for (final item in value) {
                final range = ProtectedPromptRange.fromJson(item);
                if (range != null) parsed.add(range);
              }
              if (parsed.isNotEmpty) {
                _scopes[key] = List.unmodifiable(parsed);
              }
            }
          }
        }
      } catch (_) {
        // Ignore unavailable prefs in tests.
      }
    }
    _initialized = true;
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Returns validated protected ranges for [scopeKey] matching [currentText].
  List<ProtectedPromptRange> rangesFor(String scopeKey, String currentText) {
    final stored = _scopes[scopeKey];
    if (stored == null || stored.isEmpty || currentText.isEmpty) {
      return const [];
    }
    final valid = <TextRange>[];
    for (final range in stored) {
      if (range.start >= 0 &&
          range.end <= currentText.length &&
          currentText.substring(range.start, range.end) == range.text) {
        valid.add(range.textRange);
      } else if (currentText.startsWith(range.text)) {
        valid.add(TextRange(start: 0, end: range.text.length));
      }
    }
    final normalized = normalizeProtectedRanges(currentText, valid);
    if (!listEquals(normalized, stored)) {
      if (normalized.isEmpty) {
        _scopes.remove(scopeKey);
      } else {
        _scopes[scopeKey] = normalized;
      }
      _persistScopeIfPersistent(scopeKey);
    }
    return normalized;
  }

  void setRanges(
    String scopeKey,
    List<ProtectedPromptRange> ranges, {
    bool notify = true,
  }) {
    final existing = _scopes[scopeKey] ?? const [];
    if (listEquals(existing, ranges)) return;
    if (ranges.isEmpty) {
      _scopes.remove(scopeKey);
    } else {
      _scopes[scopeKey] = List.unmodifiable(ranges);
    }
    _persistScopeIfPersistent(scopeKey);
    if (notify && !_disposed) {
      notifyListeners();
    }
  }

  void protectSelection(
    String scopeKey,
    String currentText,
    TextRange selection,
  ) {
    final current = rangesFor(scopeKey, currentText);
    final updated = addProtectedRange(currentText, current, selection);
    setRanges(scopeKey, updated);
  }

  void removeRangeAt(String scopeKey, int index) {
    final current = _scopes[scopeKey];
    if (current == null || current.isEmpty) return;
    final updated = removeProtectedRangeAt(current, index);
    setRanges(scopeKey, updated);
  }

  void reconcile(String scopeKey, String oldText, String newText) {
    final existing = _scopes[scopeKey];
    if (existing == null || existing.isEmpty) return;
    final reconciled = reconcileProtectedRanges(oldText, newText, existing);
    setRanges(scopeKey, reconciled);
  }

  void clearScope(String scopeKey) => setRanges(scopeKey, const []);

  void _persistScopeIfPersistent(String scopeKey) {
    if (!_loadPreferences || scopeKey.startsWith('ephemeral_')) return;
    unawaited(_saveAll());
  }

  Future<void> _saveAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = <String, dynamic>{
        for (final entry in _scopes.entries)
          if (!entry.key.startsWith('ephemeral_') && entry.value.isNotEmpty)
            entry.key: [for (final r in entry.value) r.toJson()],
      };
      await prefs.setString(prefScopesKey, jsonEncode(payload));
    } catch (_) {
      // Ignore persistence failures in sandboxed tests.
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    super.dispose();
  }
}
