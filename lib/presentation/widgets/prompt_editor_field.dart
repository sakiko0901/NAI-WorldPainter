import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/core/services/prompt_inline_translation_service.dart';
import 'package:nai_huishi/core/utils/prompt_zh_to_en_edit.dart';
import 'package:nai_huishi/presentation/navigation/studio_page_route.dart';
import 'package:nai_huishi/presentation/widgets/prompt_footer.dart';
import 'package:nai_huishi/presentation/widgets/prompt_tag_field.dart';

/// Shared prompt editing surface for text-to-image and local repainting.
class PromptEditorField extends StatefulWidget {
  const PromptEditorField({
    super.key,
    this.fieldKey,
    required this.controller,
    this.focusNode,
    required this.hintText,
    required this.onChanged,
    required this.textColor,
    required this.editorTitle,
    required this.onExpandedSubmit,
    this.enabled = true,
    this.showFooter = false,
    this.transparentBackground = false,
    this.onTransparentBackgroundChanged,
    this.numericEmphasisEnabled = true,
    this.showExpandButton = true,
    this.protectionScopeKey,
    this.translationService,
  });

  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String> onChanged;
  final Color textColor;
  final String editorTitle;
  final Future<void> Function(String value) onExpandedSubmit;
  final bool enabled;
  final bool showFooter;
  final bool transparentBackground;
  final ValueChanged<bool>? onTransparentBackgroundChanged;
  final bool numericEmphasisEnabled;
  final bool showExpandButton;
  final String? protectionScopeKey;
  final PromptInlineTranslationService? translationService;

  @override
  State<PromptEditorField> createState() => _PromptEditorFieldState();

  static Future<void> openExpandedEditor({
    required BuildContext context,
    required String title,
    required String initialValue,
    bool numericEmphasisEnabled = true,
    String? protectionScopeKey,
    PromptInlineTranslationService? translationService,
    required Future<void> Function(String value) onSubmitted,
  }) {
    // Dismiss any active input focus so opening full-screen edit does not pop the keyboard.
    FocusManager.instance.primaryFocus?.unfocus();
    return Navigator.of(context).push<void>(
      studioPageRoute<void>(
        context: context,
        name: '/expanded-prompt-editor',
        builder: (_) => _ExpandedPromptEditorPage(
          title: title,
          initialValue: initialValue,
          numericEmphasisEnabled: numericEmphasisEnabled,
          protectionScopeKey: protectionScopeKey,
          translationService: translationService,
          onSubmitted: onSubmitted,
        ),
      ),
    );
  }
}

class _PromptEditorFieldState extends State<PromptEditorField> {
  final _tagFieldKey = GlobalKey<PromptTagFieldState>();
  late final ValueNotifier<PromptZhToEnStatus> _zhToEnStatus;

  @override
  void initState() {
    super.initState();
    _zhToEnStatus = ValueNotifier<PromptZhToEnStatus>(
      PromptZhToEnStatus(
        hasChinese: widget.enabled &&
            parseAllChineseSegments(widget.controller.text).isNotEmpty,
        translating: false,
      ),
    );
  }

  @override
  void dispose() {
    _zhToEnStatus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          children: [
            PromptTagField(
              key: _tagFieldKey,
              fieldKey: widget.fieldKey,
              numericEmphasisEnabled: widget.numericEmphasisEnabled,
              enabled: widget.enabled,
              controller: widget.controller,
              focusNode: widget.focusNode,
              protectionScopeKey: widget.protectionScopeKey,
              translationService: widget.translationService,
              showInlineTranslatePill: !widget.showFooter,
              zhToEnStatus: widget.showFooter ? _zhToEnStatus : null,
              minLines: 6,
              maxLines: 14,
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: widget.textColor,
              ),
              decoration: InputDecoration(
                hintText: widget.hintText,
                hintStyle: TextStyle(
                  color: Theme.of(context)
                      .colorScheme
                      .onSurfaceVariant
                      .withValues(alpha: 0.55),
                ),
                fillColor: Colors.transparent,
                border: InputBorder.none,
                focusedBorder: InputBorder.none,
                enabledBorder: InputBorder.none,
                contentPadding:
                    EdgeInsets.only(right: widget.showExpandButton ? 48 : 0),
              ),
              onChanged: widget.onChanged,
            ),
            if (widget.showExpandButton)
              Positioned(
                top: 0,
                right: -4,
                child: IconButton(
                  onPressed: !widget.enabled
                      ? null
                      : () => PromptEditorField.openExpandedEditor(
                            context: context,
                            title: widget.editorTitle,
                            initialValue: widget.controller.text,
                            numericEmphasisEnabled:
                                widget.numericEmphasisEnabled,
                            protectionScopeKey: widget.protectionScopeKey,
                            translationService: widget.translationService,
                            onSubmitted: widget.onExpandedSubmit,
                          ),
                  tooltip: '放大编辑',
                  visualDensity: VisualDensity.standard,
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 48, minHeight: 48),
                  icon: Icon(
                    CupertinoIcons.arrow_up_left_arrow_down_right,
                    size: 15,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurfaceVariant
                        .withValues(alpha: 0.45),
                  ),
                ),
              ),
          ],
        ),
        if (widget.showFooter)
          ValueListenableBuilder<PromptZhToEnStatus>(
            valueListenable: _zhToEnStatus,
            builder: (context, status, _) => PromptFooter(
              transparentBackground: widget.transparentBackground,
              onTransparentBackgroundChanged: widget.enabled
                  ? widget.onTransparentBackgroundChanged
                  : null,
              hasChineseSegments: status.hasChinese,
              translatingZhToEn: status.translating,
              onTranslateZhToEn: widget.enabled
                  ? () => _tagFieldKey.currentState
                      ?.translateAllChineseSegments(showEmptyToast: true)
                  : null,
            ),
          ),
      ],
    );
  }
}

class _ExpandedPromptEditorPage extends StatefulWidget {
  const _ExpandedPromptEditorPage({
    required this.title,
    required this.initialValue,
    required this.numericEmphasisEnabled,
    this.protectionScopeKey,
    this.translationService,
    required this.onSubmitted,
  });

  final String title;
  final String initialValue;
  final bool numericEmphasisEnabled;
  final String? protectionScopeKey;
  final PromptInlineTranslationService? translationService;
  final Future<void> Function(String value) onSubmitted;

  @override
  State<_ExpandedPromptEditorPage> createState() =>
      _ExpandedPromptEditorPageState();
}

class _ExpandedPromptEditorPageState extends State<_ExpandedPromptEditorPage> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _focusNode = FocusNode();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _close() {
    _focusNode.unfocus();
    Navigator.of(context).pop();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    _focusNode.unfocus();
    try {
      await widget.onSubmitted(_controller.text);
      if (!mounted) return;
      Navigator.of(context).pop();
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      key: const ValueKey('expanded-prompt-editor-page'),
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        scrolledUnderElevation: 0,
        leading: IconButton(
          tooltip: '关闭',
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: _close,
        ),
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: _submitting ? null : _submit,
              child: const Text(
                '完成',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: 0.45),
            ),
            Expanded(
              child: PromptTagField(
                controller: _controller,
                focusNode: _focusNode,
                numericEmphasisEnabled: widget.numericEmphasisEnabled,
                protectionScopeKey: widget.protectionScopeKey,
                translationService: widget.translationService,
                autofocus: false,
                minLines: null,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.6,
                  color: colors.onSurface,
                ),
                decoration: InputDecoration(
                  hintText: '请输入提示词...',
                  hintStyle: TextStyle(
                    color: colors.onSurfaceVariant.withValues(alpha: 0.55),
                  ),
                  alignLabelWithHint: true,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  fillColor: Colors.transparent,
                  contentPadding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
