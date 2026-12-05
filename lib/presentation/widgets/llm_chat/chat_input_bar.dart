import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/core/services/app_update_install_guard.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';
import 'package:nai_huishi/presentation/widgets/studio_popup_menu.dart';
import 'chat_model_menu.dart';

class ChatInputBar extends StatefulWidget {
  final bool isSending;
  final VoidCallback? onStop;
  final void Function(String text,
      {String? imageBase64,
      List<String> imageBase64s,
      String? textAttachment}) onSend;
  final TextEditingController? controller;
  final bool includeKeyboardInset;
  final VoidCallback? onOpenStylePresets;
  final double? maxHeight;
  final AppUpdateInstallGuard? updateGuard;
  final String modelName;
  final String? thinkingLabel;
  final ChatModelMenuAnchor? modelMenuAnchor;
  final Future<void> Function()? onSelectModel;

  const ChatInputBar({
    super.key,
    required this.isSending,
    this.onStop,
    required this.onSend,
    this.controller,
    this.includeKeyboardInset = true,
    this.onOpenStylePresets,
    this.maxHeight,
    this.updateGuard,
    this.modelName = '',
    this.thinkingLabel,
    this.modelMenuAnchor,
    this.onSelectModel,
  });

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar>
    with SingleTickerProviderStateMixin {
  static const _composerDuration = Duration(milliseconds: 240);
  static const _inputStyle = TextStyle(fontSize: 14, height: 1.5);
  static const _textPadding = EdgeInsets.symmetric(vertical: 13.5);

  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  late final AnimationController _attachmentAnimation;
  late final CurvedAnimation _attachmentCurve;
  bool _ownsController = false;
  bool _hasText = false;
  bool _attachmentMenuOpen = false;
  final List<String> _pendingImages = [];
  final List<String> _pendingPaths = [];
  final List<String> _imagePurposes = [];
  bool _pickingImages = false;
  bool _selectingModel = false;
  String? _pendingTextAttachment;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? TextEditingController();
    widget.updateGuard?.registerUnsaved(this, _updateWarning);
    _ownsController = widget.controller == null;
    _hasText = _controller.text.trim().isNotEmpty;
    _controller.addListener(_onTextChanged);
    _focusNode.addListener(_onFocusChanged);
    _attachmentAnimation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 200),
    );
    _attachmentCurve = CurvedAnimation(
      parent: _attachmentAnimation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
  }

  @override
  void didUpdateWidget(covariant ChatInputBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.updateGuard != widget.updateGuard) {
      oldWidget.updateGuard?.unregisterUnsaved(this);
      widget.updateGuard?.registerUnsaved(this, _updateWarning);
    }
    if (widget.isSending && !oldWidget.isSending) {
      _setAttachmentMenu(false);
    }
  }

  void _onFocusChanged() => setState(() {});

  String? _updateWarning() => _controller.text.trim().isNotEmpty ||
          _pendingImages.isNotEmpty ||
          _pendingTextAttachment != null
      ? 'AI 助手还有未发送的文字或附件，请先保存或发送'
      : null;

  void _setAttachmentMenu(bool open) {
    if (_attachmentMenuOpen == open) return;
    setState(() => _attachmentMenuOpen = open);
    if (MediaQuery.disableAnimationsOf(context)) {
      _attachmentAnimation.value = open ? 1 : 0;
    } else if (open) {
      _attachmentAnimation.forward();
    } else {
      _attachmentAnimation.reverse();
    }
  }

  void _chooseAttachment(VoidCallback action) {
    _setAttachmentMenu(false);
    action();
  }

  void _onTextChanged() {
    final has = _controller.text.trim().isNotEmpty;
    if (has != _hasText) {
      setState(() => _hasText = has);
    }
  }

  @override
  void dispose() {
    widget.updateGuard?.unregisterUnsaved(this);
    _controller.removeListener(_onTextChanged);
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _attachmentCurve.dispose();
    _attachmentAnimation.dispose();
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickImage() async {
    if (_pickingImages || widget.isSending) return;
    final remaining = 10 - _pendingImages.length;
    if (remaining <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('每条消息最多 10 张图片')));
      return;
    }
    setState(() => _pickingImages = true);
    try {
      final picked = await ImagePicker()
          .pickMultiImage(imageQuality: 85, maxWidth: 1920, maxHeight: 1920);
      final images = <String>[];
      final paths = <String>[];
      for (final item in picked.take(remaining)) {
        images.add(base64Encode(await File(item.path).readAsBytes()));
        paths.add(item.path);
      }
      if (!mounted) return;
      setState(() {
        _pendingImages.addAll(images);
        _pendingPaths.addAll(paths);
        _imagePurposes.addAll(List.filled(paths.length, '综合参考'));
      });
      if (picked.length > remaining) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('每条消息最多 10 张，已保留前 10 张')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('读取照片失败，请重新选择')));
      }
    } finally {
      if (mounted) setState(() => _pickingImages = false);
    }
  }

  Future<void> _pickTextFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['txt', 'md', 'markdown', 'json'],
      withData: false,
    );
    final path = result?.files.single.path;
    if (path == null) return;
    final file = File(path);
    if (await file.length() > 200 * 1024) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('文本文件不能超过 200 KB。')),
        );
      }
      return;
    }
    try {
      final content = await file.readAsString();
      if (content.trim().isEmpty) throw const FormatException();
      if (!mounted) return;
      setState(() =>
          _pendingTextAttachment = '文件：${result!.files.single.name}\n$content');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('仅支持 UTF-8 编码的文本文件。')),
        );
      }
    }
  }

  void _removeTextFile() => setState(() => _pendingTextAttachment = null);

  Future<void> _selectModel() async {
    if (_selectingModel || widget.isSending || widget.onSelectModel == null) {
      return;
    }
    final restoreFocus = _focusNode.hasFocus;
    _setAttachmentMenu(false);
    setState(() => _selectingModel = true);
    if (widget.modelMenuAnchor == null) _focusNode.unfocus();
    try {
      await widget.onSelectModel!();
    } finally {
      if (mounted) {
        setState(() => _selectingModel = false);
        if (restoreFocus) _focusNode.requestFocus();
      }
    }
  }

  void _submit() {
    final text = _controller.text.trim();
    if ((text.isEmpty &&
            _pendingImages.isEmpty &&
            _pendingTextAttachment == null) ||
        (widget.isSending || _pickingImages)) {
      return;
    }
    HapticFeedback.lightImpact();
    _setAttachmentMenu(false);
    final purposes = _imagePurposes.isEmpty
        ? ''
        : '\n\n参考图用途：\n${List.generate(_imagePurposes.length, (i) => '图片 ${i + 1}：${_imagePurposes[i]}').join('\n')}';
    widget.onSend(
      '$text$purposes'.trim(),
      imageBase64s: List.of(_pendingImages),
      textAttachment: _pendingTextAttachment,
    );
    _controller.clear();
    setState(() {
      _pendingImages.clear();
      _pendingPaths.clear();
      _imagePurposes.clear();
      _pendingTextAttachment = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final expanded = _focusNode.hasFocus ||
        _hasText ||
        _selectingModel ||
        _pendingImages.isNotEmpty ||
        _pendingTextAttachment != null;
    final keyboardInset = widget.includeKeyboardInset
        ? MediaQuery.viewInsetsOf(context).bottom
        : 0.0;
    final lineHeight =
        MediaQuery.textScalerOf(context).scale(_inputStyle.fontSize!) *
            _inputStyle.height!;

    final add = Positioned(left: 0, bottom: 0, child: _buildAddButton());
    final send = Positioned(right: 0, bottom: 0, child: _buildSendButton());
    final model = widget.onSelectModel == null
        ? null
        : _buildModelButton(expanded: expanded);
    final input = _animateContentSize(_buildTextField(expanded: expanded));
    final previews = _buildPendingPreviews();
    return ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: widget.maxHeight ?? double.infinity),
      child: Padding(
        padding: EdgeInsets.only(top: 8, bottom: 12 + keyboardInset),
        child: TextFieldTapRegion(
          child: TapRegion(
            onTapOutside: (_) => _setAttachmentMenu(false),
            child: LayoutBuilder(builder: (context, available) {
              final menu = ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: (available.maxHeight - 116).clamp(0, 160)),
                child: SingleChildScrollView(
                    child: _buildAttachmentMenu(
                        compact: available.maxHeight < 240)),
              );
              return TweenAnimationBuilder<double>(
                tween: Tween(end: expanded ? 1.0 : 0.0),
                duration: reduceMotion ? Duration.zero : _composerDuration,
                curve: Curves.easeInOutCubic,
                child: input,
                builder: (context, progress, field) {
                  final inset = 24 - 12 * progress;
                  // Widen the text row once it has cleared the attachment and send icons.
                  final textWidth =
                      const Interval(.28, 1, curve: Curves.easeInOut)
                          .transform(progress);
                  final modelOpacity =
                      const Interval(.45, 1).transform(progress);
                  final editor = Stack(children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(48 - 36 * textWidth,
                          4 * progress, 52 - 40 * textWidth, 48 * progress),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minWidth: double.infinity,
                          minHeight: _textPadding.vertical +
                              lineHeight * (1 + progress),
                        ),
                        child: field,
                      ),
                    ),
                    add,
                    if (model != null && modelOpacity > 0)
                      Positioned(
                        left: 52,
                        right: 52,
                        bottom: 0,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Opacity(opacity: modelOpacity, child: model),
                        ),
                      ),
                    send,
                  ]);
                  return Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      menu,
                      Flexible(
                        child: _buildComposerSurface(
                            previews: previews, editor: editor),
                      ),
                    ]),
                  );
                },
              );
            }),
          ),
        ),
      ),
    );
  }

  Widget _buildTextField({required bool expanded}) {
    final colors = Theme.of(context).colorScheme;
    return TextField(
      key: const ValueKey('chat-composer-input'),
      controller: _controller,
      focusNode: _focusNode,
      onTap: () => _setAttachmentMenu(false),
      onTapOutside: (_) => _focusNode.unfocus(),
      minLines: 1,
      maxLines: expanded ? 5 : 1,
      textAlignVertical: TextAlignVertical.top,
      textInputAction: TextInputAction.newline,
      style: _inputStyle.copyWith(color: colors.onSurface),
      decoration: InputDecoration(
        isDense: true,
        hintText: '描述你想画的画面...',
        hintStyle: TextStyle(
          color: colors.onSurfaceVariant.withValues(alpha: .5),
          fontSize: _inputStyle.fontSize,
        ),
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
        contentPadding: _textPadding,
      ),
    );
  }

  Widget _buildComposerSurface(
      {required Widget previews, required Widget editor}) {
    final theme = Theme.of(context);
    final glass = FrostedTheme.of(context);
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final frosted = FrostedSurface(
      key: const ValueKey('chat-composer-surface'),
      radius: isCoffeePaper ? 26 : 28,
      blur: isCoffeePaper ? 0 : 16,
      color: isCoffeePaper
          ? theme.colorScheme.surface
          : (glass.blurEnabled ? glass.surface : theme.colorScheme.surface),
      padding: EdgeInsets.all(isCoffeePaper ? 5 : 4),
      child: LayoutBuilder(builder: (context, composer) {
        return Column(mainAxisSize: MainAxisSize.min, children: [
          ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: (composer.maxHeight - 100).clamp(0, 160)),
            child: previews,
          ),
          Flexible(child: editor),
        ]);
      }),
    );
    final surface = isCoffeePaper
        ? DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x0D141413),
                  blurRadius: 20,
                  offset: Offset(0, 6),
                ),
                BoxShadow(
                  color: Color(0x07141413),
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
            child: frosted,
          )
        : frosted;
    final anchor = widget.modelMenuAnchor;
    return anchor == null
        ? surface
        : CompositedTransformTarget(
            key: anchor.key, link: anchor.link, child: surface);
  }

  Widget _buildPendingPreviews() {
    return _animateContentSize(
      _pendingPaths.isEmpty && _pendingTextAttachment == null
          ? const SizedBox.shrink()
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (_pendingPaths.isNotEmpty) _buildImagePreview(),
                if (_pendingTextAttachment != null) _buildTextFilePreview(),
              ]),
            ),
    );
  }

  Widget _buildModelButton({required bool expanded}) {
    final theme = Theme.of(context);
    final isCoffeePaper =
        FrostedTheme.of(context).appearanceMode == AppearanceMode.coffeePaper;
    final label = widget.modelName.isEmpty ? '选择模型' : widget.modelName;
    final button = Tooltip(
      message: '主模型：$label',
      child: TextButton(
        key: const ValueKey('chat-composer-model'),
        onPressed: widget.isSending || _selectingModel ? null : _selectModel,
        style: TextButton.styleFrom(
          foregroundColor: theme.colorScheme.onSurface,
          backgroundColor:
              isCoffeePaper ? theme.colorScheme.surfaceContainerHigh : null,
          minimumSize: Size(0, isCoffeePaper ? 36 : 48),
          padding: EdgeInsets.symmetric(
            horizontal: isCoffeePaper ? 12 : 8,
            vertical: isCoffeePaper ? 6 : 0,
          ),
          shape: isCoffeePaper
              ? RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                )
              : null,
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          isCoffeePaper ? FontWeight.w500 : FontWeight.w600))),
          const SizedBox(width: 4),
          if (widget.thinkingLabel case final String level) ...[
            Text(level,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.primary)),
            const SizedBox(width: 4),
          ],
          const Icon(CupertinoIcons.chevron_down, size: 12),
        ]),
      ),
    );
    return IgnorePointer(
      ignoring: !expanded,
      child: ExcludeFocus(
        excluding: !expanded,
        child: ExcludeSemantics(excluding: !expanded, child: button),
      ),
    );
  }

  Widget _animateContentSize(Widget child) {
    // Zero-duration AnimatedSize can invalidate its own layout on a resize.
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return AnimatedSize(
      duration: _composerDuration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topLeft,
      child: child,
    );
  }

  Widget _buildAddButton() {
    final theme = Theme.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return IconButton(
      onPressed: widget.isSending
          ? null
          : () => _setAttachmentMenu(!_attachmentMenuOpen),
      tooltip: _attachmentMenuOpen ? '收起添加菜单' : '添加附件',
      icon: AnimatedRotation(
        turns: _attachmentMenuOpen ? 0.125 : 0,
        duration:
            reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: Icon(
          CupertinoIcons.plus,
          size: 23,
          color: widget.isSending
              ? theme.disabledColor
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    );
  }

  Widget _buildSendButton() {
    final theme = Theme.of(context);
    final glass = FrostedTheme.of(context);
    final canSend = (_hasText ||
            _pendingImages.isNotEmpty ||
            _pendingTextAttachment != null) &&
        !widget.isSending &&
        !_pickingImages;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final sendBg = isCoffeePaper ? theme.colorScheme.primary : glass.selection;
    final sendFg =
        isCoffeePaper ? theme.colorScheme.onPrimary : glass.onSelection;
    final circle = AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      width: isCoffeePaper ? 40 : 48,
      height: isCoffeePaper ? 40 : 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: canSend
            ? LinearGradient(
                colors: [sendBg, sendBg],
              )
            : isCoffeePaper
                ? LinearGradient(
                    colors: [
                      theme.colorScheme.primaryContainer,
                      theme.colorScheme.primaryContainer,
                    ],
                  )
                : LinearGradient(
                    colors: [
                      theme.colorScheme.onSurface.withValues(alpha: 0.14),
                      theme.colorScheme.onSurface.withValues(alpha: 0.08),
                    ],
                  ),
        boxShadow: canSend
            ? [
                BoxShadow(
                  color: theme.colorScheme.primary
                      .withValues(alpha: isCoffeePaper ? 0.18 : 0.12),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Semantics(
        label: widget.isSending ? '停止回复' : '发送消息',
        button: true,
        enabled: canSend || widget.onStop != null,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: widget.isSending
                ? widget.onStop
                : canSend
                    ? _submit
                    : null,
            child: Center(
              child: widget.isSending
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: Icon(
                        Icons.stop_rounded,
                        size: 20,
                        color: theme.colorScheme.onSurface,
                      ),
                    )
                  : Icon(
                      CupertinoIcons.arrow_up,
                      size: isCoffeePaper ? 18 : 20,
                      color: canSend
                          ? sendFg
                          : theme.colorScheme.onSurfaceVariant
                              .withValues(alpha: isCoffeePaper ? 0.65 : 1),
                    ),
            ),
          ),
        ),
      ),
    );
    if (!isCoffeePaper) return circle;
    return SizedBox(width: 48, height: 48, child: Center(child: circle));
  }

  Widget _buildAttachmentMenu({bool compact = false}) {
    return SizeTransition(
      sizeFactor: _attachmentCurve,
      axisAlignment: 1,
      child: FadeTransition(
        opacity: _attachmentCurve,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.12),
            end: Offset.zero,
          ).animate(_attachmentCurve),
          child: IgnorePointer(
            ignoring: !_attachmentMenuOpen || widget.isSending,
            child: ExcludeSemantics(
              excluding: !_attachmentMenuOpen,
              child: Padding(
                padding: EdgeInsets.only(bottom: compact ? 6 : 10),
                child: FrostedSurface(
                  radius: 22,
                  padding: EdgeInsets.all(compact ? 4 : 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildAttachmentAction(
                        compact: compact,
                        icon: CupertinoIcons.photo,
                        label: '添加照片',
                        onTap: _pickImage,
                      ),
                      _buildAttachmentAction(
                        compact: compact,
                        icon: CupertinoIcons.doc_text,
                        label: '添加文档',
                        onTap: _pickTextFile,
                      ),
                      _buildAttachmentAction(
                        compact: compact,
                        icon: CupertinoIcons.square_grid_2x2,
                        label: '画风收藏',
                        onTap: widget.onOpenStylePresets,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAttachmentAction({
    bool compact = false,
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    final color =
        onTap == null ? theme.disabledColor : theme.colorScheme.onSurface;
    return Expanded(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        child: InkWell(
          onTap: onTap == null ? null : () => _chooseAttachment(onTap),
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding:
                EdgeInsets.symmetric(horizontal: 4, vertical: compact ? 4 : 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: compact ? 18 : 24, color: color),
                SizedBox(height: compact ? 3 : 9),
                Text(label,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextFilePreview() {
    final title =
        _pendingTextAttachment!.split('\n').first.replaceFirst('文件：', '');
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Chip(
        avatar: const Icon(CupertinoIcons.doc_text, size: 16),
        label: Text(title, overflow: TextOverflow.ellipsis),
        onDeleted: _removeTextFile,
      ),
    );
  }

  Widget _buildImagePreview() => SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _pendingPaths.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) => SizedBox(
            width: 100,
            child: Column(children: [
              Stack(children: [
                ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.file(File(_pendingPaths[index]),
                        width: 100,
                        height: 80,
                        fit: BoxFit.cover,
                        cacheWidth: 300)),
                Positioned(
                    top: 0,
                    right: 0,
                    child: IconButton.filledTonal(
                        tooltip: '移除图片 ${index + 1}',
                        iconSize: 16,
                        constraints: const BoxConstraints.tightFor(
                            width: 32, height: 32),
                        onPressed: () => setState(() {
                              _pendingImages.removeAt(index);
                              _pendingPaths.removeAt(index);
                              _imagePurposes.removeAt(index);
                            }),
                        icon: const Icon(Icons.close))),
              ]),
              StudioPopupMenuButton<String>(
                tooltip: '图片 ${index + 1} 的参考用途',
                borderRadius: BorderRadius.circular(8),
                onSelected: (value) =>
                    setState(() => _imagePurposes[index] = value),
                itemBuilder: (_) => [
                  for (final label in ['综合参考', '角色外观', '画风', '构图', '服饰', '配色'])
                    StudioPopupMenuItem(
                      value: label,
                      selected: label == _imagePurposes[index],
                      child: Text(label),
                    ),
                ],
                child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text('${index + 1} · ${_imagePurposes[index]} ▾',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12))),
              ),
            ])),
      ));
}
