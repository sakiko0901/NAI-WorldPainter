import 'package:flutter/material.dart';

class PromptFooter extends StatelessWidget {
  const PromptFooter({
    super.key,
    required this.transparentBackground,
    required this.onTransparentBackgroundChanged,
    this.hasChineseSegments = false,
    this.translatingZhToEn = false,
    this.onTranslateZhToEn,
  });

  final bool transparentBackground;
  final ValueChanged<bool>? onTransparentBackgroundChanged;
  final bool hasChineseSegments;
  final bool translatingZhToEn;
  final VoidCallback? onTranslateZhToEn;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final zhActive = hasChineseSegments || translatingZhToEn;
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Semantics(
              toggled: transparentBackground,
              child: TextButton.icon(
                key: const ValueKey('prompt-footer-transparent-background'),
                onPressed: onTransparentBackgroundChanged == null
                    ? null
                    : () =>
                        onTransparentBackgroundChanged!(!transparentBackground),
                style: TextButton.styleFrom(
                  foregroundColor: transparentBackground
                      ? colors.primary
                      : colors.onSurfaceVariant,
                ),
                icon: Icon(
                  transparentBackground
                      ? Icons.layers_outlined
                      : Icons.layers_clear_outlined,
                  size: 16,
                ),
                label: const Text('透明背景', style: TextStyle(fontSize: 12)),
              ),
            ),
          ),
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Semantics(
              button: true,
              label: '中译英',
              child: TextButton.icon(
                key: const ValueKey('prompt-footer-zh-to-en'),
                onPressed: translatingZhToEn ? null : onTranslateZhToEn,
                style: TextButton.styleFrom(
                  foregroundColor:
                      zhActive ? colors.primary : colors.onSurfaceVariant,
                ),
                icon: translatingZhToEn
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.8,
                          color: colors.primary,
                        ),
                      )
                    : const Icon(Icons.translate, size: 16),
                label: Text(
                  translatingZhToEn ? '翻译中…' : '中译英',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
