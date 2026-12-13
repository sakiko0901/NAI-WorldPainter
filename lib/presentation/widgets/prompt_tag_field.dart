import 'package:nai_huishi/presentation/widgets/emphasis_controller.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui show BoxHeightStyle;
import 'package:dio/dio.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:nai_huishi/core/services/prompt_inline_translation_service.dart';
import 'package:nai_huishi/core/services/prompt_protection_service.dart';
import 'package:nai_huishi/core/services/tag_completion_service.dart';
import 'package:nai_huishi/core/utils/prompt_completion_edit.dart';
import 'package:nai_huishi/core/utils/prompt_protection.dart';
import 'package:nai_huishi/core/utils/prompt_translation_segments.dart';
import 'package:nai_huishi/core/utils/prompt_zh_to_en_edit.dart';
import 'package:nai_huishi/domain/entities/tag_completion.dart';
import 'package:nai_huishi/presentation/widgets/floating_toast.dart';
import 'package:nai_huishi/presentation/widgets/prompt_inline_translation_overlay.dart';

/// Live state for one-tap Chinese-to-English conversion inside [PromptTagField].
@immutable
class PromptZhToEnStatus {
  const PromptZhToEnStatus({
    required this.hasChinese,
    required this.translating,
  });

  final bool hasChinese;
  final bool translating;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PromptZhToEnStatus &&
          runtimeType == other.runtimeType &&
          hasChinese == other.hasChinese &&
          translating == other.translating;

  @override
  int get hashCode => Object.hash(hasChinese, translating);
}

/// Keeps the native editor and adds a caret-anchored, keyboard-safe suggestion list.
class PromptTagField extends StatefulWidget {
  const PromptTagField(
      {super.key,
      this.fieldKey,
      required this.controller,
      this.focusNode,
      this.onChanged,
      this.enabled = true,
      this.numericEmphasisEnabled = true,
      this.autofocus = false,
      this.minLines,
      this.maxLines = 1,
      this.expands = false,
      this.style,
      this.decoration = const InputDecoration(),
      this.textAlignVertical,
      this.textInputAction,
      this.service,
      this.enableInlineTranslation = true,
      this.translationService,
      this.protectionScopeKey,
      this.protectionService,
      this.showInlineTranslatePill = true,
      this.zhToEnStatus});
  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final bool enabled;
  final bool numericEmphasisEnabled;
  final bool autofocus;
  final int? minLines;
  final int? maxLines;
  final bool expands;
  final TextStyle? style;
  final InputDecoration decoration;
  final TextAlignVertical? textAlignVertical;
  final TextInputAction? textInputAction;
  final TagCompletionService? service;
  final bool enableInlineTranslation;
  final PromptInlineTranslationService? translationService;
  final String? protectionScopeKey;
  final PromptProtectionService? protectionService;
  final bool showInlineTranslatePill;
  final ValueNotifier<PromptZhToEnStatus>? zhToEnStatus;

  @override
  State<PromptTagField> createState() => PromptTagFieldState();
}

class PromptTagFieldState extends State<PromptTagField>
    with WidgetsBindingObserver {
  final _anchor = GlobalKey();
  final _removeButtonKey = GlobalKey();
  late final EmphasisController _displayController;
  bool _syncingDisplay = false;

  void _syncToDisplay() {
    if (_syncingDisplay) return;
    _syncingDisplay = true;
    _displayController.value = widget.controller.value;
    _syncingDisplay = false;
  }

  void _syncFromDisplay() {
    if (_syncingDisplay) return;
    _syncingDisplay = true;
    widget.controller.value = _displayController.value;
    _syncingDisplay = false;
  }

  final _tapGroup = Object();
  final _textScroll = ScrollController();
  final _listScroll = ScrollController();
  late FocusNode _focus;
  late TagCompletionService _service;
  late PromptInlineTranslationService _translationService;
  late PromptProtectionService _protectionService;
  late PromptProtectionInputFormatter _protectionFormatter;
  late String _effectiveScopeKey;
  late String _lastProtectionSyncedText;
  late final ValueNotifier<PromptInlineTranslationSnapshot> _translationState;
  late final Listenable _overlayRepaint;
  late TextEditingValue _previous;
  ScrollPosition? _parentScroll;
  OverlayEntry? _overlay;
  Timer? _debounce;
  Timer? _localTranslateTimer;
  Timer? _onlineTranslateTimer;
  CancelToken? _remoteRequest;
  CancelToken? _translateCancelToken;
  final Set<CancelToken> _zhToEnCancelTokens = <CancelToken>{};
  final List<PendingZhReplacement> _pendingZhReplacements =
      <PendingZhReplacement>[];
  final List<_TrackedZhSegment> _trackedZhSegments = <_TrackedZhSegment>[];
  int _generation = 0;
  int _translateGeneration = 0;
  int _controllerEpoch = 0;
  int _selected = 0;
  int? _activeProtectedIndex;
  List<TagCompletion> _items = const [];
  bool _lastInlineEnabled = false;
  PromptCompletionEdit? _edit;
  TextEditingValue? _snapshot;
  String? _status;
  bool _applying = false;
  bool _applyingZhToEn = false;
  bool _translatingZhToEn = false;
  bool _hasChineseSegments = false;
  bool _related = false;
  bool _loading = false;
  double _rowHeight = 52;
  KeyEventResult Function(FocusNode, KeyEvent)? _previousKeyHandler;

  bool get _inlineTranslationActive =>
      widget.enableInlineTranslation &&
      _translationService.enabled &&
      widget.maxLines != 1;

  List<ProtectedPromptRange> get _currentProtectedRanges =>
      widget.maxLines == 1
          ? const []
          : _protectionService.rangesFor(
              _effectiveScopeKey,
              widget.controller.text,
            );

  bool _computeHasChinese(String text) =>
      widget.enabled &&
      widget.maxLines != 1 &&
      parseAllChineseSegments(text).isNotEmpty;

  @override
  void initState() {
    super.initState();
    _displayController = EmphasisController()
      ..numericEmphasisEnabled = widget.numericEmphasisEnabled
      ..value = widget.controller.value;
    _displayController.addListener(_syncFromDisplay);
    widget.controller.addListener(_syncToDisplay);
    _service = widget.service ?? TagCompletionService.instance;
    _service.addListener(_settingsChanged);
    _translationService =
        widget.translationService ?? PromptInlineTranslationService.instance;
    _protectionService =
        widget.protectionService ?? PromptProtectionService.instance;
    _effectiveScopeKey =
        widget.protectionScopeKey ?? 'ephemeral_${identityHashCode(this)}';
    _lastProtectionSyncedText = widget.controller.text;
    _protectionFormatter = PromptProtectionInputFormatter(
      getRanges: () => _currentProtectedRanges,
      onRangesUpdated: (newText, next, {required retained}) {
        _protectionService.setRanges(
          _effectiveScopeKey,
          next,
          notify: false,
        );
        _lastProtectionSyncedText = newText;
        _displayController.protectedRanges = next;
        if (_activeProtectedIndex != null) {
          _activeProtectedIndex = null;
        }
        if (retained && mounted) {
          showFloatingToast(context, '已保留受保护的提示词');
        }
      },
    );
    _protectionService.addListener(_protectionChanged);
    unawaited(_protectionService.initialize());
    _syncProtectedRanges(notify: false);
    _translationState = ValueNotifier<PromptInlineTranslationSnapshot>(
      const PromptInlineTranslationSnapshot(),
    );
    _overlayRepaint = Listenable.merge(
        [_displayController, _textScroll, _translationState]);
    _lastInlineEnabled = _inlineTranslationActive;
    _hasChineseSegments = _computeHasChinese(widget.controller.text);
    _syncZhToEnStatus();
    _translationService.addListener(_translationSettingsChanged);
    unawaited(_translationService.initialize());
    _previous = widget.controller.value;
    widget.controller.addListener(_textChanged);
    _attachFocus();
    _textScroll.addListener(_handleTextScroll);
    WidgetsBinding.instance.addObserver(this);
    if (_inlineTranslationActive) {
      _syncTranslationForCurrentText(immediateOnline: true);
    }
  }

  void _attachFocus() {
    _focus = widget.focusNode ?? FocusNode();
    _previousKeyHandler = _focus.onKeyEvent;
    _focus.onKeyEvent = _keyEvent;
    _focus.addListener(_focusChanged);
  }

  void _detachFocus(FocusNode? external) {
    _focus.removeListener(_focusChanged);
    _focus.onKeyEvent = _previousKeyHandler;
    if (external == null) _focus.dispose();
  }

  @override
  void didUpdateWidget(covariant PromptTagField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _displayController.numericEmphasisEnabled = widget.numericEmphasisEnabled;
    if (oldWidget.translationService != widget.translationService) {
      _translationService.removeListener(_translationSettingsChanged);
      _translationService =
          widget.translationService ?? PromptInlineTranslationService.instance;
      _translationService.addListener(_translationSettingsChanged);
      unawaited(_translationService.initialize());
    }
    if (oldWidget.protectionService != widget.protectionService) {
      _protectionService.removeListener(_protectionChanged);
      _protectionService =
          widget.protectionService ?? PromptProtectionService.instance;
      _protectionService.addListener(_protectionChanged);
      unawaited(_protectionService.initialize());
    }
    if (oldWidget.protectionScopeKey != widget.protectionScopeKey) {
      _effectiveScopeKey =
          widget.protectionScopeKey ?? 'ephemeral_${identityHashCode(this)}';
      _activeProtectedIndex = null;
      _syncProtectedRanges(notify: false);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_syncToDisplay);
      widget.controller.addListener(_syncToDisplay);
      _syncToDisplay();
      oldWidget.controller.removeListener(_textChanged);
      widget.controller.addListener(_textChanged);
      _previous = widget.controller.value;
      _cancelZhToEnWork();
      _hasChineseSegments = _computeHasChinese(widget.controller.text);
      _syncZhToEnStatus();
      _activeProtectedIndex = null;
      _syncProtectedRanges(notify: false);
      _dismiss();
      if (_inlineTranslationActive) {
        _syncTranslationForCurrentText(immediateOnline: true);
      }
    } else if (oldWidget.enabled != widget.enabled ||
        oldWidget.maxLines != widget.maxLines) {
      _hasChineseSegments = _computeHasChinese(widget.controller.text);
      _syncZhToEnStatus();
      if (oldWidget.protectionService != widget.protectionService) {
        _syncProtectedRanges(notify: false);
      }
    } else if (oldWidget.zhToEnStatus != widget.zhToEnStatus) {
      _syncZhToEnStatus();
    } else if (oldWidget.protectionService != widget.protectionService) {
      _syncProtectedRanges(notify: false);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      _detachFocus(oldWidget.focusNode);
      _attachFocus();
      _dismiss();
    }
    if (!widget.enabled) _dismiss();

    final nowActive = _inlineTranslationActive;
    if (nowActive != _lastInlineEnabled) {
      _lastInlineEnabled = nowActive;
      if (nowActive) {
        _syncTranslationForCurrentText(immediateOnline: true);
      } else {
        _cancelTranslationWork();
      }
    } else if (nowActive &&
        oldWidget.translationService != widget.translationService) {
      _syncTranslationForCurrentText(immediateOnline: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _parentScroll) {
      _parentScroll?.removeListener(_dismiss);
      _parentScroll = position;
      _parentScroll?.addListener(_dismiss);
    }
    _reposition();
  }

  @override
  void didChangeMetrics() => _reposition();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dismiss();
    _cancelTranslationWork();
    _cancelZhToEnWork();
    _parentScroll?.removeListener(_dismiss);
    widget.controller.removeListener(_syncToDisplay);
    _displayController.dispose();
    widget.controller.removeListener(_textChanged);
    _service.removeListener(_settingsChanged);
    _translationService.removeListener(_translationSettingsChanged);
    _protectionService.removeListener(_protectionChanged);
    _translationState.dispose();
    _detachFocus(widget.focusNode);
    _textScroll.removeListener(_handleTextScroll);
    _textScroll.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  void _settingsChanged() {
    _dismiss();
  }

  void _handleTextScroll() {
    _reposition();
    if (_activeProtectedIndex != null && mounted) {
      setState(() {});
    }
  }

  void _protectionChanged() {
    if (!mounted) return;
    _syncProtectedRanges();
  }

  void _syncProtectedRanges({bool notify = true}) {
    final ranges = _currentProtectedRanges;
    _lastProtectionSyncedText = widget.controller.text;
    _displayController.protectedRanges = ranges;
    if (_activeProtectedIndex != null &&
        (_activeProtectedIndex! < 0 ||
            _activeProtectedIndex! >= ranges.length)) {
      _activeProtectedIndex = null;
    }
    if (notify && mounted) {
      setState(() {});
    }
  }

  void _protectSelection(TextSelection selection) {
    if (!selection.isValid || selection.isCollapsed || widget.maxLines == 1) {
      return;
    }
    _protectionService.protectSelection(
      _effectiveScopeKey,
      widget.controller.text,
      TextRange(start: selection.start, end: selection.end),
    );
    widget.controller.selection =
        TextSelection.collapsed(offset: selection.end);
    _syncProtectedRanges();
    if (mounted) {
      showFloatingToast(context, '已保护选中提示词');
    }
  }

  void _unprotectSelection(TextSelection selection) {
    if (!selection.isValid || selection.isCollapsed) return;
    final ranges = _currentProtectedRanges;
    final remaining = <ProtectedPromptRange>[
      for (final range in ranges)
        if (!(range.start < selection.end && range.end > selection.start))
          range,
    ];
    _protectionService.setRanges(_effectiveScopeKey, remaining);
    _activeProtectedIndex = null;
    _syncProtectedRanges();
    if (mounted) {
      showFloatingToast(context, '已取消保护');
    }
  }

  void _removeProtectedAt(int index) {
    _protectionService.removeRangeAt(_effectiveScopeKey, index);
    _activeProtectedIndex = null;
    _syncProtectedRanges();
    if (mounted) {
      showFloatingToast(context, '已取消保护');
    }
  }

  ({double totalHeight, double runHeight, double extraHeight}) _lineLayoutMetrics({
    required bool multiLine,
    required bool inlineActive,
  }) {
    if (!multiLine) {
      return (totalHeight: 1.35, runHeight: 1.35, extraHeight: 0.0);
    }
    final totalHeight =
        _translationService.effectiveLineHeight(inlineActive: inlineActive);
    final runHeight = math.min(1.35, totalHeight);
    final extraHeight = math.max(0.0, totalHeight - runHeight);
    return (
      totalHeight: totalHeight,
      runHeight: runHeight,
      extraHeight: extraHeight,
    );
  }

  List<Rect> _protectedRangeLineRectsInEditable(
    RenderEditable editable,
    ProtectedPromptRange range, {
    required double baseFontSize,
    required double extraLineHeight,
    required double runHeight,
    required TextScaler textScaler,
  }) {
    final textLen = _displayController.text.length;
    if (range.start < 0 || range.end > textLen || range.start >= range.end) {
      return const [];
    }
    List<TextBox> rawBoxes;
    try {
      rawBoxes = editable.getBoxesForSelection(
        TextSelection(baseOffset: range.start, extentOffset: range.end),
      );
    } catch (_) {
      return const [];
    }
    final lines = mergeEditableBoxesByLine(rawBoxes);
    if (lines.isEmpty || extraLineHeight <= 0) return lines;

    final scaledBase = textScaler.scale(baseFontSize);
    final halfExtra = scaledBase * extraLineHeight / 2.0;
    return [
      for (final rect in lines)
        rect.height >= scaledBase * (runHeight + 0.35)
            ? Rect.fromLTRB(
                rect.left,
                rect.top + halfExtra - 1.5,
                rect.right,
                math.max(rect.top + scaledBase, rect.bottom - halfExtra + 1.5),
              )
            : rect,
    ];
  }

  int? _hitTestProtectedRange(Offset globalPosition) {
    final ranges = _currentProtectedRanges;
    if (ranges.isEmpty || !mounted) return null;
    final anchor = _anchor.currentContext?.findRenderObject();
    final editable = findRenderEditable(anchor);
    if (editable == null || !editable.attached || !editable.hasSize) {
      return null;
    }
    final localPos = editable.globalToLocal(globalPosition);
    final baseFontSize = widget.style?.fontSize ?? 14.0;
    final metrics = _lineLayoutMetrics(
      multiLine: widget.maxLines != 1,
      inlineActive: _inlineTranslationActive,
    );
    final textScaler = MediaQuery.textScalerOf(context);

    for (var i = 0; i < ranges.length; i++) {
      final lineRects = _protectedRangeLineRectsInEditable(
        editable,
        ranges[i],
        baseFontSize: baseFontSize,
        extraLineHeight: metrics.extraHeight,
        runHeight: metrics.runHeight,
        textScaler: textScaler,
      );
      for (final rect in lineRects) {
        if (rect.inflate(4.0).contains(localPos)) {
          return i;
        }
      }
    }
    return null;
  }

  Rect? _computeActiveProtectedBoxRect(
    int index, {
    required double baseFontSize,
    required double extraLineHeight,
    required double runHeight,
    required TextScaler textScaler,
  }) {
    final ranges = _currentProtectedRanges;
    if (index < 0 || index >= ranges.length) return null;
    final anchor = _anchor.currentContext?.findRenderObject();
    final editable = findRenderEditable(anchor);
    if (anchor is! RenderBox ||
        !anchor.attached ||
        !anchor.hasSize ||
        editable == null ||
        !editable.attached ||
        !editable.hasSize) {
      return null;
    }
    final lineRects = _protectedRangeLineRectsInEditable(
      editable,
      ranges[index],
      baseFontSize: baseFontSize,
      extraLineHeight: extraLineHeight,
      runHeight: runHeight,
      textScaler: textScaler,
    );
    if (lineRects.isEmpty) return null;

    var union = lineRects.first;
    for (var i = 1; i < lineRects.length; i++) {
      union = union.expandToInclude(lineRects[i]);
    }
    final origin = editable.localToGlobal(Offset.zero, ancestor: anchor);
    final shifted = union.shift(origin);
    final w = anchor.size.width;
    final h = anchor.size.height;
    final left = (shifted.left - 3.0).clamp(0.0, w);
    final top = (shifted.top - 2.0).clamp(0.0, h);
    final right = (shifted.right + 3.0).clamp(0.0, w);
    final bottom = (shifted.bottom + 2.0).clamp(0.0, h);
    if (right - left < 8.0 || bottom - top < 8.0) return null;
    return Rect.fromLTRB(left, top, right, bottom);
  }

  bool _isPointOnRemoveButton(Offset globalPosition) {
    final removeBox = _removeButtonKey.currentContext?.findRenderObject();
    if (removeBox is! RenderBox || !removeBox.attached || !removeBox.hasSize) {
      return false;
    }
    final localToBtn = removeBox.globalToLocal(globalPosition);
    return (Offset.zero & removeBox.size).contains(localToBtn);
  }

  bool _canStartProtectedLongPressAt(Offset globalPosition) {
    if (!widget.enabled || widget.maxLines == 1) return false;
    if (_isPointOnRemoveButton(globalPosition)) return false;
    return _hitTestProtectedRange(globalPosition) != null;
  }

  void _handleProtectedPointerDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != 0 &&
        (event.buttons & kPrimaryButton) == 0) {
      return;
    }
    if (!widget.enabled || widget.maxLines == 1) return;
    if (_isPointOnRemoveButton(event.position)) return;

    final hit = _hitTestProtectedRange(event.position);
    if (_activeProtectedIndex != null && hit != _activeProtectedIndex) {
      setState(() => _activeProtectedIndex = null);
    }
  }

  void _handleProtectedLongPressStart(LongPressStartDetails details) {
    final hit = _hitTestProtectedRange(details.globalPosition);
    if (hit == null || !mounted) return;
    setState(() => _activeProtectedIndex = hit);
    HapticFeedback.mediumImpact();
    _dismiss();
    ContextMenuController.removeAny();
    final ranges = _currentProtectedRanges;
    if (!widget.controller.selection.isCollapsed && hit < ranges.length) {
      widget.controller.selection =
          TextSelection.collapsed(offset: ranges[hit].end);
    }
    if (_focus.hasFocus) {
      _focus.unfocus();
    }
  }

  void _translationSettingsChanged() {
    if (!mounted) return;
    final nowActive = _inlineTranslationActive;
    final becameActive = nowActive && !_lastInlineEnabled;
    _lastInlineEnabled = nowActive;
    if (!nowActive) {
      _cancelTranslationWork();
      setState(() {});
      return;
    }
    _syncTranslationForCurrentText(
        immediateOnline: becameActive || !_focus.hasFocus);
    setState(() {});
  }

  void _cancelTranslationWork() {
    _translateGeneration++;
    _localTranslateTimer?.cancel();
    _localTranslateTimer = null;
    _onlineTranslateTimer?.cancel();
    _onlineTranslateTimer = null;
    _translateCancelToken?.cancel();
    _translateCancelToken = null;
    _translationState.value = const PromptInlineTranslationSnapshot();
  }

  void _syncTranslationForCurrentText({bool immediateOnline = false}) {
    final text = _displayController.text;
    final generation = ++_translateGeneration;
    _localTranslateTimer?.cancel();
    _onlineTranslateTimer?.cancel();
    _translateCancelToken?.cancel();
    _translateCancelToken = null;

    if (text.isEmpty) {
      _translationState.value = const PromptInlineTranslationSnapshot();
      return;
    }

    final segments = parsePromptTranslationSegments(text);
    _translationState.value = PromptInlineTranslationSnapshot(
      sourceText: text,
      segments: segments,
      translations: _translationService.snapshotFor(segments),
    );

    if (segments.isEmpty) return;

    final localDelay = Duration(milliseconds: immediateOnline ? 10 : 60);
    _localTranslateTimer = Timer(localDelay, () async {
      if (!mounted ||
          generation != _translateGeneration ||
          !_inlineTranslationActive ||
          _displayController.text != text) {
        return;
      }
      final localMap = await _translationService.resolveLocal(segments);
      if (!mounted ||
          generation != _translateGeneration ||
          !_inlineTranslationActive ||
          _displayController.text != text) {
        return;
      }
      _translationState.value = PromptInlineTranslationSnapshot(
        sourceText: text,
        segments: segments,
        translations: localMap,
      );

      if (!_translationService.onlineEnabled) return;
      final hasPendingOnline = segments.any(
        (s) => s.eligibleForOnline && !localMap.containsKey(s.cacheKey),
      );
      if (!hasPendingOnline) return;

      final onlineDelay = Duration(milliseconds: immediateOnline ? 80 : 650);
      _onlineTranslateTimer = Timer(onlineDelay, () async {
        if (!mounted ||
            generation != _translateGeneration ||
            !_inlineTranslationActive ||
            _displayController.text != text) {
          return;
        }
        final token = _translateCancelToken = CancelToken();
        try {
          final merged = await _translationService.resolveOnline(
            segments,
            cancelToken: token,
          );
          if (!mounted ||
              generation != _translateGeneration ||
              !_inlineTranslationActive ||
              _displayController.text != text) {
            return;
          }
          _translationState.value = PromptInlineTranslationSnapshot(
            sourceText: text,
            segments: segments,
            translations: merged,
          );
        } catch (_) {
          // Cancellation or transient network failures keep existing labels.
        }
      });
    });
  }

  void _cancelZhToEnWork() {
    _controllerEpoch++;
    for (final token in _zhToEnCancelTokens) {
      token.cancel();
    }
    _zhToEnCancelTokens.clear();
    _pendingZhReplacements.clear();
    _trackedZhSegments.clear();
    _translatingZhToEn = false;
  }

  Future<void> _translateCommittedChineseSegment(PromptZhSegment segment) async {
    final epoch = _controllerEpoch;
    final token = CancelToken();
    _zhToEnCancelTokens.add(token);
    final tracked = _TrackedZhSegment(
      start: segment.start,
      end: segment.end,
      rawText: segment.rawText,
      chineseCommaOffset: segment.chineseCommaOffset,
    );
    _trackedZhSegments.add(tracked);
    try {
      final hits = await _translationService.translateChineseSegmentsToEnglish(
        [segment],
        cancelToken: token,
      );
      if (!mounted || epoch != _controllerEpoch || token.isCancelled) return;
      final translated = hits[segment.query];
      if (translated == null || translated.trim().isEmpty) return;

      _applyZhReplacements([
        PendingZhReplacement(
          start: tracked.start,
          end: tracked.end,
          expectedOriginal: tracked.rawText,
          translatedEnglish: translated,
          chineseCommaOffset: tracked.chineseCommaOffset,
        ),
      ]);
    } catch (_) {
      // Cancellation or network errors leave user's original Chinese intact.
    } finally {
      _zhToEnCancelTokens.remove(token);
      _trackedZhSegments.remove(tracked);
    }
  }

  void _syncZhToEnStatus() {
    final notifier = widget.zhToEnStatus;
    if (notifier == null) return;
    final next = PromptZhToEnStatus(
      hasChinese: _hasChineseSegments,
      translating: _translatingZhToEn,
    );
    if (notifier.value == next) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.zhToEnStatus == notifier) {
          final deferred = PromptZhToEnStatus(
            hasChinese: _hasChineseSegments,
            translating: _translatingZhToEn,
          );
          if (notifier.value != deferred) {
            notifier.value = deferred;
          }
        }
      });
      return;
    }
    notifier.value = next;
  }

  /// Translates every Chinese segment currently inside the prompt box.
  Future<void> translateAllChineseSegments({bool showEmptyToast = false}) async {
    if (_translatingZhToEn || !widget.enabled || widget.maxLines == 1) return;
    final text = widget.controller.text;
    final segments = parseAllChineseSegments(text);
    if (segments.isEmpty) {
      if (_hasChineseSegments && mounted) {
        setState(() => _hasChineseSegments = false);
      } else {
        _hasChineseSegments = false;
      }
      _syncZhToEnStatus();
      if (showEmptyToast && mounted) {
        showFloatingToast(context, '当前提示词中没有可翻译的中文');
      }
      return;
    }

    final epoch = _controllerEpoch;
    final token = CancelToken();
    _zhToEnCancelTokens.add(token);
    setState(() => _translatingZhToEn = true);
    _syncZhToEnStatus();

    try {
      final hits = await _translationService.translateChineseSegmentsToEnglish(
        segments,
        cancelToken: token,
      );
      if (!mounted || epoch != _controllerEpoch || token.isCancelled) return;

      final replacements = <PendingZhReplacement>[
        for (final seg in segments)
          if (hits[seg.query] != null && hits[seg.query]!.trim().isNotEmpty)
            PendingZhReplacement(
              start: seg.start,
              end: seg.end,
              expectedOriginal: seg.rawText,
              translatedEnglish: hits[seg.query]!,
              chineseCommaOffset: seg.chineseCommaOffset,
            ),
      ];
      final applied = _applyZhReplacements(replacements);
      if (!applied && mounted) {
        showFloatingToast(context, '暂未获取到英文译文，请检查网络后重试');
      }
    } catch (_) {
      if (mounted && epoch == _controllerEpoch && !token.isCancelled) {
        showFloatingToast(context, '暂未获取到英文译文，请检查网络后重试');
      }
    } finally {
      _zhToEnCancelTokens.remove(token);
      if (mounted) {
        setState(() {
          _translatingZhToEn = false;
          _hasChineseSegments = _computeHasChinese(widget.controller.text);
        });
        _syncZhToEnStatus();
      } else {
        _translatingZhToEn = false;
      }
    }
  }

  bool _applyZhReplacements(List<PendingZhReplacement> replacements) {
    if (!mounted || replacements.isEmpty) return false;
    final current = widget.controller.value;
    if (current.composing.isValid && !current.composing.isCollapsed) {
      _pendingZhReplacements.addAll(replacements);
      return true;
    }

    final valid = replacements
        .where(
          (r) =>
              r.start >= 0 &&
              r.end <= current.text.length &&
              r.start < r.end &&
              r.translatedEnglish.trim().isNotEmpty &&
              current.text.substring(r.start, r.end) == r.expectedOriginal,
        )
        .toList()
      ..sort((a, b) => b.start.compareTo(a.start));
    if (valid.isEmpty) return false;

    final next = applySurgicalChineseReplacements(current, valid);
    if (next == null) return false;

    for (final r in valid) {
      final commaOffset = r.chineseCommaOffset;
      if (commaOffset != null &&
          commaOffset >= r.end &&
          commaOffset < current.text.length &&
          current.text[commaOffset] == '，') {
        final hasSpaceAfter = commaOffset + 1 < current.text.length &&
            current.text[commaOffset + 1] == ' ';
        final commaDelta = (hasSpaceAfter ? 1 : 2) - 1;
        for (final tracked in _trackedZhSegments) {
          if (tracked.start > commaOffset) {
            tracked.start += commaDelta;
            tracked.end += commaDelta;
          }
          if (tracked.chineseCommaOffset != null &&
              tracked.chineseCommaOffset! > commaOffset) {
            tracked.chineseCommaOffset =
                tracked.chineseCommaOffset! + commaDelta;
          }
        }
      }
      final delta = r.translatedEnglish.trim().length - (r.end - r.start);
      for (final tracked in _trackedZhSegments) {
        if (tracked.start >= r.end) {
          tracked.start += delta;
          tracked.end += delta;
        }
        if (tracked.chineseCommaOffset != null &&
            tracked.chineseCommaOffset! >= r.end) {
          tracked.chineseCommaOffset = tracked.chineseCommaOffset! + delta;
        }
      }
    }

    _applyingZhToEn = true;
    _dismiss();
    widget.controller.value = next;
    _applyingZhToEn = false;
    widget.onChanged?.call(next.text);
    return true;
  }

  void _flushPendingZhReplacements() {
    if (!mounted || _pendingZhReplacements.isEmpty) return;
    final current = widget.controller.value;
    if (current.composing.isValid && !current.composing.isCollapsed) return;
    final batch = List<PendingZhReplacement>.from(_pendingZhReplacements);
    _pendingZhReplacements.clear();
    _applyZhReplacements(batch);
  }

  void _focusChanged() {
    if (!_focus.hasFocus) {
      _dismiss();
    } else {
      unawaited(_service.initialize());
    }
  }

  void _textChanged() {
    final previousValue = _previous;
    final value = widget.controller.value;
    final changed = value.text != previousValue.text ||
        (value.composing.isCollapsed && !previousValue.composing.isCollapsed);
    _previous = value;

    if (changed) {
      if (_lastProtectionSyncedText != value.text) {
        _protectionService.reconcile(
          _effectiveScopeKey,
          _lastProtectionSyncedText,
          value.text,
        );
        _lastProtectionSyncedText = value.text;
        _displayController.protectedRanges = _currentProtectedRanges;
        if (_activeProtectedIndex != null) {
          _activeProtectedIndex = null;
        }
      }
      final hasZh = _computeHasChinese(value.text);
      if (hasZh != _hasChineseSegments) {
        if (mounted) {
          setState(() => _hasChineseSegments = hasZh);
        } else {
          _hasChineseSegments = hasZh;
        }
        _syncZhToEnStatus();
      }
    }

    final composing = value.composing.isValid && !value.composing.isCollapsed;
    if (!_applyingZhToEn) {
      if (_pendingZhReplacements.isNotEmpty && !composing) {
        scheduleMicrotask(_flushPendingZhReplacements);
      }
      if (changed &&
          _translationService.autoZhToEnEnabled &&
          widget.enabled &&
          widget.maxLines != 1) {
        final committed = detectCommittedChineseSegment(previousValue, value);
        if (committed != null) {
          unawaited(_translateCommittedChineseSegment(committed));
        }
      }
    }

    if (changed && _inlineTranslationActive && !composing) {
      _syncTranslationForCurrentText(immediateOnline: !_focus.hasFocus);
    }
    if (_applying || _applyingZhToEn) return;
    _dismiss();
    if (!changed || !_focus.hasFocus || !widget.enabled) return;
    final edit = PromptCompletionEdit.parse(value);
    if (edit == null || edit.query.isEmpty) return;
    // One Chinese character is useful; English starts at two characters.
    if (edit.query.length < 2 &&
        !RegExp(r'[\u3400-\u9fff]').hasMatch(edit.query)) {
      return;
    }
    _debounce =
        Timer(const Duration(milliseconds: 140), () => _query(edit, value));
  }

  Future<void> _query(
      PromptCompletionEdit edit, TextEditingValue snapshot) async {
    final generation = ++_generation;
    await _service.initialize();
    if (!_current(generation, snapshot) || !_service.enabled) return;
    _edit = edit;
    _snapshot = snapshot;
    _loading = true;
    _status = '正在查询词库…';
    _show();
    try {
      final local =
          await _service.search(edit.query, artistOnly: edit.artistOnly);
      if (!_current(generation, snapshot)) return;
      _items = _rank(local, edit);
      _loading = false;
      _status = null;
      if (_items.isEmpty && !_service.onlineEnabled) {
        _dismiss();
        return;
      }
      _show();
    } catch (_) {
      if (!_current(generation, snapshot)) return;
      _loading = false;
      _status = '离线词库暂不可用，可在补全设置中重试';
      _show();
    }
    if (!_service.onlineEnabled || !_current(generation, snapshot)) return;
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!_current(generation, snapshot)) return;
    try {
      final remote = await _service.online(edit.query,
          cancelToken: _remoteRequest = CancelToken());
      if (!_current(generation, snapshot)) return;
      final seen = _items.map((t) => t.tag).toSet();
      final selectedTag = _items.isEmpty ? null : _items[_selected].tag;
      _items = _rank([
        ..._items,
        ...remote.where(
            (t) => seen.add(t.tag) && (!edit.artistOnly || t.category == 1))
      ], edit);
      if (selectedTag != null) {
        _selected = math.max(0, _items.indexWhere((t) => t.tag == selectedTag));
      }
      _status = _items.isEmpty ? '没有匹配的标签' : null;
      _show();
    } catch (_) {
      if (!_current(generation, snapshot)) return;
      _status = _items.isEmpty ? '在线查询暂不可用' : '在线暂不可用，已显示离线结果';
      _show();
    }
  }

  List<TagCompletion> _rank(
      List<TagCompletion> items, PromptCompletionEdit edit) {
    // Stable partition keeps remote updates from reshuffling local matches.
    return [
      ...items.where((t) => !edit.existing.contains(t.tag)),
      ...items.where((t) => edit.existing.contains(t.tag))
    ];
  }

  bool _current(int generation, TextEditingValue snapshot) =>
      mounted &&
      generation == _generation &&
      widget.enabled &&
      _focus.hasFocus &&
      widget.controller.value == snapshot;

  void _dismiss() {
    _generation++;
    _debounce?.cancel();
    _remoteRequest?.cancel();
    _remoteRequest = null;
    _overlay?.remove();
    _overlay?.dispose();
    _overlay = null;
    _items = const [];
    _selected = 0;
    _status = null;
    _related = false;
    _loading = false;
  }

  void _show() {
    if (!mounted || !_focus.hasFocus) return;
    if (_overlay == null) {
      _overlay = OverlayEntry(builder: _buildOverlay);
      Overlay.of(context, rootOverlay: true).insert(_overlay!);
    } else {
      _overlay!.markNeedsBuild();
    }
  }

  void _reposition() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _overlay?.markNeedsBuild();
    });
  }

  RenderEditable? _editable(RenderObject? node) {
    if (node is RenderEditable) return node;
    RenderEditable? result;
    node?.visitChildren((child) {
      result ??= _editable(child);
    });
    return result;
  }

  Widget _buildOverlay(BuildContext overlayContext) {
    final anchor = _anchor.currentContext?.findRenderObject();
    final editable = _editable(anchor);
    final root =
        Overlay.of(context, rootOverlay: true).context.findRenderObject();
    if (anchor is! RenderBox ||
        root is! RenderBox ||
        editable == null ||
        !anchor.attached) {
      return const SizedBox.shrink();
    }
    final media = MediaQuery.of(overlayContext);
    final origin = root.localToGlobal(Offset.zero);
    final fieldOrigin = anchor.localToGlobal(Offset.zero) - origin;
    final caretRect =
        editable.getLocalRectForCaret(widget.controller.selection.extent);
    final caret = editable.localToGlobal(caretRect.bottomLeft) - origin;
    final topLimit = math.max(8.0, media.padding.top - origin.dy + 8);
    final bottomLimit = math.min(
            root.size.height,
            media.size.height -
                math.max(media.viewInsets.bottom, media.padding.bottom) -
                origin.dy) -
        8;
    final rowTop = caret.dy - caretRect.height;
    if (caret.dy < topLimit || rowTop > bottomLimit) {
      return const SizedBox.shrink();
    }
    final below = bottomLimit - caret.dy - 6;
    final above = rowTop - topLimit - 6;
    final space = math.max(below, above);
    if (space < 55) return const SizedBox.shrink();
    _rowHeight = math.max(52, media.textScaler.scale(13) * 2.6 + 14);
    final desired = math.min(4, _items.length) * _rowHeight +
        40 +
        (_status == null ? 0 : 32);
    final height = math.min(math.max(80.0, desired), space);
    final useBelow = below >= height;
    final width = math.min(440.0,
        math.min(math.max(anchor.size.width, 270.0), root.size.width - 24));
    final left = fieldOrigin.dx
        .clamp(12.0, math.max(12.0, root.size.width - width - 12));
    final top = useBelow ? caret.dy + 6 : rowTop - height - 6;
    return Positioned(
        left: left.toDouble(),
        top: math.max(topLimit, top),
        width: width,
        height: height,
        child: InheritedTheme.captureAll(
            context, TextFieldTapRegion(groupId: _tapGroup, child: _panel())));
  }

  Widget _panel() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Material(
        key: const ValueKey('tag-completion-panel'),
        color: Color.alphaBlend(
            colors.onSurface.withValues(alpha: 0.025), colors.surface),
        elevation: 3,
        shadowColor: colors.shadow.withValues(alpha: 0.18),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: colors.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          SizedBox(
              height: 40,
              child: Row(children: [
                const SizedBox(width: 12),
                Expanded(
                    child: Text(_related ? '相关标签' : '标签补全',
                        style: theme.textTheme.labelMedium
                            ?.copyWith(color: colors.onSurfaceVariant))),
                if (!_related &&
                    _items.isNotEmpty &&
                    _service.onlineEnabled &&
                    _items.any((t) => t.tag == _edit?.query))
                  TextButton(
                      onPressed: _loadRelated,
                      style: TextButton.styleFrom(
                          minimumSize: const Size(48, 36),
                          padding: const EdgeInsets.symmetric(horizontal: 8)),
                      child: const Text('相关', style: TextStyle(fontSize: 12))),
                IconButton(
                    tooltip: '关闭补全',
                    onPressed: _dismiss,
                    visualDensity: VisualDensity.compact,
                    constraints:
                        const BoxConstraints(minWidth: 40, minHeight: 36),
                    icon: const Icon(CupertinoIcons.xmark, size: 13)),
              ])),
          if (_items.isNotEmpty)
            Expanded(
                child: Scrollbar(
                    controller: _listScroll,
                    child: ListView.builder(
                        controller: _listScroll,
                        padding: EdgeInsets.zero,
                        itemExtent: _rowHeight,
                        itemCount: _items.length,
                        itemBuilder: (context, index) {
                          final item = _items[index];
                          final existing =
                              _edit?.existing.contains(item.tag) ?? false;
                          final subtitle = _service.showTranslation &&
                                  item.translation.isNotEmpty
                              ? item.translation
                              : item.alias == null
                                  ? item.categoryLabel
                                  : '别名：${item.alias}';
                          return Semantics(
                              selected: index == _selected,
                              button: true,
                              label:
                                  '${item.displayTag}，$subtitle${existing ? '，已添加' : ''}',
                              child: InkWell(
                                  onTap: () => _select(index),
                                  canRequestFocus: false,
                                  child: Container(
                                      color: index == _selected
                                          ? colors.primary
                                              .withValues(alpha: 0.10)
                                          : null,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 5),
                                      child: Row(children: [
                                        Expanded(
                                            child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                              Text(item.displayTag,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      color: existing
                                                          ? colors
                                                              .onSurfaceVariant
                                                          : colors.onSurface)),
                                              Text(subtitle,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                      fontSize: 11,
                                                      color: colors
                                                          .onSurfaceVariant)),
                                            ])),
                                        const SizedBox(width: 8),
                                        Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: [
                                              Text(
                                                  existing
                                                      ? '已添加'
                                                      : item.categoryLabel,
                                                  style: TextStyle(
                                                      fontSize: 10,
                                                      color: colors
                                                          .onSurfaceVariant)),
                                              if (item.count > 0)
                                                Text(_count(item.count),
                                                    style: TextStyle(
                                                        fontSize: 10,
                                                        color: colors
                                                            .onSurfaceVariant))
                                            ]),
                                      ]))));
                        }))),
          if (_status != null)
            Flexible(
                child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    child: Text(_status!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11, color: colors.onSurfaceVariant)))),
        ]));
  }

  String _count(int count) =>
      count >= 10000 ? '${(count / 10000).toStringAsFixed(1)}万' : '$count';

  Future<void> _loadRelated() async {
    final current = widget.controller.value;
    if (!current.selection.isValid || !current.composing.isCollapsed) return;
    var cursor = current.selection.end;
    while (cursor > 0 && ',， \n\r'.contains(current.text[cursor - 1])) {
      cursor--;
    }
    final edit = PromptCompletionEdit.parse(
        current.copyWith(selection: TextSelection.collapsed(offset: cursor)),
        allowBoundary: true);
    if (edit == null) return;
    _dismiss();
    _edit = edit;
    _snapshot = current;
    final generation = ++_generation;
    _related = true;
    _loading = true;
    _items = const [];
    _selected = 0;
    _status = '正在查找相关标签…';
    _show();
    try {
      final result = await _service.online(edit.query,
          related: true, cancelToken: _remoteRequest = CancelToken());
      if (!_current(generation, current)) return;
      _items = result
          .where((t) => t.tag != edit.query && !edit.existing.contains(t.tag))
          .toList();
      _status = _items.isEmpty ? '暂无相关标签' : null;
    } catch (_) {
      if (!_current(generation, current)) return;
      _status = '相关标签查询失败，请稍后重试';
    }
    _loading = false;
    _show();
  }

  void _select(int index) {
    if (index < 0 ||
        index >= _items.length ||
        _edit == null ||
        widget.controller.value != _snapshot) {
      _dismiss();
      return;
    }
    final next = _edit!.apply(widget.controller.value, _items[index].tag,
        autoComma: _service.autoComma, related: _related);
    _dismiss();
    _applying = true;
    widget.controller.value = next;
    _applying = false;
    widget.onChanged?.call(next.text);
    _focus.requestFocus();
  }

  KeyEventResult _keyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.space &&
        HardwareKeyboard.instance.isControlPressed &&
        HardwareKeyboard.instance.isShiftPressed &&
        _service.onlineEnabled) {
      _loadRelated();
      return KeyEventResult.handled;
    }
    if (_overlay != null &&
        event is! KeyUpEvent &&
        widget.controller.value.composing.isCollapsed) {
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.escape) {
        _dismiss();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter &&
          HardwareKeyboard.instance.isShiftPressed) {
        _dismiss();
        if (widget.maxLines != 1 && event is KeyDownEvent) {
          final value = widget.controller.value;
          final selection = value.selection;
          final next = TextEditingValue(
              text:
                  value.text.replaceRange(selection.start, selection.end, '\n'),
              selection: TextSelection.collapsed(offset: selection.start + 1));
          _applying = true;
          widget.controller.value = next;
          _applying = false;
          widget.onChanged?.call(next.text);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      if (_items.isNotEmpty && !_loading) {
        if (key == LogicalKeyboardKey.arrowDown ||
            key == LogicalKeyboardKey.arrowUp) {
          _selected =
              (_selected + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) %
                  _items.length;
          if (_listScroll.hasClients) {
            _listScroll.jumpTo((_selected * _rowHeight)
                .clamp(0.0, _listScroll.position.maxScrollExtent));
          }
          _overlay?.markNeedsBuild();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.tab || key == LogicalKeyboardKey.enter) {
          _select(_selected);
          return KeyEventResult.handled;
        }
      }
    }
    return _previousKeyHandler?.call(node, event) ?? KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final inlineActive = _inlineTranslationActive;
    final baseFontSize = widget.style?.fontSize ?? 14.0;
    final subFontSize = (baseFontSize * 0.72).clamp(9.0, 11.5);
    final theme = Theme.of(context);
    final labelColor = theme.colorScheme.onSurfaceVariant.withValues(
      alpha: theme.brightness == Brightness.dark ? 0.76 : 0.80,
    );
    final subFontFamily =
        widget.style?.fontFamily ?? DefaultTextStyle.of(context).style.fontFamily;

    final multiLine = widget.maxLines != 1;
    final metrics = _lineLayoutMetrics(
      multiLine: multiLine,
      inlineActive: inlineActive,
    );

    TextStyle? effectiveStyle = widget.style;
    StrutStyle? effectiveStrutStyle;
    double? effectiveCursorHeight;
    InputDecoration effectiveDecoration = widget.decoration;

    if (multiLine) {
      effectiveStyle = (widget.style ?? const TextStyle()).copyWith(
        fontSize: baseFontSize,
        // Encode totalHeight into sub-0.005px epsilon so TextPainter.text=
        // invalidates its _layoutTemplate whenever StrutStyle.height changes.
        height: metrics.runHeight + metrics.totalHeight * 1e-4,
        leadingDistribution: TextLeadingDistribution.even,
      );
      effectiveStrutStyle = StrutStyle(
        fontSize: baseFontSize,
        height: metrics.totalHeight,
        leading: 0,
        leadingDistribution: TextLeadingDistribution.even,
        forceStrutHeight: true,
      );
      effectiveCursorHeight = baseFontSize * metrics.runHeight;
    }

    if (inlineActive) {
      final themePadding = theme.inputDecorationTheme.contentPadding;
      final basePadding = (widget.decoration.contentPadding ??
              themePadding ??
              ((widget.decoration.isDense ?? false)
                  ? const EdgeInsets.fromLTRB(12, 8, 12, 8)
                  : const EdgeInsets.fromLTRB(12, 12, 12, 12)))
          .resolve(Directionality.of(context));
      effectiveDecoration = widget.decoration.copyWith(
        contentPadding: basePadding.copyWith(
          bottom: basePadding.bottom + subFontSize + 6,
        ),
      );
    }

    final field = TextField(
      key: widget.fieldKey,
      groupId: _tapGroup,
      controller: _displayController,
      focusNode: _focus,
      scrollController: _textScroll,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      expands: widget.expands,
      inputFormatters: widget.maxLines == 1 ? null : [_protectionFormatter],
      style: effectiveStyle,
      strutStyle: effectiveStrutStyle,
      cursorHeight: effectiveCursorHeight,
      selectionHeightStyle: multiLine ? ui.BoxHeightStyle.tight : null,
      decoration: effectiveDecoration,
      textAlignVertical: widget.textAlignVertical,
      textInputAction: widget.textInputAction,
      onChanged: widget.onChanged,
      contextMenuBuilder: (context, state) {
        final selection = state.textEditingValue.selection;
        final hasSelection = selection.isValid && !selection.isCollapsed;
        if (_activeProtectedIndex != null && !hasSelection) {
          return const SizedBox.shrink();
        }
        final currentProtected = _currentProtectedRanges;
        final fullyCovered = hasSelection &&
            currentProtected.any(
              (r) => r.start <= selection.start && r.end >= selection.end,
            );
        final overlapsProtected = hasSelection &&
            currentProtected.any(
              (r) => r.start < selection.end && r.end > selection.start,
            );
        return AdaptiveTextSelectionToolbar.buttonItems(
            anchors: state.contextMenuAnchors,
            buttonItems: [
              if (widget.maxLines != 1 && hasSelection && !fullyCovered)
                ContextMenuButtonItem(
                  label: '保护提示词',
                  onPressed: () {
                    state.hideToolbar();
                    _protectSelection(selection);
                  },
                ),
              if (widget.maxLines != 1 && overlapsProtected)
                ContextMenuButtonItem(
                  label: '取消保护',
                  onPressed: () {
                    state.hideToolbar();
                    _unprotectSelection(selection);
                  },
                ),
              ...state.contextMenuButtonItems,
              if (_service.onlineEnabled)
                ContextMenuButtonItem(
                    label: '相关标签',
                    onPressed: () {
                      state.hideToolbar();
                      _loadRelated();
                    }),
            ]);
      },
      onTapOutside: (event) {
        _dismiss();
        if (_activeProtectedIndex != null) {
          setState(() => _activeProtectedIndex = null);
        }
        if (event.kind == PointerDeviceKind.mouse) _focus.unfocus();
      },
    );

    final showTranslatePill = widget.showInlineTranslatePill &&
        widget.enabled &&
        widget.maxLines != 1 &&
        (_hasChineseSegments || _translatingZhToEn);

    final activeProtectedIndex = _activeProtectedIndex;
    final activeProtectedRect = activeProtectedIndex == null
        ? null
        : _computeActiveProtectedBoxRect(
            activeProtectedIndex,
            baseFontSize: baseFontSize,
            extraLineHeight: metrics.extraHeight,
            runHeight: metrics.runHeight,
            textScaler: MediaQuery.textScalerOf(context),
          );
    final anchorRender = _anchor.currentContext?.findRenderObject();
    final anchorSize =
        anchorRender is RenderBox && anchorRender.hasSize
            ? anchorRender.size
            : Size.zero;

    return TapRegion(
      groupId: _tapGroup,
      enabled: _activeProtectedIndex != null,
      onTapOutside: (_) {
        if (_activeProtectedIndex != null && mounted) {
          setState(() => _activeProtectedIndex = null);
        }
      },
      child: SizedBox(
        key: _anchor,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _handleProtectedPointerDown,
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: {
              _ProtectedLongPressRecognizer: GestureRecognizerFactoryWithHandlers<
                  _ProtectedLongPressRecognizer>(
                () => _ProtectedLongPressRecognizer(
                  canTriggerAt: _canStartProtectedLongPressAt,
                  debugOwner: this,
                ),
                (_ProtectedLongPressRecognizer instance) {
                  instance
                    ..canTriggerAt = _canStartProtectedLongPressAt
                    ..onLongPressStart = _handleProtectedLongPressStart;
                },
              ),
            },
            child: Stack(
          children: [
            field,
            if (inlineActive)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: PromptInlineTranslationPainter(
                      repaint: _overlayRepaint,
                      anchorKey: _anchor,
                      controller: _displayController,
                      scrollController: _textScroll,
                      stateListenable: _translationState,
                      baseFontSize: baseFontSize,
                      extraLineHeight: metrics.extraHeight,
                      runHeight: metrics.runHeight,
                      subFontSize: subFontSize,
                      labelColor: labelColor,
                      textScaler: MediaQuery.textScalerOf(context),
                      fontFamily: subFontFamily,
                    ),
                  ),
                ),
              ),
            if (activeProtectedRect != null) ...[
              Positioned.fromRect(
                rect: activeProtectedRect,
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey('prompt-protected-border-box'),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: theme.colorScheme.primary,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: (activeProtectedRect.right - 16.0).clamp(
                  0.0,
                  math.max(0.0, anchorSize.width - 32.0),
                ),
                top: (activeProtectedRect.top - 14.0).clamp(
                  0.0,
                  math.max(0.0, anchorSize.height - 32.0),
                ),
                child: TextFieldTapRegion(
                  groupId: _tapGroup,
                  child: Semantics(
                    button: true,
                    label: '取消提示词保护',
                    child: SizedBox(
                      key: _removeButtonKey,
                      width: 32,
                      height: 32,
                      child: Center(
                        child: Material(
                          key: const ValueKey('prompt-protected-remove-button'),
                          color: theme.colorScheme.primary,
                          shape: const CircleBorder(),
                          elevation: 2,
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            canRequestFocus: false,
                            onTap: () =>
                                _removeProtectedAt(activeProtectedIndex!),
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: Icon(
                                Icons.close,
                                size: 13,
                                color: theme.colorScheme.onPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (showTranslatePill)
              Positioned(
                right: 4,
                bottom: 4,
                child: TextFieldTapRegion(
                  groupId: _tapGroup,
                  child: Semantics(
                    button: true,
                    label: '将框内中文片段翻译为英文',
                    child: Material(
                      color: Color.alphaBlend(
                        theme.colorScheme.primary.withValues(alpha: 0.10),
                        theme.colorScheme.surface,
                      ).withValues(alpha: 0.92),
                      shape: StadiumBorder(
                        side: BorderSide(
                          color: theme.colorScheme.outlineVariant
                              .withValues(alpha: 0.55),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _translatingZhToEn
                            ? null
                            : translateAllChineseSegments,
                        canRequestFocus: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_translatingZhToEn)
                                SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.6,
                                    color: theme.colorScheme.primary,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.translate,
                                  size: 13,
                                  color: theme.colorScheme.primary,
                                ),
                              const SizedBox(width: 4),
                              Text(
                                _translatingZhToEn ? '翻译中…' : '中→英',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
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
  }
}

class _ProtectedLongPressRecognizer extends LongPressGestureRecognizer {
  _ProtectedLongPressRecognizer({
    required this.canTriggerAt,
    super.debugOwner,
  }) : super(duration: kLongPressTimeout - const Duration(milliseconds: 40));

  bool Function(Offset globalPosition) canTriggerAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != 0 &&
        (event.buttons & kPrimaryButton) == 0) {
      return false;
    }
    if (!canTriggerAt(event.position)) {
      return false;
    }
    return super.isPointerAllowed(event);
  }
}

class _TrackedZhSegment {
  _TrackedZhSegment({
    required this.start,
    required this.end,
    required this.rawText,
    this.chineseCommaOffset,
  });

  int start;
  int end;
  final String rawText;
  int? chineseCommaOffset;
}
