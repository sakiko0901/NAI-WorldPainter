import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nai_huishi/core/services/tag_completion_service.dart';
import 'package:nai_huishi/core/utils/prompt_translation_segments.dart';
import 'package:nai_huishi/core/utils/prompt_zh_to_en_edit.dart';
import 'package:nai_huishi/data/datasources/local/tag_completion_catalog.dart';
import 'package:nai_huishi/data/datasources/remote/free_translation_service.dart';

/// Shared state, two-tier lookup (local catalog + free online fallback), and
/// persistent LRU cache for interlinear Chinese prompt translations.
class PromptInlineTranslationService extends ChangeNotifier {
  PromptInlineTranslationService({
    TagCompletionCatalog? catalog,
    FreeTranslationService? remote,
    Future<Directory> Function()? supportDirectory,
    bool loadPreferences = true,
    bool persistCache = true,
    DateTime Function()? now,
  })  : _catalog = catalog ?? TagCompletionService.instance.catalog,
        _remote = remote ?? FreeTranslationService(),
        _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
        _loadPreferences = loadPreferences,
        _persistCache = persistCache,
        _now = now ?? DateTime.now;

  static final instance = PromptInlineTranslationService();

  static const String prefEnabledKey = 'prompt_inline_translation.enabled';
  static const String prefOnlineKey = 'prompt_inline_translation.online';
  static const String prefAutoZhToEnKey =
      'prompt_inline_translation.auto_zh_to_en';
  static const String prefLineSpacingKey = 'prompt_editor.line_spacing';
  static const String prefEmphasisHighlightKey =
      'prompt_editor.emphasis_highlight';
  static const String cacheFileName = 'prompt_inline_translation_cache.json';

  static const double minLineSpacing = 1.2;
  static const double maxLineSpacing = 2.4;
  static const double defaultLineSpacing = 1.5;
  static const double inlineExtraLineSpacing = 0.95;

  static const int maxMemoryEntries = 5000;
  static const int maxLocalMissEntries = 4000;
  static const int maxOnlineDiskEntries = 3000;
  static const int maxZhToEnEntries = 2000;
  static const Duration failureCooldown = Duration(seconds: 15);

  final TagCompletionCatalog _catalog;
  final FreeTranslationService _remote;
  final Future<Directory> Function() _supportDirectory;
  final bool _loadPreferences;
  final bool _persistCache;
  final DateTime Function() _now;

  final LinkedHashMap<String, String> _memoryCache =
      LinkedHashMap<String, String>();
  final LinkedHashSet<String> _localMisses = LinkedHashSet<String>();
  final LinkedHashMap<String, String> _onlineCache =
      LinkedHashMap<String, String>();
  final LinkedHashMap<String, String> _zhToEnCache =
      LinkedHashMap<String, String>();
  final Map<String, DateTime> _failedUntil = <String, DateTime>{};
  final Map<String, Future<void>> _inFlightOnline = <String, Future<void>>{};

  Future<void>? _initializing;
  Timer? _diskSaveTimer;
  Future<void> _diskSaveQueue = Future<void>.value();
  bool _dirtyOnlineCache = false;
  bool _disposed = false;
  bool _initialized = false;
  bool _enabledOverridden = false;
  bool _onlineOverridden = false;
  bool _autoZhToEnOverridden = false;
  bool _lineSpacingOverridden = false;
  bool _emphasisHighlightOverridden = false;
  bool _hasSavedEmphasisHighlight = false;

  bool enabled = false;
  bool onlineEnabled = true;
  bool autoZhToEnEnabled = false;
  double lineSpacing = defaultLineSpacing;
  bool emphasisHighlightEnabled = false;

  int get cachedOnlineCount => _onlineCache.length;
  bool get hasPersistedEmphasisHighlight => _hasSavedEmphasisHighlight;

  static double clampLineSpacing(double value) =>
      (value.clamp(minLineSpacing, maxLineSpacing) * 10).round() / 10.0;

  double effectiveLineHeight({required bool inlineActive}) =>
      inlineActive ? lineSpacing + inlineExtraLineSpacing : lineSpacing;

  Future<void> initialize() {
    if (_initialized) return Future<void>.value();
    return _initializing ??= _load();
  }

  Future<void> _load() async {
    if (_loadPreferences) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!_enabledOverridden) {
          enabled = prefs.getBool(prefEnabledKey) ?? enabled;
        }
        if (!_onlineOverridden) {
          onlineEnabled = prefs.getBool(prefOnlineKey) ?? onlineEnabled;
        }
        if (!_autoZhToEnOverridden) {
          autoZhToEnEnabled =
              prefs.getBool(prefAutoZhToEnKey) ?? autoZhToEnEnabled;
        }
        final savedSpacing = prefs.getDouble(prefLineSpacingKey);
        if (!_lineSpacingOverridden && savedSpacing != null) {
          lineSpacing = clampLineSpacing(savedSpacing);
        }
        final savedEmphasis = prefs.getBool(prefEmphasisHighlightKey);
        if (!_emphasisHighlightOverridden && savedEmphasis != null) {
          emphasisHighlightEnabled = savedEmphasis;
          _hasSavedEmphasisHighlight = true;
        }
      } catch (_) {
        // Defaults remain usable in tests or environments without prefs.
      }
    }

    if (_persistCache) {
      try {
        final file = await _cacheFile();
        if (await file.exists()) {
          final decoded = jsonDecode(await file.readAsString());
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              final key = entry.key?.toString().trim().toLowerCase() ?? '';
              final value = entry.value?.toString().trim() ?? '';
              if (key.isEmpty || value.isEmpty) continue;
              _putLru(_onlineCache, key, value, maxOnlineDiskEntries);
              if (!_memoryCache.containsKey(key)) {
                _putLru(_memoryCache, key, value, maxMemoryEntries);
              }
            }
          }
        }
      } catch (_) {
        // Missing path_provider or corrupt cache falls back cleanly to empty.
      }
    }

    _initialized = true;
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<File> _cacheFile() async {
    final dir = await _supportDirectory();
    return File(p.join(dir.path, cacheFileName));
  }

  Future<void> update({
    bool? enabled,
    bool? onlineEnabled,
    bool? autoZhToEnEnabled,
    double? lineSpacing,
    bool? emphasisHighlightEnabled,
  }) async {
    final nextEnabled = enabled ?? this.enabled;
    final nextOnline = onlineEnabled ?? this.onlineEnabled;
    final nextAutoZhToEn = autoZhToEnEnabled ?? this.autoZhToEnEnabled;
    final nextLineSpacing =
        lineSpacing != null ? clampLineSpacing(lineSpacing) : this.lineSpacing;
    final nextEmphasis =
        emphasisHighlightEnabled ?? this.emphasisHighlightEnabled;
    if (enabled != null) _enabledOverridden = true;
    if (onlineEnabled != null) _onlineOverridden = true;
    if (autoZhToEnEnabled != null) _autoZhToEnOverridden = true;
    if (lineSpacing != null) _lineSpacingOverridden = true;
    if (emphasisHighlightEnabled != null) {
      _emphasisHighlightOverridden = true;
      _hasSavedEmphasisHighlight = true;
    }
    final changed = nextEnabled != this.enabled ||
        nextOnline != this.onlineEnabled ||
        nextAutoZhToEn != this.autoZhToEnEnabled ||
        (nextLineSpacing - this.lineSpacing).abs() > 0.001 ||
        nextEmphasis != this.emphasisHighlightEnabled;
    this.enabled = nextEnabled;
    this.onlineEnabled = nextOnline;
    this.autoZhToEnEnabled = nextAutoZhToEn;
    this.lineSpacing = nextLineSpacing;
    this.emphasisHighlightEnabled = nextEmphasis;
    if (changed && !_disposed) {
      notifyListeners();
    }

    if (!_initialized) {
      await initialize();
    }

    if (_loadPreferences) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await Future.wait([
          prefs.setBool(prefEnabledKey, this.enabled),
          prefs.setBool(prefOnlineKey, this.onlineEnabled),
          prefs.setBool(prefAutoZhToEnKey, this.autoZhToEnEnabled),
          prefs.setDouble(prefLineSpacingKey, this.lineSpacing),
          if (_hasSavedEmphasisHighlight)
            prefs.setBool(
              prefEmphasisHighlightKey,
              this.emphasisHighlightEnabled,
            ),
        ]);
      } catch (_) {
        // Ignore preference write failure in sandboxed tests.
      }
    }
  }

  Future<void> toggleEnabled() => update(enabled: !enabled);

  Future<void> toggleAutoZhToEn() =>
      update(autoZhToEnEnabled: !autoZhToEnEnabled);

  /// Returns translations currently available synchronously in memory.
  Map<String, String> snapshotFor(List<PromptTranslationSegment> segments) {
    if (segments.isEmpty) return const {};
    final snapshot = <String, String>{};
    for (final seg in segments) {
      final hit = _memoryCache[seg.cacheKey];
      if (hit != null && hit.isNotEmpty) {
        snapshot[seg.cacheKey] = hit;
      }
    }
    return snapshot;
  }

  /// Tier 1: offline SQLite catalog batch lookup for uncached segments.
  Future<Map<String, String>> resolveLocal(
    List<PromptTranslationSegment> segments,
  ) async {
    if (!_initialized) {
      await initialize();
    }
    if (segments.isEmpty) return const {};

    final pendingSegments = <PromptTranslationSegment>[];
    final lookupKeys = <String>[];
    final seenCatalogKeys = <String>{};

    for (final seg in segments) {
      if (_memoryCache.containsKey(seg.cacheKey) ||
          _localMisses.contains(seg.catalogKey)) {
        continue;
      }
      pendingSegments.add(seg);
      if (seenCatalogKeys.add(seg.catalogKey)) {
        lookupKeys.add(seg.catalogKey);
      }
    }

    if (lookupKeys.isNotEmpty) {
      try {
        final hits = await _catalog.lookupExactTranslations(lookupKeys);
        for (final seg in pendingSegments) {
          final translation = hits[seg.catalogKey];
          if (translation != null && translation.isNotEmpty) {
            _putLru(_memoryCache, seg.cacheKey, translation, maxMemoryEntries);
          } else {
            _rememberLocalMiss(seg.catalogKey);
          }
        }
      } catch (_) {
        // Keep misses uncached if catalog DB is temporarily unavailable.
      }
    }

    return snapshotFor(segments);
  }

  /// Tier 2 (Route B): free online batch translation for remaining eligible
  /// segments, backed by persistent disk cache and failure cooldown.
  Future<Map<String, String>> resolveOnline(
    List<PromptTranslationSegment> segments, {
    CancelToken? cancelToken,
  }) async {
    if (!_initialized) {
      await initialize();
    }
    if (segments.isEmpty || !onlineEnabled) {
      return snapshotFor(segments);
    }

    final now = _now();
    _failedUntil.removeWhere((_, until) => !until.isAfter(now));

    final awaitableInFlight = <Future<void>>[];
    final queriesToFetch = <String>[];
    final seenCacheKeys = <String>{};

    for (final seg in segments) {
      if (!seg.eligibleForOnline) continue;
      final key = seg.cacheKey;
      if (_memoryCache.containsKey(key)) continue;

      final until = _failedUntil[key];
      if (until != null && until.isAfter(now)) continue;

      final existingFlight = _inFlightOnline[key];
      if (existingFlight != null) {
        if (!awaitableInFlight.contains(existingFlight)) {
          awaitableInFlight.add(existingFlight);
        }
        continue;
      }

      if (seenCacheKeys.add(key)) {
        queriesToFetch.add(seg.onlineQuery);
      }
    }

    if (queriesToFetch.isNotEmpty) {
      final completer = Completer<void>();
      final batchKeys =
          queriesToFetch.map((q) => q.toLowerCase()).toList(growable: false);
      for (final key in batchKeys) {
        _inFlightOnline[key] = completer.future;
      }

      try {
        final hits = await _remote.translateBatch(
          queriesToFetch,
          cancelToken: cancelToken,
        );
        final failedUntilTime = _now().add(failureCooldown);
        var addedOnline = false;

        for (final key in batchKeys) {
          final translated = hits[key];
          if (translated != null && translated.isNotEmpty) {
            _putLru(_memoryCache, key, translated, maxMemoryEntries);
            _putLru(_onlineCache, key, translated, maxOnlineDiskEntries);
            _failedUntil.remove(key);
            addedOnline = true;
          } else {
            _failedUntil[key] = failedUntilTime;
          }
        }

        if (addedOnline) {
          _dirtyOnlineCache = true;
          _scheduleDiskSave();
        }
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel ||
            (cancelToken?.isCancelled ?? false)) {
          rethrow;
        }
        final failedUntilTime = _now().add(failureCooldown);
        for (final key in batchKeys) {
          _failedUntil[key] = failedUntilTime;
        }
      } catch (_) {
        final failedUntilTime = _now().add(failureCooldown);
        for (final key in batchKeys) {
          _failedUntil[key] = failedUntilTime;
        }
      } finally {
        for (final key in batchKeys) {
          if (identical(_inFlightOnline[key], completer.future)) {
            _inFlightOnline.remove(key);
          }
        }
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    }

    if (awaitableInFlight.isNotEmpty) {
      await Future.wait(awaitableInFlight);
      if (cancelToken?.isCancelled ?? false) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: 'inline-translation'),
          reason: 'cancelled',
        );
      }
    }

    return snapshotFor(segments);
  }

  /// Seeds the `en -> zh` cache after a Chinese prompt segment is translated
  /// to English, so interlinear display immediately shows the user's Chinese.
  void rememberEnglishToChinese(String english, String chinese) {
    final key = english.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
    final value = chinese.trim();
    if (key.isEmpty || value.isEmpty) return;
    _putLru(_memoryCache, key, value, maxMemoryEntries);
    _putLru(_onlineCache, key, value, maxOnlineDiskEntries);
    if (_persistCache) {
      _dirtyOnlineCache = true;
      _scheduleDiskSave();
    }
  }

  /// Translates [segments] from Chinese to English using Tier 1 offline exact
  /// Danbooru catalog lookup first, then Tier 2 (Route B) free online batch.
  Future<Map<String, String>> translateChineseSegmentsToEnglish(
    List<PromptZhSegment> segments, {
    CancelToken? cancelToken,
  }) async {
    if (!_initialized) {
      await initialize();
    }
    if (segments.isEmpty) return const {};

    final result = <String, String>{};
    final missingGeneral = <String>[];
    final seenGeneral = <String>{};
    final missingArtists = <String>[];
    final seenArtists = <String>{};

    for (final seg in segments) {
      final cacheKey = '${seg.isArtist ? 'a:' : 'g:'}${seg.query}';
      final cached = _zhToEnCache[cacheKey];
      if (cached != null && cached.isNotEmpty) {
        result[seg.query] = cached;
        continue;
      }
      if (seg.isArtist) {
        if (seenArtists.add(seg.query)) missingArtists.add(seg.query);
      } else {
        if (seenGeneral.add(seg.query)) missingGeneral.add(seg.query);
      }
    }

    if (missingGeneral.isNotEmpty) {
      try {
        final localHits = await _catalog.lookupExactChineseToEnglish(
          missingGeneral,
          artistOnly: false,
        );
        for (final entry in localHits.entries) {
          _putLru(_zhToEnCache, 'g:${entry.key}', entry.value, maxZhToEnEntries);
          rememberEnglishToChinese(entry.value, entry.key);
          result[entry.key] = entry.value;
        }
      } catch (_) {
        // Missing catalog falls back to online translation below.
      }
    }

    if (missingArtists.isNotEmpty) {
      try {
        final artistHits = await _catalog.lookupExactChineseToEnglish(
          missingArtists,
          artistOnly: true,
        );
        for (final entry in artistHits.entries) {
          _putLru(_zhToEnCache, 'a:${entry.key}', entry.value, maxZhToEnEntries);
          rememberEnglishToChinese(entry.value, entry.key);
          result[entry.key] = entry.value;
        }
      } catch (_) {
        // Ignore unavailable catalog for artist queries.
      }
    }

    final unresolvedOnline =
        missingGeneral.where((q) => !result.containsKey(q)).toList();
    if (unresolvedOnline.isNotEmpty && onlineEnabled) {
      final onlineHits = await _remote.translateChineseToEnglishBatch(
        unresolvedOnline,
        cancelToken: cancelToken,
      );
      for (final entry in onlineHits.entries) {
        _putLru(_zhToEnCache, 'g:${entry.key}', entry.value, maxZhToEnEntries);
        rememberEnglishToChinese(entry.value, entry.key);
        result[entry.key] = entry.value;
      }
    }

    return result;
  }

  Future<void> clearOnlineCache() async {
    await initialize();
    _diskSaveTimer?.cancel();
    _diskSaveTimer = null;
    _dirtyOnlineCache = false;
    for (final key in _onlineCache.keys) {
      _memoryCache.remove(key);
    }
    _onlineCache.clear();
    _zhToEnCache.clear();
    _failedUntil.clear();

    try {
      final file = await _cacheFile();
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore cleanup failure in restricted test environments.
    }

    _initialized = true;
    if (!_disposed) {
      notifyListeners();
    }
  }

  @visibleForTesting
  Future<void> flushCache() async {
    _diskSaveTimer?.cancel();
    _diskSaveTimer = null;
    await _persistOnlineCache();
  }

  void _scheduleDiskSave() {
    if (_disposed || !_persistCache) return;
    _diskSaveTimer?.cancel();
    _diskSaveTimer = Timer(const Duration(milliseconds: 450), () {
      unawaited(_persistOnlineCache());
    });
  }

  Future<void> _persistOnlineCache() {
    if (!_persistCache || !_dirtyOnlineCache) return _diskSaveQueue;
    _dirtyOnlineCache = false;
    final snapshot = Map<String, String>.from(_onlineCache);
    _diskSaveQueue = _diskSaveQueue.then((_) async {
      try {
        final file = await _cacheFile();
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(jsonEncode(snapshot), flush: true);
        if (await file.exists()) {
          await file.delete();
        }
        await temp.rename(file.path);
      } catch (_) {
        // Ignore persistence failures when app support dir is unavailable.
      }
    });
    return _diskSaveQueue;
  }

  void _putLru(
    LinkedHashMap<String, String> cache,
    String key,
    String value,
    int limit,
  ) {
    cache.remove(key);
    cache[key] = value;
    while (cache.length > limit) {
      cache.remove(cache.keys.first);
    }
  }

  void _rememberLocalMiss(String catalogKey) {
    _localMisses.remove(catalogKey);
    _localMisses.add(catalogKey);
    while (_localMisses.length > maxLocalMissEntries) {
      _localMisses.remove(_localMisses.first);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _diskSaveTimer?.cancel();
    _diskSaveTimer = null;
    super.dispose();
  }
}
