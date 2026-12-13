import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/core/services/prompt_inline_translation_service.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/pages/theme_appearance_page.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/emphasis_controller.dart';
import 'package:nai_huishi/presentation/widgets/floating_toast.dart';

/// Unified Tools settings page combining prompt editor controls, online
/// translation options, and theme/appearance customization.
class StudioSettingsPage extends StatefulWidget {
  final AppearanceMode appearanceMode;
  final ValueChanged<AppearanceMode> onAppearanceChanged;
  final bool frostedGlassEnabled;
  final ValueChanged<bool>? onFrostedGlassChanged;

  const StudioSettingsPage({
    super.key,
    required this.appearanceMode,
    required this.onAppearanceChanged,
    this.frostedGlassEnabled = true,
    this.onFrostedGlassChanged,
  });

  @override
  State<StudioSettingsPage> createState() => _StudioSettingsPageState();
}

class _StudioSettingsPageState extends State<StudioSettingsPage> {
  final _translation = PromptInlineTranslationService.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_translation.initialize());
  }

  Future<void> _save(Future<void> action) async {
    try {
      await action;
    } catch (_) {
      if (mounted) showFloatingToast(context, '设置保存失败，请重试');
    }
    if (mounted) setState(() {});
  }

  Widget _sectionHeading(BuildContext context, String title) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        title,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _sectionCard(BuildContext context, Widget child) {
    final glass = FrostedTheme.of(context);
    return Material(
      color: glass.panel,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: glass.appearanceMode == AppearanceMode.coffeePaper
            ? BorderSide(color: glass.border)
            : BorderSide.none,
      ),
      child: child,
    );
  }

  Widget _divider(ColorScheme colors) => Divider(
        height: 1,
        indent: 16,
        endIndent: 16,
        color: colors.outlineVariant.withValues(alpha: 0.45),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final generationVm =
        sl.isRegistered<GenerationViewModel>() ? sl<GenerationViewModel>() : null;
    final listenables = <Listenable>[
      _translation,
      EmphasisController.enabled,
      if (generationVm != null) generationVm,
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('设置'),
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _sectionHeading(context, '提示词编辑'),
          ListenableBuilder(
            listenable: Listenable.merge(listenables),
            builder: (context, _) {
              final inlineEnabled = _translation.enabled;
              final autoZhToEn = _translation.autoZhToEnEnabled;
              final highlighted = EmphasisController.enabled.value;
              final spacing = _translation.lineSpacing;
              final isDefaultSpacing =
                  (spacing - PromptInlineTranslationService.defaultLineSpacing)
                          .abs() <=
                      0.01;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _sectionCard(
                    context,
                    Column(
                      children: [
                        SwitchListTile.adaptive(
                          key: const ValueKey(
                            'settings-inline-translation-switch',
                          ),
                          title: const Text('行间译文'),
                          subtitle: const Text(
                            '在英文提示词下方显示小字中文对照，不改动原始提示词',
                          ),
                          value: inlineEnabled,
                          onChanged: (v) =>
                              _save(_translation.update(enabled: v)),
                        ),
                        _divider(colors),
                        SwitchListTile.adaptive(
                          key: const ValueKey('settings-auto-zh-to-en-switch'),
                          title: const Text('中译英'),
                          subtitle: const Text(
                            '输入逗号或换行时自动转换中文片段，也支持右下角一键转换',
                          ),
                          value: autoZhToEn,
                          onChanged: (v) =>
                              _save(_translation.update(autoZhToEnEnabled: v)),
                        ),
                        _divider(colors),
                        SwitchListTile.adaptive(
                          key: const ValueKey(
                            'settings-emphasis-highlight-switch',
                          ),
                          title: const Text('强调高亮'),
                          subtitle: const Text(
                            '按 NAI 权重语法用橙/蓝色底色标出增减权片段',
                          ),
                          value: highlighted,
                          onChanged: (v) {
                            EmphasisController.enabled.value = v;
                            _save(
                              _translation.update(emphasisHighlightEnabled: v),
                            );
                          },
                        ),
                        if (generationVm != null) ...[
                          _divider(colors),
                          SwitchListTile.adaptive(
                            key: const ValueKey(
                              'settings-transparent-background-switch',
                            ),
                            title: const Text('透明背景'),
                            subtitle: const Text('生成时自动附带透明背景请求'),
                            value: generationVm.transparentBackground,
                            onChanged: (v) =>
                                generationVm.updateTransparentBackground(v),
                          ),
                        ],
                        _divider(colors),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '行间距',
                                      style: theme.textTheme.bodyLarge,
                                    ),
                                  ),
                                  if (!isDefaultSpacing)
                                    TextButton(
                                      key: const ValueKey(
                                        'settings-line-spacing-reset',
                                      ),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 32),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      onPressed: () => _save(
                                        _translation.update(
                                          lineSpacing:
                                              PromptInlineTranslationService
                                                  .defaultLineSpacing,
                                        ),
                                      ),
                                      child: const Text('恢复默认'),
                                    ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${spacing.toStringAsFixed(1)}×',
                                    style: TextStyle(
                                      color: colors.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '调节提示词编辑器的行距，开启行间译文时会自动预留中文译文空间',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 4,
                                  activeTickMarkColor: Colors.transparent,
                                  inactiveTickMarkColor: Colors.transparent,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 8,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 16,
                                  ),
                                ),
                                child: Slider(
                                  key: const ValueKey(
                                    'settings-line-spacing-slider',
                                  ),
                                  min: PromptInlineTranslationService
                                      .minLineSpacing,
                                  max: PromptInlineTranslationService
                                      .maxLineSpacing,
                                  divisions: 12,
                                  value: spacing.clamp(
                                    PromptInlineTranslationService
                                        .minLineSpacing,
                                    PromptInlineTranslationService
                                        .maxLineSpacing,
                                  ),
                                  onChanged: (v) => _save(
                                    _translation.update(lineSpacing: v),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              _LineSpacingPreview(
                                totalLineHeight: _translation
                                    .effectiveLineHeight(
                                  inlineActive: inlineEnabled,
                                ),
                                inlineEnabled: inlineEnabled,
                                emphasisHighlighted: highlighted,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _sectionHeading(context, '在线翻译'),
                  _sectionCard(
                    context,
                    Column(
                      children: [
                        SwitchListTile.adaptive(
                          key: const ValueKey(
                            'settings-online-translation-switch',
                          ),
                          title: const Text('在线翻译未收录短语与长句'),
                          subtitle: const Text(
                            '离线词库未命中的英文短语或自然语言句子，自动通过免费在线翻译补充并缓存',
                          ),
                          value: _translation.onlineEnabled,
                          onChanged: (v) =>
                              _save(_translation.update(onlineEnabled: v)),
                        ),
                        _divider(colors),
                        ListTile(
                          key: const ValueKey('settings-clear-online-cache-tile'),
                          title: const Text('清除在线译文缓存'),
                          subtitle: Text(
                            '已缓存 ${_translation.cachedOnlineCount} 条译文',
                          ),
                          trailing: TextButton(
                            onPressed: _translation.cachedOnlineCount == 0
                                ? null
                                : () async {
                                    await _translation.clearOnlineCache();
                                    if (context.mounted) {
                                      showFloatingToast(
                                        context,
                                        '已清除在线译文缓存',
                                      );
                                    }
                                  },
                            child: const Text('清除'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 20),
          _sectionHeading(context, '主题与外观'),
          ThemeAppearanceSection(
            appearanceMode: widget.appearanceMode,
            onAppearanceChanged: widget.onAppearanceChanged,
            frostedGlassEnabled: widget.frostedGlassEnabled,
            onFrostedGlassChanged: widget.onFrostedGlassChanged,
          ),
        ],
      ),
    );
  }
}

class _LineSpacingPreview extends StatelessWidget {
  const _LineSpacingPreview({
    required this.totalLineHeight,
    required this.inlineEnabled,
    required this.emphasisHighlighted,
  });

  final double totalLineHeight;
  final bool inlineEnabled;
  final bool emphasisHighlighted;

  static const _line1 = '1girl, blue_hair,';
  static const _line2 = 'white_dress, sunset';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glass = FrostedTheme.of(context);
    final colors = theme.colorScheme;
    final runHeight = math.min(1.35, totalLineHeight);
    final extraHeight = math.max(0.0, totalLineHeight - runHeight);
    const fontSize = 13.0;
    final subFontSize = (fontSize * 0.72).clamp(9.0, 10.5);
    final textScaler = MediaQuery.textScalerOf(context);
    final subColor = colors.onSurfaceVariant.withValues(
      alpha: theme.brightness == Brightness.dark ? 0.76 : 0.80,
    );
    final baseStyle = DefaultTextStyle.of(context).style.merge(
          TextStyle(
            fontSize: fontSize,
            height: runHeight,
            leadingDistribution: TextLeadingDistribution.even,
            color: colors.onSurface,
          ),
        );
    final strutStyle = StrutStyle(
      fontFamily: baseStyle.fontFamily,
      fontFamilyFallback: baseStyle.fontFamilyFallback,
      fontSize: fontSize,
      height: totalLineHeight,
      leading: 0,
      leadingDistribution: TextLeadingDistribution.even,
      forceStrutHeight: true,
    );
    final spans = emphasisHighlighted
        ? emphasisSpans('1.2::$_line1::\n$_line2')
        : null;
    final displayText = emphasisHighlighted
        ? '1.2::$_line1::\n$_line2'
        : '$_line1\n$_line2';

    return Container(
      key: const ValueKey('settings-line-spacing-preview'),
      padding: EdgeInsets.fromLTRB(
        12,
        10,
        12,
        inlineEnabled ? 10 + subFontSize + 4 : 10,
      ),
      decoration: BoxDecoration(
        color: glass.field,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: glass.border),
      ),
      child: CustomPaint(
        foregroundPainter: inlineEnabled
            ? _LineSpacingPreviewTranslationPainter(
                text: displayText,
                spans: spans,
                baseStyle: baseStyle,
                strutStyle: strutStyle,
                baseFontSize: fontSize,
                runHeight: runHeight,
                extraHeight: extraHeight,
                subFontSize: subFontSize,
                subColor: subColor,
                textScaler: textScaler,
              )
            : null,
        child: RichText(
          text: TextSpan(
            style: baseStyle,
            children: spans,
            text: spans == null ? displayText : null,
          ),
          strutStyle: strutStyle,
        ),
      ),
    );
  }
}

class _LineSpacingPreviewTranslationPainter extends CustomPainter {
  const _LineSpacingPreviewTranslationPainter({
    required this.text,
    required this.spans,
    required this.baseStyle,
    required this.strutStyle,
    required this.baseFontSize,
    required this.runHeight,
    required this.extraHeight,
    required this.subFontSize,
    required this.subColor,
    required this.textScaler,
  });

  final String text;
  final List<TextSpan>? spans;
  final TextStyle baseStyle;
  final StrutStyle strutStyle;
  final double baseFontSize;
  final double runHeight;
  final double extraHeight;
  final double subFontSize;
  final Color subColor;
  final TextScaler textScaler;

  @override
  void paint(Canvas canvas, Size size) {
    final painter = TextPainter(
      text: TextSpan(
        style: baseStyle,
        children: spans,
        text: spans == null ? text : null,
      ),
      strutStyle: strutStyle,
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout(maxWidth: size.width);

    final scaledBase = textScaler.scale(baseFontSize);
    final halfExtra = scaledBase * extraHeight / 2.0;
    final subStyle = TextStyle(
      fontFamily: baseStyle.fontFamily,
      fontFamilyFallback: baseStyle.fontFamilyFallback,
      fontSize: subFontSize,
      height: 1.15,
      fontWeight: FontWeight.w500,
      color: subColor,
    );

    const samples = [
      (token: '1girl', label: '单人女性'),
      (token: 'blue_hair', label: '蓝发'),
      (token: 'white_dress', label: '白色连衣裙'),
      (token: 'sunset', label: '夕阳'),
    ];

    final rowRightEdges = <int, double>{};
    for (final sample in samples) {
      final start = text.indexOf(sample.token);
      if (start < 0) continue;
      final boxes = painter.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: start + sample.token.length),
      );
      if (boxes.isEmpty) continue;
      final raw = boxes.first.toRect();
      final box = extraHeight > 0 && raw.height >= scaledBase * (runHeight + 0.35)
          ? Rect.fromLTRB(
              raw.left,
              raw.top,
              raw.right,
              math.max(raw.top + scaledBase, raw.bottom - halfExtra),
            )
          : raw;
      final rowKey = (box.top / 10).round();
      final x = math.max(box.left, rowRightEdges[rowKey] ?? 0.0);
      final availableWidth = size.width - x;
      if (availableWidth <= 12.0) continue;
      final subPainter = TextPainter(
        text: TextSpan(text: sample.label, style: subStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
        textScaler: textScaler,
      )..layout(maxWidth: availableWidth);
      subPainter.paint(canvas, Offset(x, box.bottom + 1.5));
      rowRightEdges[rowKey] = x + subPainter.width + 6.0;
      subPainter.dispose();
    }

    painter.dispose();
  }

  @override
  bool shouldRepaint(
    covariant _LineSpacingPreviewTranslationPainter oldDelegate,
  ) =>
      oldDelegate.text != text ||
      oldDelegate.extraHeight != extraHeight ||
      oldDelegate.runHeight != runHeight ||
      oldDelegate.subColor != subColor ||
      oldDelegate.textScaler != textScaler;
}
