import 'package:nai_huishi/presentation/widgets/studio_entrance.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';

typedef GenerationResultAction = FutureOr<void> Function(GenerationTask task);

enum _ResultMoreAction { inpaint, director, upscale, enhance }

/// Shows the selected generation result and actions for that exact task.
/// Draft parameters are never used as metadata for an existing image.
class GenerationResultCard extends StatefulWidget {
  static const horizontalInset = 6.0;

  final GenerationTask? task;
  final List<GenerationTask> results;
  final String? error;
  final bool generating;
  final bool processing;
  final String? processingSourceTaskId;
  final String? processingLabel;
  final String? processingStatus;
  final ValueChanged<GenerationTask> onSelect;
  final VoidCallback? onPreview;
  final VoidCallback? onImport;
  final VoidCallback? onSave;
  final Widget? batchControl;
  final ValueChanged<Offset>? onImageSwipe;
  final GenerationResultAction? onInpaint;
  final GenerationResultAction? onUpscale;
  final GenerationResultAction? onEnhance;
  final GenerationResultAction? onDirector;

  /// Optional image-stage height selected by the parent page. When omitted,
  /// the stage grows with the available window height and remains capped.
  final double? workspaceHeight;

  /// V5 Full Effort 等级（High/Medium），为 null 时不显示切换按钮。
  final GenerationEffort? effort;
  final ValueChanged<GenerationEffort>? onEffortChanged;

  /// 删除当前工作区显示的图像（由页面给出确认弹窗）。
  final GenerationResultAction? onDelete;

  /// 官方流式预览帧或未落盘的成品字节。
  final Uint8List? streamPreviewBytes;
  final int? streamPreviewStep;
  final bool streamFinalImage;

  const GenerationResultCard({
    super.key,
    required this.task,
    this.results = const [],
    this.error,
    this.generating = false,
    this.processing = false,
    this.processingSourceTaskId,
    this.processingLabel,
    this.processingStatus,
    required this.onSelect,
    this.onPreview,
    this.onImport,
    this.onSave,
    this.batchControl,
    this.onImageSwipe,
    this.onInpaint,
    this.onUpscale,
    this.onEnhance,
    this.onDirector,
    this.onDelete,
    this.workspaceHeight,
    this.effort,
    this.onEffortChanged,
    this.streamPreviewBytes,
    this.streamPreviewStep,
    this.streamFinalImage = false,
  });

  @override
  State<GenerationResultCard> createState() => _GenerationResultCardState();
}

class _GenerationResultCardState extends State<GenerationResultCard> {
  late final TransformationController _imageController;
  double _imageScale = 1;
  Offset? _imageSwipeStart;
  Offset _imageSwipeDelta = Offset.zero;

  @override
  void initState() {
    super.initState();
    _imageController = TransformationController();
  }

  @override
  void didUpdateWidget(covariant GenerationResultCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_imageIdentity(oldWidget.task) != _imageIdentity(widget.task)) {
      _imageController.value = Matrix4.identity();
      _imageScale = 1;
    }
  }

  @override
  void dispose() {
    _imageController.dispose();
    super.dispose();
  }

  String? _imageIdentity(GenerationTask? task) {
    if (task == null) return null;
    return '${task.taskId}\u0000${task.imagePath ?? ''}\u0000${task.imageUrl ?? ''}';
  }

  void _handleInteractionUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount != 1) _imageSwipeStart = null;
    if (_imageSwipeStart case final start?) {
      _imageSwipeDelta = details.focalPoint - start;
    }
    final nextScale = _imageController.value.getMaxScaleOnAxis();
    if ((nextScale - _imageScale).abs() < 0.02) return;
    setState(() => _imageScale = nextScale);
  }

  double _resolvedWorkspaceHeight(BuildContext context) {
    final media = MediaQuery.of(context);
    final availableHeight = media.size.height - media.viewInsets.bottom;
    final textScaleExtra =
        ((media.textScaler.scale(14) - 14) * 5).clamp(0.0, 72.0);
    final requested =
        widget.workspaceHeight ?? availableHeight - 424 - textScaleExtra;
    final maxHeight = (availableHeight * 0.85).clamp(536.0, double.infinity);
    return requested
        .clamp(widget.task == null ? 220.0 : 160.0, maxHeight)
        .toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = widget.task;
    final workspaceHeight = _resolvedWorkspaceHeight(context);
    // 占位卡：任务存在但还没有本地/网络图片（pending/generating），
    // 有流式帧就实时显示，否则显示生成中占位。
    final isPlaceholder = current != null &&
        (current.imagePath == null || !File(current.imagePath!).existsSync()) &&
        (current.imageUrl == null || current.imageUrl!.trim().isEmpty);

    return FrostedSurface(
      radius: 16,
      // The same ambient background is shared with the prompt panels.
      blur: 0,
      padding: const EdgeInsets.fromLTRB(GenerationResultCard.horizontalInset,
          6, GenerationResultCard.horizontalInset, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StudioEntrance(
              role: StudioEntranceRole.heading,
              child: _buildHeader(context, theme, current)),
          if (widget.error != null && widget.error!.isNotEmpty) ...[
            const SizedBox(height: 8),
            _buildError(theme),
          ],
          if (widget.processing &&
              (widget.processingSourceTaskId == null ||
                  widget.processingSourceTaskId != current?.taskId)) ...[
            const SizedBox(height: 8),
            _buildProcessingNotice(context, theme),
          ],
          const SizedBox(height: 8),
          if (current == null)
            _buildEmptyState(theme, workspaceHeight)
          else if (isPlaceholder && widget.generating) ...[
            // 选中项是生成中的占位卡：显示流式帧/转圈，
            // 缩略图条保留，用户可随时切回旧图。
            if (widget.streamFinalImage)
              _buildImageViewport(context, theme, current, workspaceHeight,
                  isPlaceholder: true)
            else if (widget.streamPreviewBytes != null)
              _buildStreamPreview(context, theme, workspaceHeight)
            else
              _buildEmptyState(theme, workspaceHeight, generating: true),
            if (widget.results.length > 1) ...[
              const SizedBox(height: 6),
              _buildThumbnails(context, theme, current),
            ],
          ] else ...[
            _buildImageViewport(
              context,
              theme,
              current,
              workspaceHeight,
              isPlaceholder: isPlaceholder,
            ),
            const SizedBox(height: 4),
            StudioEntrance(
                role: StudioEntranceRole.detail,
                child: _buildImageMetadata(context, theme, current)),
            if (widget.results.length > 1) ...[
              const SizedBox(height: 6),
              _buildThumbnails(context, theme, current),
            ],
            const SizedBox(height: 8),
          ],
          if (widget.batchControl != null) widget.batchControl!,
          if (current != null && !(isPlaceholder && widget.generating))
            StudioEntrance(
                role: StudioEntranceRole.action,
                child: _buildActions(context, current)),
        ],
      ),
    );
  }

  Widget _buildProcessingNotice(BuildContext context, ThemeData theme) {
    final status = widget.processingStatus?.trim();
    final label = widget.processingLabel?.trim();
    return Semantics(
      key: const ValueKey('result-processing-global-status'),
      liveRegion: true,
      label: [
        if (label != null && label.isNotEmpty) label,
        if (status != null && status.isNotEmpty) status,
      ].join('，'),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 15,
              child: RepaintBoundary(
                child: CircularProgressIndicator(
                  key: const ValueKey('result-processing-indicator'),
                  strokeWidth: 1.8,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                [
                  if (label != null && label.isNotEmpty) label,
                  if (status != null && status.isNotEmpty) status,
                  if ((label == null || label.isEmpty) &&
                      (status == null || status.isEmpty))
                    '图片处理中…',
                ].join(' · '),
                key: const ValueKey('result-processing-status-text'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ThemeData theme,
    GenerationTask? current,
  ) {
    final colors = theme.colorScheme;
    final selectedIndex = current == null
        ? -1
        : widget.results.indexWhere((item) => item.taskId == current.taskId);
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          if (widget.effort != null)
            _EffortToggle(
              effort: widget.effort!,
              onChanged: widget.generating ? null : widget.onEffortChanged,
            ),
          const Spacer(),
          if (widget.results.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Text(
                '${selectedIndex < 0 ? 0 : selectedIndex + 1} / ${widget.results.length}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          if (widget.onImport != null)
            _toolbarButton(
              context: context,
              tooltip: '导入新图片',
              onPressed: widget.onImport,
              icon: Icons.add_photo_alternate_outlined,
            ),
          _toolbarButton(
            context: context,
            tooltip: '删除当前图片',
            onPressed:
                widget.generating || current == null || widget.onDelete == null
                    ? null
                    : () => widget.onDelete!(current),
            icon: Icons.delete_outline,
          ),
        ],
      ),
    );
  }

  Widget _toolbarButton({
    required BuildContext context,
    required String tooltip,
    required VoidCallback? onPressed,
    required IconData icon,
  }) {
    return SizedBox(
      width: 34,
      height: 34,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: 17),
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        style: IconButton.styleFrom(
          minimumSize: const Size(34, 34),
          maximumSize: const Size(34, 34),
          padding: EdgeInsets.zero,
          foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _buildError(ThemeData theme) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: theme.colorScheme.errorContainer.withValues(alpha: 0.82),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.error_outline,
              size: 19,
              color: theme.colorScheme.onErrorContainer,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _workspaceGrid({Widget? child}) {
    final glass = FrostedTheme.of(context);
    return CustomPaint(
      painter: _WorkspaceGridPainter(
        background: glass.stage,
        line: glass.border.withValues(alpha: 0.04),
      ),
      child: child,
    );
  }

  Widget _buildEmptyState(
    ThemeData theme,
    double workspaceHeight, {
    bool generating = false,
  }) {
    final showGenerating = generating || widget.generating;
    return ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: SizedBox(
        key: const ValueKey('result-workspace-empty'),
        height: workspaceHeight,
        width: double.infinity,
        child: _workspaceGrid(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showGenerating) ...[
                    const SizedBox(
                      width: 26,
                      height: 26,
                      // Keep continuous ticks off the workspace and glass panel.
                      child: RepaintBoundary(
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ] else
                    Icon(
                      Icons.auto_awesome_outlined,
                      size: 34,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  const SizedBox(height: 12),
                  Text(
                    showGenerating ? '正在生成' : '图像工作区',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge,
                  ),
                  if (!showGenerating && widget.onImport != null) ...[
                    const SizedBox(height: 14),
                    Builder(builder: (context) {
                      final isCoffeePaper =
                          FrostedTheme.of(context).appearanceMode ==
                              AppearanceMode.coffeePaper;
                      return FilledButton.tonalIcon(
                        key: const ValueKey('result-import-button'),
                        style: isCoffeePaper
                            ? FilledButton.styleFrom(
                                backgroundColor: theme.colorScheme.onSurface,
                                foregroundColor: theme.colorScheme.surface,
                                elevation: 0,
                                minimumSize: const Size(0, 42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 10,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                textStyle: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              )
                            : null,
                        onPressed: widget.onImport,
                        icon: const Icon(Icons.add_photo_alternate_outlined,
                            size: 18),
                        label: const Text('导入图片'),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 生成中的流式预览：显示官方渠道返回的中间帧（JPEG）。
  Widget _buildStreamPreview(
    BuildContext context,
    ThemeData theme,
    double workspaceHeight,
  ) {
    final bytes = widget.streamPreviewBytes!;
    final step = widget.streamPreviewStep;
    return ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: SizedBox(
        key: const ValueKey('result-workspace-preview'),
        height: workspaceHeight,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _workspaceGrid(),
            Center(
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
            Positioned(
              left: 10,
              top: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox.square(
                      dimension: 10,
                      child: RepaintBoundary(
                        child: CircularProgressIndicator(strokeWidth: 1.6),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      step != null ? '流式预览 · 第 $step 步' : '流式预览',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImageViewport(
    BuildContext context,
    ThemeData theme,
    GenerationTask current,
    double workspaceHeight, {
    bool isPlaceholder = false,
  }) {
    final saving = isPlaceholder && widget.streamFinalImage;
    return Semantics(
      container: true,
      label: saving
          ? '生成图像，正在保存'
          : '图像工作区，点按全屏查看，双指缩放，Seed ${current.seed ?? '无'}，${current.width} × ${current.height}',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: SizedBox(
          key: const ValueKey('result-workspace-stage'),
          height: workspaceHeight,
          width: double.infinity,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _workspaceGrid(),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: saving ? null : widget.onPreview,
                child: InteractiveViewer(
                  key: const ValueKey('result-image-viewer'),
                  transformationController: _imageController,
                  minScale: 1,
                  maxScale: 5,
                  boundaryMargin: EdgeInsets.zero,
                  onInteractionStart: (details) {
                    _imageSwipeStart =
                        details.pointerCount == 1 && _imageScale == 1
                            ? details.focalPoint
                            : null;
                    _imageSwipeDelta = Offset.zero;
                  },
                  onInteractionUpdate: _handleInteractionUpdate,
                  onInteractionEnd: (_) {
                    if (_imageSwipeStart != null && _imageScale == 1) {
                      widget.onImageSwipe?.call(_imageSwipeDelta);
                    }
                    _imageSwipeStart = null;
                  },
                  child: SizedBox.expand(
                    child: Center(
                      child: _ResultImage(
                        key: ValueKey(current.taskId),
                        task: current,
                        bytes: saving ? widget.streamPreviewBytes : null,
                      ),
                    ),
                  ),
                ),
              ),
              // 仅当选中的还是生成中的占位卡时才提示"正在生成"，
              // 查看旧图时不打扰。
              if (widget.generating && isPlaceholder)
                Positioned(
                  right: 10,
                  top: 10,
                  child: FrostedSurface(
                    radius: 10,
                    blur: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 13,
                          height: 13,
                          child: RepaintBoundary(
                            child: CircularProgressIndicator(
                              strokeWidth: 1.7,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text(saving ? '正在保存' : '正在生成',
                            style: theme.textTheme.labelSmall),
                      ],
                    ),
                  ),
                ),
              if (widget.processing &&
                  widget.processingSourceTaskId == current.taskId)
                Positioned.fill(
                  child: Semantics(
                    key: const ValueKey('result-processing-overlay'),
                    liveRegion: true,
                    label: [
                      widget.processingLabel,
                      widget.processingStatus,
                    ]
                        .whereType<String>()
                        .where((value) => value.trim().isNotEmpty)
                        .join('，'),
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.34),
                        child: Center(
                          child: Container(
                            constraints: const BoxConstraints(maxWidth: 300),
                            margin: const EdgeInsets.all(16),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 14,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.surface
                                  .withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.7),
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox.square(
                                  dimension: 24,
                                  child: RepaintBoundary(
                                    child: CircularProgressIndicator(
                                      key: const ValueKey(
                                          'result-processing-overlay-indicator'),
                                      strokeWidth: 2.4,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  widget.processingLabel?.trim().isNotEmpty ==
                                          true
                                      ? widget.processingLabel!.trim()
                                      : '图片处理中…',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                if (widget.processingStatus
                                        ?.trim()
                                        .isNotEmpty ==
                                    true) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    widget.processingStatus!.trim(),
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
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
    );
  }

  Widget _buildImageMetadata(
    BuildContext context,
    ThemeData theme,
    GenerationTask current,
  ) {
    final metadataStyle = theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return LayoutBuilder(
      key: const ValueKey('result-workspace-metadata'),
      builder: (context, constraints) {
        final seedMetadata = Row(
          children: [
            Flexible(
              child: Text(
                'Seed ${current.seed ?? '无'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: metadataStyle,
              ),
            ),
            if (current.seed != null) ...[
              const SizedBox(width: 2),
              SizedBox(
                width: 25,
                height: 24,
                child: IconButton(
                  tooltip: '复制记录的 Seed',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                    minimumSize: const Size(25, 24),
                    maximumSize: const Size(25, 24),
                    padding: EdgeInsets.zero,
                    foregroundColor: theme.colorScheme.onSurfaceVariant,
                  ),
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: current.seed.toString()),
                    );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Seed 已复制')),
                    );
                  },
                  icon: const Icon(Icons.copy_outlined, size: 14),
                ),
              ),
            ],
          ],
        );
        final dimensions = Text(
          '${current.width} × ${current.height}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: metadataStyle,
        );

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [dimensions, seedMetadata],
          ),
        );
      },
    );
  }

  Widget _buildThumbnails(
    BuildContext context,
    ThemeData theme,
    GenerationTask current,
  ) {
    final glass = FrostedTheme.of(context);
    return SizedBox(
      height: 50,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: widget.results.length,
        separatorBuilder: (_, __) => const SizedBox(width: 7),
        itemBuilder: (context, index) {
          final result = widget.results[index];
          final selected = current.taskId == result.taskId;
          // 占位（生成中）：无任何图片来源的任务。仅在生成期间显示转圈。
          final isPending = widget.generating &&
              result.imagePath == null &&
              (result.imageUrl == null || result.imageUrl!.trim().isEmpty);
          return Semantics(
            selected: selected,
            button: true,
            label: '查看第 ${index + 1} 张结果',
            child: Tooltip(
              message:
                  isPending ? '第 ${index + 1} 张（生成中）' : '第 ${index + 1} 张结果',
              child: InkWell(
                onTap: () => widget.onSelect(result),
                borderRadius: BorderRadius.circular(9),
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  width: 46,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: selected ? glass.selection : glass.border,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: isPending
                        ? Container(
                            color: glass.stage,
                            child: Center(
                              child: SizedBox(
                                width: 14,
                                height: 14,
                                child: RepaintBoundary(
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: theme.colorScheme.primary,
                                  ),
                                ),
                              ),
                            ),
                          )
                        : _ResultImage(task: result, thumbnail: true),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildActions(BuildContext context, GenerationTask current) {
    final theme = Theme.of(context);
    final glass = FrostedTheme.of(context);
    return Row(
      children: [
        Expanded(
          child: FilledButton.tonalIcon(
            key: const ValueKey('result-save-button'),
            onPressed: widget.onSave,
            icon: const Icon(Icons.save_alt, size: 18),
            label: const Text('保存图片'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(44),
              backgroundColor: glass.raised,
              foregroundColor: theme.colorScheme.onSurface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
                side: BorderSide(
                  color: glass.border,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          key: const ValueKey('result-more-button'),
          tooltip: '更多图片操作',
          onPressed: () => _showMoreActions(context, current),
          style: IconButton.styleFrom(
            fixedSize: const Size(44, 44),
            backgroundColor: glass.raised,
            foregroundColor: theme.colorScheme.onSurfaceVariant,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
              side: BorderSide(color: glass.border),
            ),
          ),
          icon: const Icon(Icons.more_horiz),
        ),
      ],
    );
  }

  Future<void> _showMoreActions(
      BuildContext context, GenerationTask current) async {
    final callbacks = <_ResultMoreAction, GenerationResultAction?>{
      _ResultMoreAction.inpaint: widget.onInpaint,
      _ResultMoreAction.director: widget.onDirector,
      _ResultMoreAction.upscale: widget.onUpscale,
      _ResultMoreAction.enhance: widget.onEnhance,
    };
    final selected = await showModalBottomSheet<_ResultMoreAction>(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      showDragHandle: false,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FrostedSurface(
            radius: 22,
            padding: const EdgeInsets.all(12),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
                    child: Text('图片操作',
                        style: Theme.of(sheetContext).textTheme.titleMedium),
                  ),
                  for (final (action, label, icon) in [
                    (
                      _ResultMoreAction.inpaint,
                      '导入到局部重绘',
                      Icons.brush_outlined
                    ),
                    (_ResultMoreAction.director, '导演工具', Icons.movie_outlined),
                    (_ResultMoreAction.upscale, 'Upscale', Icons.zoom_out_map),
                    (_ResultMoreAction.enhance, 'Enhance', Icons.auto_fix_high),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: OutlinedButton.icon(
                        onPressed: callbacks[action] == null
                            ? null
                            : () => Navigator.pop(sheetContext, action),
                        icon: Icon(icon, size: 20),
                        label: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(label)),
                        style: OutlinedButton.styleFrom(
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          backgroundColor: FrostedTheme.of(sheetContext).field,
                          foregroundColor:
                              Theme.of(sheetContext).colorScheme.onSurface,
                          side: BorderSide(
                              color: FrostedTheme.of(sheetContext).border),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14)),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    final callback = callbacks[selected];
    if (callback != null) await callback(current);
  }
}

class _WorkspaceGridPainter extends CustomPainter {
  final Color background;
  final Color line;

  const _WorkspaceGridPainter({required this.background, required this.line});

  @override
  void paint(Canvas canvas, Size size) {
    // This painter can share a canvas with the glass panel's backdrop. Source
    // replacement erases that backdrop and changes appearance when the engine
    // moves the grid into or out of a cached layer. Composite within our bounds.
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final paint = Paint()
      ..color = line
      ..strokeWidth = 0.65;
    const step = 24.0;
    for (double x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _WorkspaceGridPainter oldDelegate) =>
      background != oldDelegate.background || line != oldDelegate.line;
}

class _ResultImage extends StatelessWidget {
  final GenerationTask task;
  final bool thumbnail;
  final Uint8List? bytes;

  const _ResultImage(
      {super.key, required this.task, this.thumbnail = false, this.bytes});

  @override
  Widget build(BuildContext context) {
    final fit = thumbnail ? BoxFit.cover : BoxFit.contain;
    Widget unavailable() => ColoredBox(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: Center(
            child: thumbnail
                ? const Icon(Icons.broken_image_outlined)
                : Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.broken_image_outlined, size: 32),
                        const SizedBox(height: 8),
                        Text(
                          '图片暂不可用，提示词与参数仍可查看',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
          ),
        );
    final pendingBytes = bytes;
    if (pendingBytes != null) {
      return Image.memory(
        pendingBytes,
        fit: fit,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => unavailable(),
      );
    }
    if (task.imagePath != null && File(task.imagePath!).existsSync()) {
      return Image.file(
        File(task.imagePath!),
        fit: fit,
        gaplessPlayback: !thumbnail,
        cacheWidth: thumbnail ? 192 : null,
        errorBuilder: (_, __, ___) => unavailable(),
      );
    }
    if (task.imageUrl != null && task.imageUrl!.trim().isNotEmpty) {
      return Image.network(
        task.imageUrl!,
        fit: fit,
        cacheWidth: thumbnail ? 192 : null,
        errorBuilder: (_, __, ___) => unavailable(),
      );
    }
    return unavailable();
  }
}

/// V5 Effort 等级左右切换控件（High ⇄ Medium），点击或左右滑动切换。
class _EffortToggle extends StatelessWidget {
  final GenerationEffort effort;
  final ValueChanged<GenerationEffort>? onChanged;

  const _EffortToggle({required this.effort, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isHigh = effort == GenerationEffort.high;
    final enabled = onChanged != null;
    final accent = switch (effort) {
      GenerationEffort.high => const Color(0xFFCDB88C),
      GenerationEffort.medium => const Color(0xFF9ABA9F),
    };
    return Tooltip(
      message: !enabled
          ? '生成或处理中，暂不可切换思考等级'
          : isHigh
              ? '思考等级：High（完整模型，点击切换 Medium 节约模式）'
              : '思考等级：Medium（蒸馏版，固定 14 步，点击切换 High）',
      child: Opacity(
        opacity: enabled ? 1.0 : 0.65,
        child: GestureDetector(
          onHorizontalDragEnd: !enabled
              ? null
              : (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if (velocity < -120 && isHigh) {
                    onChanged!(GenerationEffort.medium);
                  } else if (velocity > 120 && !isHigh) {
                    onChanged!(GenerationEffort.high);
                  }
                },
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: !enabled
                ? null
                : () => onChanged!(
                      isHigh ? GenerationEffort.medium : GenerationEffort.high,
                    ),
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: accent.withValues(
                    alpha: theme.brightness == Brightness.dark ? 0.10 : 0.14),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  width: 1,
                  color: accent.withValues(
                      alpha: theme.brightness == Brightness.dark ? 0.32 : 0.55),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isHigh ? Icons.psychology : Icons.bolt,
                    size: 14,
                    color: accent,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    isHigh ? 'High' : 'Medium',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                  const SizedBox(width: 3),
                  Icon(
                    isHigh ? Icons.arrow_forward_ios : Icons.arrow_back_ios,
                    size: 10,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
