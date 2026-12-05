import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';

/// Displays the selected image inside a rounded, shadowed frame that adapts
/// exactly to the image's aspect ratio with zero letterboxing gaps.
class ImageTagWorkspace extends StatefulWidget {
  final String? imagePath;
  final bool busy;
  final VoidCallback onPickImage;

  const ImageTagWorkspace({
    super.key,
    required this.imagePath,
    required this.busy,
    required this.onPickImage,
  });

  @override
  State<ImageTagWorkspace> createState() => _ImageTagWorkspaceState();
}

class _ImageTagWorkspaceState extends State<ImageTagWorkspace> {
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;
  ImageProvider? _imageProvider;
  String? _resolvedPath;
  int? _resolvedCacheWidth;
  Size? _imageSize;
  bool _loadFailed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImageIfNeeded();
  }

  @override
  void didUpdateWidget(covariant ImageTagWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imagePath != widget.imagePath) {
      _resolveImageIfNeeded(force: true);
    }
  }

  void _resolveImageIfNeeded({bool force = false}) {
    final path = widget.imagePath;
    if (path == null || path.isEmpty) {
      _clearStream();
      _imageProvider = null;
      _resolvedPath = null;
      _resolvedCacheWidth = null;
      _imageSize = null;
      _loadFailed = false;
      return;
    }

    final media = MediaQuery.of(context);
    final cacheWidth =
        (media.size.width * media.devicePixelRatio).ceil().clamp(640, 2400);

    if (!force &&
        _resolvedPath == path &&
        _resolvedCacheWidth == cacheWidth &&
        _imageProvider != null) {
      return;
    }

    _clearStream();
    _resolvedPath = path;
    _resolvedCacheWidth = cacheWidth;
    _imageSize = null;
    _loadFailed = false;

    final provider = ResizeImage.resizeIfNeeded(
      cacheWidth,
      null,
      FileImage(File(path)),
    );
    _imageProvider = provider;

    final stream = provider.resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!mounted || _resolvedPath != path) return;
        final nextSize = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        if (_imageSize != nextSize || _loadFailed) {
          setState(() {
            _imageSize = nextSize;
            _loadFailed = false;
          });
        }
      },
      onError: (_, __) {
        if (!mounted || _resolvedPath != path) return;
        if (!_loadFailed || _imageSize != null) {
          setState(() {
            _imageSize = null;
            _loadFailed = true;
          });
        }
      },
    );
    _imageStream = stream;
    _streamListener = listener;
    stream.addListener(listener);
  }

  void _clearStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
  }

  @override
  void dispose() {
    _clearStream();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.imagePath;
    final hasPath = path != null && path.isNotEmpty;
    final glass = FrostedTheme.of(context);
    final colors = Theme.of(context).colorScheme;
    final isDark = glass.appearanceMode == AppearanceMode.dark;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxHeight = (screenHeight * 0.62).clamp(280.0, 620.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width - 32;

        final borderColor = switch (glass.appearanceMode) {
          AppearanceMode.dark => Colors.white.withValues(alpha: 0.16),
          AppearanceMode.light => colors.outline.withValues(alpha: 0.24),
          AppearanceMode.coffeePaper => colors.outline.withValues(alpha: 0.22),
        };

        Widget frameContent;
        if (!hasPath) {
          frameContent = _buildEmptyCard(context, isDark);
        } else if (_loadFailed || _imageProvider == null) {
          frameContent = _buildEmptyCard(
            context,
            isDark,
            isError: true,
          );
        } else if (_imageSize != null &&
            _imageSize!.width > 0 &&
            _imageSize!.height > 0) {
          final aspect = _imageSize!.width / _imageSize!.height;
          var frameW = maxWidth;
          var frameH = frameW / aspect;
          if (frameH > maxHeight) {
            frameH = maxHeight;
            frameW = frameH * aspect;
          }
          const minHeight = 88.0;
          final minWidth = math.min(120.0, maxWidth);
          if (frameH < minHeight) frameH = minHeight;
          if (frameW < minWidth) frameW = minWidth;
          final radius = math.min(20.0, math.min(frameW, frameH) * 0.24);
          final borderRadius = BorderRadius.circular(radius);

          frameContent = Center(
            child: SizedBox(
              width: frameW,
              height: frameH,
              child: DecoratedBox(
                key: const ValueKey('image-tag-workspace'),
                decoration: BoxDecoration(
                  borderRadius: borderRadius,
                  boxShadow: FrostedSurface.cardShadows(context),
                ),
                child: ClipRRect(
                  borderRadius: borderRadius,
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ColoredBox(color: glass.stage),
                      Image(
                        key: ValueKey('image-tag-preview-$path'),
                        image: _imageProvider!,
                        fit: BoxFit.cover,
                        semanticLabel: '待解析的完整图片',
                        filterQuality: FilterQuality.medium,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => _buildEmptyCard(
                          context,
                          isDark,
                          isError: true,
                          wrapInKey: false,
                        ),
                      ),
                      IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: borderRadius,
                            border: Border.all(color: borderColor, width: 1),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        } else {
          // While intrinsic image dimensions resolve on the first frame,
          // let Image size itself naturally inside the bounded rounded frame.
          final borderRadius = BorderRadius.circular(20);
          frameContent = Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxWidth,
                maxHeight: maxHeight,
              ),
              child: DecoratedBox(
                key: const ValueKey('image-tag-workspace'),
                decoration: BoxDecoration(
                  borderRadius: borderRadius,
                  boxShadow: FrostedSurface.cardShadows(context),
                ),
                child: ClipRRect(
                  borderRadius: borderRadius,
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Image(
                        key: ValueKey('image-tag-preview-$path'),
                        image: _imageProvider!,
                        fit: BoxFit.contain,
                        semanticLabel: '待解析的完整图片',
                        filterQuality: FilterQuality.medium,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => _buildEmptyCard(
                          context,
                          isDark,
                          isError: true,
                          wrapInKey: false,
                        ),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: borderRadius,
                              border: Border.all(color: borderColor, width: 1),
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

        return Semantics(
          button: true,
          enabled: !widget.busy,
          label: !hasPath ? '选择解析图片' : '更换解析图片',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.busy ? null : widget.onPickImage,
            child: frameContent,
          ),
        );
      },
    );
  }

  Widget _buildEmptyCard(
    BuildContext context,
    bool isDark, {
    bool isError = false,
    bool wrapInKey = true,
  }) {
    final colors = Theme.of(context).colorScheme;
    final accent = isError ? colors.error : const Color(0xFF59B8C9);
    final highContrast = MediaQuery.highContrastOf(context);

    final inner = SizedBox(
      width: double.infinity,
      height: 224,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: isDark
                      ? Color.alphaBlend(accent.withValues(alpha: 0.16),
                          const Color(0xFF2F2F2F))
                      : accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: accent.withValues(alpha: isDark ? 0.30 : 0.24),
                  ),
                  boxShadow: highContrast
                      ? null
                      : [
                          BoxShadow(
                            color: isDark
                                ? const Color(0x52000000)
                                : accent.withValues(alpha: 0.20),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                            spreadRadius: -3,
                          ),
                        ],
                ),
                child: Icon(
                  isError
                      ? CupertinoIcons.exclamationmark_triangle
                      : CupertinoIcons.photo_on_rectangle,
                  size: 26,
                  color: isDark
                      ? Color.lerp(colors.onSurface, accent, 0.45)!
                      : accent,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                isError ? '无法读取图片，点击重新选择' : '点击选择图片',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.onSurface,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                isError
                    ? '原文件可能已移动或损坏'
                    : '支持 PNG / JPEG / WebP，自动识别 NAI、SD 与 ComfyUI 元数据',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!wrapInKey) {
      return inner;
    }

    return FrostedSurface(
      key: const ValueKey('image-tag-workspace'),
      radius: 20,
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: inner,
    );
  }
}
