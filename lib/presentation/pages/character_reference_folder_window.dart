part of 'character_reference_library_page.dart';

enum _FolderCardAction { edit, delete }

/// Shadowed frosted-glass stacked photo deck card representing a saved character
/// reference folder. Displayed inline beside standalone cards inside Saved.
class _FolderStackCard extends StatefulWidget {
  const _FolderStackCard({
    super.key,
    required this.folder,
    required this.items,
    required this.totalCount,
    required this.selectedCount,
    required this.onOpen,
    this.onEdit,
    this.onDelete,
    this.matchedCount,
    this.organizing = false,
  });

  final CharacterReferenceFolder folder;
  final List<SavedCharacterReference> items;
  final int totalCount;
  final int? matchedCount;
  final int selectedCount;
  final bool organizing;
  final void Function(Rect? sourceRect)? onOpen;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  State<_FolderStackCard> createState() => _FolderStackCardState();
}

class _FolderStackCardState extends State<_FolderStackCard> {
  final _cardKey = GlobalKey();
  bool _pressed = false;

  Rect? _measureRect() {
    final render = _cardKey.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return null;
    final topLeft = render.localToGlobal(Offset.zero);
    return topLeft & render.size;
  }

  void _setPressed(bool value) {
    if (_pressed == value || !mounted) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final highContrast = MediaQuery.highContrastOf(context);
    final blurEnabled = glass.blurEnabled && !highContrast;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final hasSelection = widget.selectedCount > 0;
    final enabled = widget.onOpen != null;
    final duration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 170);

    final previewItems = widget.items.take(3).toList(growable: false);

    final badgeBg = hasSelection
        ? (isCoffeePaper ? colors.onSurface : colors.primary)
        : (isDark
            ? Colors.black.withValues(alpha: 0.56)
            : colors.surface.withValues(alpha: 0.90));
    final badgeFg = hasSelection
        ? (isCoffeePaper ? colors.surface : colors.onPrimary)
        : (isDark ? Colors.white : colors.onSurface);

    final glassColors = isDark
        ? [
            Color.fromRGBO(52, 52, 58, blurEnabled ? 0.78 : 0.94),
            Color.fromRGBO(33, 33, 37, blurEnabled ? 0.88 : 0.98),
          ]
        : (isCoffeePaper
            ? [
                Colors.white.withValues(alpha: blurEnabled ? 0.88 : 0.98),
                const Color(0xFFF6F4EE)
                    .withValues(alpha: blurEnabled ? 0.78 : 0.94),
              ]
            : [
                Colors.white.withValues(alpha: blurEnabled ? 0.80 : 0.96),
                const Color(0xFFF0F4FA)
                    .withValues(alpha: blurEnabled ? 0.68 : 0.92),
              ]);

    final countColor = isDark
        ? Colors.white.withValues(alpha: 0.88)
        : colors.onSurfaceVariant;

    return Semantics(
      button: true,
      enabled: enabled,
      label: '${widget.folder.name}，文件夹，共 ${widget.totalCount} 张参考图'
          '${hasSelection ? '，已选 ${widget.selectedCount} 张' : ''}',
      child: AnimatedScale(
        scale: _pressed && enabled ? 0.972 : 1.0,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: KeyedSubtree(
          key: _cardKey,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: (isDark ? Colors.black : colors.shadow).withValues(
                    alpha: isDark ? 0.42 : (isCoffeePaper ? 0.08 : 0.12),
                  ),
                  blurRadius: 18,
                  spreadRadius: -2,
                  offset: const Offset(0, 8),
                ),
                BoxShadow(
                  color: (isDark ? Colors.black : colors.shadow).withValues(
                    alpha: isDark ? 0.24 : 0.04,
                  ),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
                if (hasSelection)
                  BoxShadow(
                    color: colors.primary.withValues(alpha: isDark ? 0.26 : 0.18),
                    blurRadius: 14,
                    spreadRadius: 0.5,
                  ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: BackdropFilter.grouped(
                enabled: blurEnabled,
                filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: glassColors,
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Subtle top inner glass sheen
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 56,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.white.withValues(
                                    alpha: isDark ? 0.10 : 0.45,
                                  ),
                                  Colors.white.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: enabled ? (_) => _setPressed(true) : null,
                        onTapUp: enabled ? (_) => _setPressed(false) : null,
                        onTapCancel: enabled ? () => _setPressed(false) : null,
                        onTap: enabled
                            ? () => widget.onOpen?.call(_measureRect())
                            : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(8, 28, 8, 2),
                                child: _PhotoDeckPreview(
                                  items: previewItems,
                                  fanned: _pressed && enabled,
                                  reduceMotion: reduceMotion,
                                  isDark: isDark,
                                  isCoffeePaper: isCoffeePaper,
                                ),
                              ),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(12, 2, 12, 11),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.folder_rounded,
                                    size: 14,
                                    color: isCoffeePaper || hasSelection
                                        ? colors.primary
                                        : colors.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      widget.folder.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hasSelection)
                        IgnorePointer(
                          child: ColoredBox(
                            color: colors.primary.withValues(alpha: 0.06),
                          ),
                        ),
                      // Top-left borderless stacked image count
                      Positioned(
                        top: 10,
                        left: 11,
                        child: IgnorePointer(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.layers_rounded,
                                size: 13,
                                color: countColor,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${widget.totalCount}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: countColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // Top-right selection count badge & Edit/Delete menu button
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (hasSelection) ...[
                              IgnorePointer(
                                child: AnimatedSwitcher(
                                  duration: reduceMotion
                                      ? Duration.zero
                                      : const Duration(milliseconds: 200),
                                  transitionBuilder: (child, anim) =>
                                      ScaleTransition(
                                    scale: CurvedAnimation(
                                      parent: anim,
                                      curve: Curves.easeOutBack,
                                    ),
                                    child: FadeTransition(
                                      opacity: anim,
                                      child: child,
                                    ),
                                  ),
                                  child: Container(
                                    key: ValueKey(
                                        'reference-folder-selected-badge-${widget.folder.id}'),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 7, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: badgeBg,
                                      borderRadius: BorderRadius.circular(999),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.18),
                                          blurRadius: 6,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.check_rounded,
                                            size: 11.5, color: badgeFg),
                                        const SizedBox(width: 2),
                                        Text(
                                          '${widget.selectedCount}',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: badgeFg,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                            StudioPopupMenuButton<_FolderCardAction>(
                              key: ValueKey(
                                  'reference-folder-menu-${widget.folder.id}'),
                              tooltip: '文件夹选项',
                              enabled:
                                  widget.onEdit != null || widget.onDelete != null,
                              position: PopupMenuPosition.under,
                              offset: const Offset(0, 4),
                              padding: EdgeInsets.zero,
                              borderRadius: BorderRadius.circular(999),
                              color: isDark
                                  ? colors.surfaceContainerHigh
                                  : colors.surface,
                              surfaceTintColor: Colors.transparent,
                              elevation: 4,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                                side: BorderSide(color: glass.border),
                              ),
                              onSelected: (action) {
                                switch (action) {
                                  case _FolderCardAction.edit:
                                    widget.onEdit?.call();
                                  case _FolderCardAction.delete:
                                    widget.onDelete?.call();
                                }
                              },
                              itemBuilder: (menuContext) => [
                                StudioPopupMenuItem<_FolderCardAction>(
                                  value: _FolderCardAction.edit,
                                  enabled: widget.onEdit != null,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.edit_outlined,
                                        size: 17,
                                        color: colors.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 10),
                                      const Text('编辑'),
                                    ],
                                  ),
                                ),
                                StudioPopupMenuItem<_FolderCardAction>(
                                  value: _FolderCardAction.delete,
                                  enabled: widget.onDelete != null,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.delete_outline_rounded,
                                        size: 17,
                                        color: colors.error,
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        '删除',
                                        style: TextStyle(color: colors.error),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              child: Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.11)
                                      : colors.onSurface.withValues(alpha: 0.06),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  Icons.more_horiz_rounded,
                                  size: 16,
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.88)
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Clean overlaid glass hairline or active selection border
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              border: hasSelection
                                  ? Border.all(
                                      color: colors.primary,
                                      width: 2.4,
                                    )
                                  : Border.all(
                                      color: isDark
                                          ? Colors.white.withValues(alpha: 0.16)
                                          : glass.border,
                                      width: 1,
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
          ),
        ),
      ),
    );
  }
}

class _PhotoDeckPreview extends StatelessWidget {
  const _PhotoDeckPreview({
    required this.items,
    required this.fanned,
    required this.reduceMotion,
    required this.isDark,
    required this.isCoffeePaper,
  });

  final List<SavedCharacterReference> items;
  final bool fanned;
  final bool reduceMotion;
  final bool isDark;
  final bool isCoffeePaper;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final duration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 220);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final cardH = (h * 0.78).clamp(64.0, 124.0);
        final cardW = (cardH * 0.74).clamp(52.0, w * 0.58);

        if (items.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  _DeckCardTransform(
                    duration: duration,
                    offset: Offset(fanned ? 14 : 10, fanned ? -4 : -2),
                    angle: fanned ? 0.15 : 0.10,
                    scale: 0.90,
                    child: _EmptyDeckCard(
                      width: cardW,
                      height: cardH,
                      fill: glass.field,
                      border: glass.border,
                      isDark: isDark,
                    ),
                  ),
                  _DeckCardTransform(
                    duration: duration,
                    offset: Offset(fanned ? -13 : -9, fanned ? -2 : 0),
                    angle: fanned ? -0.13 : -0.08,
                    scale: 0.94,
                    child: _EmptyDeckCard(
                      width: cardW,
                      height: cardH,
                      fill: glass.panel.withValues(alpha: 0.85),
                      border: glass.border,
                      isDark: isDark,
                    ),
                  ),
                  _DeckCardTransform(
                    duration: duration,
                    offset: const Offset(0, 4),
                    angle: 0,
                    scale: 1.0,
                    child: _EmptyDeckCard(
                      width: cardW,
                      height: cardH,
                      fill: glass.panel,
                      border: glass.border,
                      isDark: isDark,
                      child: Icon(
                        Icons.folder_open_rounded,
                        size: 28,
                        color: colors.onSurfaceVariant.withValues(alpha: 0.52),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (items.length == 1) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  _DeckCardTransform(
                    duration: duration,
                    offset: Offset(fanned ? 16 : 12, fanned ? -4 : -2),
                    angle: fanned ? 0.155 : 0.11,
                    scale: 0.90,
                    child: _EmptyDeckCard(
                      width: cardW,
                      height: cardH,
                      fill: isDark
                          ? colors.surfaceContainerHigh.withValues(alpha: 0.72)
                          : colors.surface.withValues(alpha: 0.85),
                      border: glass.border,
                      isDark: isDark,
                    ),
                  ),
                  _DeckCardTransform(
                    duration: duration,
                    offset: const Offset(-2, 4),
                    angle: fanned ? -0.04 : -0.018,
                    scale: 1.0,
                    child: _DeckPhotoTile(
                      reference: items[0],
                      width: cardW,
                      height: cardH,
                      isDark: isDark,
                      isCoffeePaper: isCoffeePaper,
                      elevation: 1.0,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (items.length == 2) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  _DeckCardTransform(
                    duration: duration,
                    offset: Offset(fanned ? 21 : 15, fanned ? -5 : -2),
                    angle: fanned ? 0.18 : 0.125,
                    scale: 0.90,
                    child: _DeckPhotoTile(
                      reference: items[1],
                      width: cardW,
                      height: cardH,
                      isDark: isDark,
                      isCoffeePaper: isCoffeePaper,
                      elevation: 0.45,
                      dimOverlay: isDark ? 0.18 : 0.06,
                    ),
                  ),
                  _DeckCardTransform(
                    duration: duration,
                    offset: Offset(fanned ? -8 : -4, 4),
                    angle: fanned ? -0.055 : -0.028,
                    scale: 1.0,
                    child: _DeckPhotoTile(
                      reference: items[0],
                      width: cardW,
                      height: cardH,
                      isDark: isDark,
                      isCoffeePaper: isCoffeePaper,
                      elevation: 1.0,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        // 3 or more images: three-layer photo deck fan with breathing room under badges
        return Center(
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                // Back layer (3rd image)
                _DeckCardTransform(
                  duration: duration,
                  offset: Offset(fanned ? 25 : 19, fanned ? -5 : -2),
                  angle: fanned ? 0.21 : 0.15,
                  scale: 0.86,
                  child: _DeckPhotoTile(
                    reference: items[2],
                    width: cardW,
                    height: cardH,
                    isDark: isDark,
                    isCoffeePaper: isCoffeePaper,
                    elevation: 0.3,
                    dimOverlay: isDark ? 0.24 : 0.09,
                  ),
                ),
                // Middle layer (2nd image)
                _DeckCardTransform(
                  duration: duration,
                  offset: Offset(fanned ? -24 : -18, fanned ? -3 : 0),
                  angle: fanned ? -0.18 : -0.125,
                  scale: 0.91,
                  child: _DeckPhotoTile(
                    reference: items[1],
                    width: cardW,
                    height: cardH,
                    isDark: isDark,
                    isCoffeePaper: isCoffeePaper,
                    elevation: 0.6,
                    dimOverlay: isDark ? 0.12 : 0.04,
                  ),
                ),
                // Front hero cover (1st image)
                _DeckCardTransform(
                  duration: duration,
                  offset: const Offset(0, 5),
                  angle: fanned ? -0.025 : -0.012,
                  scale: 1.0,
                  child: _DeckPhotoTile(
                    reference: items[0],
                    width: cardW,
                    height: cardH,
                    isDark: isDark,
                    isCoffeePaper: isCoffeePaper,
                    elevation: 1.0,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DeckCardTransform extends StatelessWidget {
  const _DeckCardTransform({
    required this.duration,
    required this.offset,
    required this.angle,
    required this.scale,
    required this.child,
  });

  final Duration duration;
  final Offset offset;
  final double angle;
  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final matrix = Matrix4.identity()
      ..translateByDouble(offset.dx, offset.dy, 0, 1)
      ..rotateZ(angle)
      ..scaleByDouble(scale, scale, 1, 1);
    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      transformAlignment: Alignment.center,
      transform: matrix,
      child: child,
    );
  }
}

class _EmptyDeckCard extends StatelessWidget {
  const _EmptyDeckCard({
    required this.width,
    required this.height,
    required this.fill,
    required this.border,
    required this.isDark,
    this.child,
  });

  final double width;
  final double height;
  final Color fill;
  final Color border;
  final bool isDark;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: border, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.07),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }
}

class _DeckPhotoTile extends StatelessWidget {
  const _DeckPhotoTile({
    required this.reference,
    required this.width,
    required this.height,
    required this.isDark,
    required this.isCoffeePaper,
    required this.elevation,
    this.dimOverlay = 0,
  });

  final SavedCharacterReference reference;
  final double width;
  final double height;
  final bool isDark;
  final bool isCoffeePaper;
  final double elevation;
  final double dimOverlay;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final ratio = MediaQuery.devicePixelRatioOf(context);

    final frameColor = isDark
        ? Colors.white.withValues(alpha: 0.22)
        : (isCoffeePaper
            ? const Color(0xFFFFFFFF)
            : Colors.white.withValues(alpha: 0.96));

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        boxShadow: [
          BoxShadow(
            color: (isDark ? Colors.black : colors.shadow).withValues(
              alpha: (isDark ? 0.38 : 0.14) * elevation,
            ),
            blurRadius: 10 * elevation + 3,
            offset: Offset(0, 3.5 * elevation + 1),
          ),
        ],
      ),
      child: SizedBox(
        width: width,
        height: height,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(11),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: glass.field),
              Image(
                image: _coverResizeProvider(
                  reference.path,
                  boxWidth: width,
                  boxHeight: height,
                  dpr: ratio,
                  assetWidth: reference.asset.width,
                  assetHeight: reference.asset.height,
                  maxDecodeExtent: 480,
                ),
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => Center(
                  child: Icon(
                    Icons.image_not_supported_outlined,
                    size: 18,
                    color: colors.onSurfaceVariant.withValues(alpha: 0.45),
                  ),
                ),
              ),
              if (dimOverlay > 0)
                ColoredBox(color: Colors.black.withValues(alpha: dimOverlay)),
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: frameColor,
                        width: isDark ? 1.0 : 1.5,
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
}

/// Source-anchored transparent modal route that smoothly morphs a folder
/// stack card into a floating rounded glass window and reverses cleanly.
class _FolderWindowRoute<T> extends PageRoute<T> {
  _FolderWindowRoute({
    required this.sourceRect,
    required this.builder,
    required this.reduceMotion,
    super.settings,
  });

  final Rect? sourceRect;
  final WidgetBuilder builder;
  final bool reduceMotion;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => '关闭文件夹';

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 340);

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 240);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) =>
      builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final theme = Theme.of(context);
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final highContrast = MediaQuery.highContrastOf(context);
    final screenSize = MediaQuery.sizeOf(context);

    final baseScrim = isDark
        ? Colors.black.withValues(alpha: 0.58)
        : (isCoffeePaper
            ? theme.colorScheme.scrim.withValues(alpha: 0.28)
            : const Color(0xFF1A2332).withValues(alpha: 0.34));

    final Alignment anchor;
    final Offset startOffset;
    if (sourceRect != null && screenSize.width > 0 && screenSize.height > 0) {
      final center = sourceRect!.center;
      final nx = ((center.dx / screenSize.width) * 2 - 1).clamp(-0.72, 0.72);
      final ny = ((center.dy / screenSize.height) * 2 - 1).clamp(-0.72, 0.72);
      anchor = Alignment(nx, ny);
      startOffset = Offset(
        (center.dx - screenSize.width / 2) * 0.24,
        (center.dy - screenSize.height / 2) * 0.24,
      );
    } else {
      anchor = Alignment.center;
      startOffset = const Offset(0, 26);
    }

    if (reduceMotion) {
      return Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).maybePop(),
            child: ColoredBox(color: baseScrim),
          ),
          child,
        ],
      );
    }

    const forwardCurve = Cubic(0.16, 1.0, 0.30, 1.0);
    const reverseCurve = Curves.easeInCubic;

    return AnimatedBuilder(
      animation: animation,
      builder: (context, innerChild) {
        final raw = animation.value;
        final isReversing = animation.status == AnimationStatus.reverse;
        final curved = (isReversing ? reverseCurve : forwardCurve)
            .transform(raw.clamp(0.0, 1.0));
        final fade = isReversing
            ? Curves.easeOut.transform(raw.clamp(0.0, 1.0))
            : (raw / 0.45).clamp(0.0, 1.0);
        final scale = ui.lerpDouble(0.80, 1.0, curved)!;
        final offset = Offset.lerp(startOffset, Offset.zero, curved)!;
        final blurSigma =
            glass.blurEnabled && !highContrast ? 8.0 * curved : 0.0;

        Widget backdrop = ColoredBox(
          color: baseScrim.withValues(alpha: baseScrim.a * curved),
        );
        if (blurSigma > 0.25) {
          backdrop = BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
            child: backdrop,
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).maybePop(),
              child: backdrop,
            ),
            Opacity(
              opacity: fade,
              child: Transform.translate(
                offset: offset,
                child: Transform.scale(
                  scale: scale,
                  alignment: anchor,
                  child: innerChild,
                ),
              ),
            ),
          ],
        );
      },
      child: child,
    );
  }
}

/// Unified floating window opened when tapping a stacked folder card.
class _FolderWindowSheet extends StatefulWidget {
  const _FolderWindowSheet({
    required this.folderId,
    required this.repository,
    required this.stateListenable,
    required this.progress,
    required this.onCancelDownload,
    required this.resolveFolder,
    required this.resolveItems,
    required this.resolveBusy,
    required this.resolveEditing,
    required this.batchSelectable,
    required this.maxPreciseSelection,
    required this.selection,
    required this.onToggleSelection,
    required this.onClearSelection,
    required this.onApplySelection,
    required this.onOpenPreview,
    required this.onImportToFolder,
    required this.onEditFolder,
    required this.onDeleteFolder,
    required this.onCopyPrompt,
    required this.onMoveReferences,
    required this.onRemoveFromFolder,
    this.initialOrganizing = false,
  });

  final String folderId;
  final CharacterReferenceCatalogRepository repository;
  final Listenable stateListenable;
  final ValueListenable<_Progress?> progress;
  final VoidCallback onCancelDownload;
  final CharacterReferenceFolder? Function() resolveFolder;
  final List<SavedCharacterReference> Function() resolveItems;
  final bool Function() resolveBusy;
  final bool Function() resolveEditing;
  final bool batchSelectable;
  final int? maxPreciseSelection;
  final Set<String> selection;
  final ValueChanged<String> onToggleSelection;
  final VoidCallback onClearSelection;
  final Future<bool> Function(BuildContext actionContext) onApplySelection;
  final Future<bool> Function(
      BuildContext actionContext, CharacterReferenceAsset asset) onOpenPreview;
  final Future<void> Function(BuildContext actionContext) onImportToFolder;
  final Future<void> Function(
      BuildContext actionContext, CharacterReferenceFolder folder) onEditFolder;
  final Future<bool> Function(
      BuildContext actionContext, CharacterReferenceFolder folder)
      onDeleteFolder;
  final Future<void> Function(
      BuildContext actionContext, CharacterReferenceFolder folder) onCopyPrompt;
  final Future<bool> Function(
      BuildContext actionContext, List<String> referenceIds) onMoveReferences;
  final Future<bool> Function(
      BuildContext actionContext, List<String> referenceIds)
      onRemoveFromFolder;
  final bool initialOrganizing;

  @override
  State<_FolderWindowSheet> createState() => _FolderWindowSheetState();
}

class _FolderWindowSheetState extends State<_FolderWindowSheet>
    with TickerProviderStateMixin {
  late bool _organizing = widget.initialOrganizing;
  final _organizeSelection = <String>{};
  bool _promptExpanded = false;
  bool _copiedFeedback = false;
  Timer? _copiedTimer;

  double _dragOffset = 0;
  late final AnimationController _snapController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<double>? _snapAnimation;

  late final AnimationController _entranceController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );

  @override
  void initState() {
    super.initState();
    _entranceController.forward();
  }

  @override
  void dispose() {
    _copiedTimer?.cancel();
    _snapController.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  void _toggleOrganizeMode() {
    setState(() {
      _organizing = !_organizing;
      _organizeSelection.clear();
    });
  }

  void _toggleOrganizePick(String id) {
    setState(() {
      if (!_organizeSelection.remove(id)) {
        _organizeSelection.add(id);
      }
    });
  }

  Future<void> _handleCopyPrompt(CharacterReferenceFolder folder) async {
    await widget.onCopyPrompt(context, folder);
    if (!mounted) return;
    _copiedTimer?.cancel();
    setState(() => _copiedFeedback = true);
    _copiedTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _copiedFeedback = false);
    });
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (widget.resolveEditing()) return;
    final next = _dragOffset + details.delta.dy;
    setState(() {
      _dragOffset = next < 0 ? next * 0.18 : next;
    });
  }

  void _handleDragEnd(DragEndDetails details) {
    if (widget.resolveEditing()) return;
    final velocity = details.primaryVelocity ?? 0;
    if (_dragOffset > 88 || velocity > 520) {
      Navigator.of(context).maybePop();
      return;
    }
    final begin = _dragOffset;
    _snapAnimation = Tween<double>(begin: begin, end: 0).animate(
      CurvedAnimation(parent: _snapController, curve: Curves.easeOutCubic),
    )..addListener(() {
        if (mounted) setState(() => _dragOffset = _snapAnimation!.value);
      });
    _snapController.forward(from: 0);
  }

  Future<void> _handleOpenPreview(CharacterReferenceAsset asset) async {
    final applied = await widget.onOpenPreview(context, asset);
    if (applied && mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _handleApplySelection() async {
    final applied = await widget.onApplySelection(context);
    if (applied && mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(true);
    }
  }

  Future<void> _handleDeleteFolder(CharacterReferenceFolder folder) async {
    final deleted = await widget.onDeleteFolder(context, folder);
    if (deleted && mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(false);
    }
  }

  Future<void> _handleMoveOrganized() async {
    if (_organizeSelection.isEmpty) return;
    final ids = _organizeSelection.toList(growable: false);
    final moved = await widget.onMoveReferences(context, ids);
    if (moved && mounted) {
      setState(() {
        _organizeSelection.clear();
        _organizing = false;
      });
    }
  }

  Future<void> _handleRemoveOrganized() async {
    if (_organizeSelection.isEmpty) return;
    final ids = _organizeSelection.toList(growable: false);
    final removed = await widget.onRemoveFromFolder(context, ids);
    if (removed && mounted) {
      setState(() {
        _organizeSelection.clear();
        _organizing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.stateListenable,
      builder: (context, _) {
        final folder = widget.resolveFolder();
        if (folder == null) {
          return const SizedBox.shrink();
        }
        final items = widget.resolveItems();
        _organizeSelection.retainAll(items.map((e) => e.asset.id));

        final busy = widget.resolveBusy();
        final editing = widget.resolveEditing();
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final glass = FrostedTheme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        final mediaSize = MediaQuery.sizeOf(context);
        final dragScale =
            (1.0 - (_dragOffset.clamp(0.0, 260.0) / 1400.0)).clamp(0.92, 1.0);

        final inFolderSelectedCount = items
            .where((item) => widget.selection.contains(item.asset.id))
            .length;
        final selectable = _organizing || widget.batchSelectable;
        final showOrganizeBar = _organizing && _organizeSelection.isNotEmpty;
        final showApplyBar =
            !_organizing && widget.batchSelectable && widget.selection.isNotEmpty;

        final windowBg = isCoffeePaper
            ? colors.surface.withValues(alpha: glass.blurEnabled ? 0.94 : 1.0)
            : (isDark
                ? const Color(0xFF222226)
                    .withValues(alpha: glass.blurEnabled ? 0.88 : 1.0)
                : colors.surface
                    .withValues(alpha: glass.blurEnabled ? 0.90 : 1.0));
        final highContrast = MediaQuery.highContrastOf(context);
        final blurWindow = glass.blurEnabled && !highContrast;

        final maxHeight = (mediaSize.height * 0.82).clamp(320.0, 760.0);
        final targetWidth = (mediaSize.width * 0.92).clamp(280.0, 468.0);

        return PopScope<bool>(
          canPop: !editing,
          child: SafeArea(
            child: Center(
              child: Transform.translate(
                offset: Offset(0, _dragOffset),
                child: Transform.scale(
                  scale: dragScale,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: targetWidth,
                      maxHeight: maxHeight,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(26),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: isDark ? 0.48 : 0.16,
                            ),
                            blurRadius: 32,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(26),
                        child: BackdropFilter(
                          enabled: blurWindow,
                          filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                          child: Material(
                            key: ValueKey('reference-folder-window-${folder.id}'),
                            color: windowBg,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(26),
                              side: BorderSide(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.14)
                                    : glass.border,
                                width: 1,
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // Drag-to-dismiss header zone
                                GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onVerticalDragUpdate: _handleDragUpdate,
                                  onVerticalDragEnd: _handleDragEnd,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Center(
                                        child: Container(
                                          margin: const EdgeInsets.only(
                                              top: 10, bottom: 4),
                                          width: 36,
                                          height: 4,
                                          decoration: BoxDecoration(
                                            color: colors.onSurfaceVariant
                                                .withValues(alpha: 0.26),
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            16, 4, 12, 10),
                                        child: Row(
                                          children: [
                                            _WindowMiniDeckBadge(
                                              items: items.take(2).toList(),
                                              isDark: isDark,
                                              isCoffeePaper: isCoffeePaper,
                                            ),
                                            const SizedBox(width: 11),
                                            Expanded(
                                              child: LeftToRightReveal(
                                                animation: _entranceController,
                                                start: 0.05,
                                                end: 0.44,
                                                reduceMotion: reduceMotion,
                                                slideDistance: 14,
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      folder.name,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: theme.textTheme
                                                          .titleMedium
                                                          ?.copyWith(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 1.5),
                                                    Text(
                                                      inFolderSelectedCount > 0 &&
                                                              !_organizing
                                                          ? '共 ${items.length} 张 · 已选 $inFolderSelectedCount 张'
                                                          : '共 ${items.length} 张角色参考图',
                                                      style: theme
                                                          .textTheme.bodySmall
                                                          ?.copyWith(
                                                        fontSize: 12,
                                                        color: colors
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                            _WindowHeaderIconButton(
                                              tooltip: '编辑文件夹和角色描述',
                                              icon: Icons.edit_outlined,
                                              onPressed: busy
                                                  ? null
                                                  : () => widget.onEditFolder(
                                                      context, folder),
                                            ),
                                            const SizedBox(width: 4),
                                            _WindowHeaderIconButton(
                                              tooltip: '删除文件夹',
                                              icon:
                                                  Icons.delete_outline_rounded,
                                              color: colors.error
                                                  .withValues(alpha: 0.88),
                                              onPressed: busy
                                                  ? null
                                                  : () => _handleDeleteFolder(
                                                      folder),
                                            ),
                                            const SizedBox(width: 4),
                                            _WindowHeaderIconButton(
                                              tooltip: '关闭文件夹',
                                              icon: Icons.close_rounded,
                                              onPressed: editing
                                                  ? null
                                                  : () => Navigator.of(context)
                                                      .pop(),
                                            ),
                                          ],
                                        ),
                                      ),
                                      // Character description prompt strip
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            16, 0, 16, 10),
                                        child: LeftToRightReveal(
                                          animation: _entranceController,
                                          start: 0.12,
                                          end: 0.52,
                                          reduceMotion: reduceMotion,
                                          slideDistance: 16,
                                          child: _FolderPromptPanel(
                                            prompt: folder.prompt,
                                            expanded: _promptExpanded,
                                            copied: _copiedFeedback,
                                            busy: busy,
                                            reduceMotion: reduceMotion,
                                            onToggleExpand: () => setState(() =>
                                                _promptExpanded =
                                                    !_promptExpanded),
                                            onCopy: () =>
                                                _handleCopyPrompt(folder),
                                            onEdit: () => widget.onEditFolder(
                                                context, folder),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                // Compact action toolbar inside folder window
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 0, 16, 10),
                                  child: LeftToRightReveal(
                                    animation: _entranceController,
                                    start: 0.18,
                                    end: 0.56,
                                    reduceMotion: reduceMotion,
                                    slideDistance: 16,
                                    child: Row(
                                      children: [
                                        _StudioActionChip(
                                          icon: Icons
                                              .add_photo_alternate_outlined,
                                          label: '导入图片',
                                          onTap: busy
                                              ? null
                                              : () => widget
                                                  .onImportToFolder(context),
                                        ),
                                        if (items.isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          _StudioActionChip(
                                            icon: _organizing
                                                ? Icons.close_rounded
                                                : Icons
                                                    .drive_file_move_outlined,
                                            label: _organizing
                                                ? '结束整理'
                                                : '整理图片',
                                            highlighted: _organizing,
                                            onTap: busy
                                                ? null
                                                : _toggleOrganizeMode,
                                          ),
                                        ],
                                        const Spacer(),
                                        if (_organizing)
                                          Text(
                                            '勾选移出或移动',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: colors.primary,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          )
                                        else if (widget.batchSelectable &&
                                            items.isNotEmpty)
                                          Text(
                                            '点选图片使用',
                                            style: theme.textTheme.labelSmall
                                                ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                _ReferenceProgress(
                                  progress: widget.progress,
                                  onCancel: widget.onCancelDownload,
                                ),
                                Divider(
                                  height: 1,
                                  thickness: 1,
                                  color: glass.border,
                                ),
                                // Scrollable photo grid inside window
                                Flexible(
                                  child: items.isEmpty
                                      ? const SingleChildScrollView(
                                          padding: EdgeInsets.symmetric(
                                              vertical: 16),
                                          child: _ReferenceMessage(
                                            icon: Icons
                                                .add_photo_alternate_outlined,
                                            label:
                                                '此文件夹还没有参考图，可点上方「导入图片」直接归入，或从已保存列表中整理移入。',
                                          ),
                                        )
                                      : _buildWindowGrid(
                                          context,
                                          items: items,
                                          selectable: selectable,
                                          busy: busy,
                                          editing: editing,
                                          reduceMotion: reduceMotion,
                                        ),
                                ),
                                // Animated bottom action bar inside window
                                if (reduceMotion)
                                  showOrganizeBar
                                      ? _buildOrganizeBar(
                                          context,
                                          busy: busy,
                                          isCoffeePaper: isCoffeePaper,
                                        )
                                      : showApplyBar
                                          ? _buildApplyBar(
                                              context,
                                              busy: busy,
                                              isCoffeePaper: isCoffeePaper,
                                            )
                                          : const SizedBox.shrink()
                                else
                                  AnimatedSize(
                                    duration:
                                        const Duration(milliseconds: 210),
                                    curve: Curves.easeOutCubic,
                                    alignment: Alignment.topCenter,
                                    child: showOrganizeBar
                                        ? _buildOrganizeBar(
                                            context,
                                            busy: busy,
                                            isCoffeePaper: isCoffeePaper,
                                          )
                                        : showApplyBar
                                            ? _buildApplyBar(
                                                context,
                                                busy: busy,
                                                isCoffeePaper: isCoffeePaper,
                                              )
                                            : const SizedBox.shrink(),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildWindowGrid(
    BuildContext context, {
    required List<SavedCharacterReference> items,
    required bool selectable,
    required bool busy,
    required bool editing,
    required bool reduceMotion,
  }) {
    final textExtra = MediaQuery.textScalerOf(context).scale(28) - 28;
    return GridView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 16),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisExtent: 192 + textExtra,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final saved = items[index];
        final asset = saved.asset;
        final selected = _organizing
            ? _organizeSelection.contains(asset.id)
            : (selectable && widget.selection.contains(asset.id));

        final card = _ReferenceCard(
          key: ValueKey(asset.id),
          repository: widget.repository,
          asset: asset,
          saved: saved,
          showSave: false,
          selectable: selectable,
          selected: selected,
          onOpen: editing || (selectable && busy)
              ? null
              : _organizing
                  ? () => _toggleOrganizePick(asset.id)
                  : selectable
                      ? () => widget.onToggleSelection(asset.id)
                      : () => _handleOpenPreview(asset),
          onPreview: selectable && !editing
              ? () => _handleOpenPreview(asset)
              : null,
          onSave: null,
        );

        if (reduceMotion || index >= 8) return card;
        final row = index ~/ 2;
        final col = index % 2;
        final start = (0.14 + row * 0.10 + col * 0.09).clamp(0.0, 0.58);
        final end = (start + 0.40).clamp(0.0, 1.0);
        return LeftToRightReveal(
          animation: _entranceController,
          start: start,
          end: end,
          reduceMotion: reduceMotion,
          slideDistance: 20,
          child: card,
        );
      },
    );
  }

  Widget _buildApplyBar(
    BuildContext context, {
    required bool busy,
    required bool isCoffeePaper,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final limit = widget.maxPreciseSelection;
    return Container(
      decoration: BoxDecoration(
        color: isCoffeePaper ? colors.surfaceContainerLow : glass.raised,
        border: Border(top: BorderSide(color: glass.border)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
            decoration: BoxDecoration(
              color: glass.field,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: glass.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '已选 ${widget.selection.length} 张',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (limit != null)
                  Text(
                    ' / $limit',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: busy ? null : widget.onClearSelection,
            style: TextButton.styleFrom(
              minimumSize: const Size(40, 38),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              foregroundColor: colors.onSurfaceVariant,
            ),
            child: const Text('清空'),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            onPressed: busy ? null : _handleApplySelection,
            style: FilledButton.styleFrom(
              minimumSize: const Size(44, 38),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              backgroundColor:
                  isCoffeePaper ? colors.onSurface : colors.primary,
              foregroundColor:
                  isCoffeePaper ? colors.surface : colors.onPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.check_rounded, size: 17),
            label: const Text('导入所选'),
          ),
        ],
      ),
    );
  }

  Widget _buildOrganizeBar(
    BuildContext context, {
    required bool busy,
    required bool isCoffeePaper,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: isCoffeePaper ? colors.surfaceContainerLow : glass.raised,
        border: Border(top: BorderSide(color: glass.border)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
            decoration: BoxDecoration(
              color: glass.field,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: glass.border),
            ),
            child: Text(
              '已选 ${_organizeSelection.length} 张',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const Spacer(),
          OutlinedButton(
            onPressed: busy ? null : _handleRemoveOrganized,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(44, 38),
              padding: const EdgeInsets.symmetric(horizontal: 11),
              side: BorderSide(color: glass.border),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            child: const Text('移出文件夹'),
          ),
          const SizedBox(width: 6),
          FilledButton.tonalIcon(
            onPressed: busy ? null : _handleMoveOrganized,
            style: FilledButton.styleFrom(
              minimumSize: const Size(44, 38),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
            ),
            icon: const Icon(Icons.drive_file_move_outlined, size: 17),
            label: const Text('移动'),
          ),
        ],
      ),
    );
  }
}

class _WindowMiniDeckBadge extends StatelessWidget {
  const _WindowMiniDeckBadge({
    required this.items,
    required this.isDark,
    required this.isCoffeePaper,
  });

  final List<SavedCharacterReference> items;
  final bool isDark;
  final bool isCoffeePaper;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    if (items.isEmpty) {
      return Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: glass.field,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: glass.border),
        ),
        child: Icon(
          Icons.folder_rounded,
          size: 20,
          color: isCoffeePaper ? colors.primary : colors.onSurfaceVariant,
        ),
      );
    }

    Widget miniTile(SavedCharacterReference item) => DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.32 : 0.14),
                blurRadius: 4,
                offset: const Offset(0, 1.5),
              ),
            ],
          ),
          child: SizedBox(
            width: 30,
            height: 36,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(7),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: glass.field),
                  Image(
                    image: _coverResizeProvider(
                      item.path,
                      boxWidth: 30,
                      boxHeight: 36,
                      dpr: 3.0,
                      assetWidth: item.asset.width,
                      assetHeight: item.asset.height,
                      maxDecodeExtent: 160,
                    ),
                    fit: BoxFit.cover,
                    alignment: Alignment.topCenter,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => ColoredBox(color: glass.field),
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(7),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.22)
                                : Colors.white,
                            width: 1.2,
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

    return SizedBox(
      width: 42,
      height: 42,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (items.length > 1)
            Transform.translate(
              offset: const Offset(5, -2),
              child: Transform.rotate(
                angle: 0.14,
                child: miniTile(items[1]),
              ),
            ),
          Transform.translate(
            offset: Offset(items.length > 1 ? -3 : 0, 1),
            child: Transform.rotate(
              angle: items.length > 1 ? -0.06 : 0,
              child: miniTile(items[0]),
            ),
          ),
        ],
      ),
    );
  }
}

class _WindowHeaderIconButton extends StatelessWidget {
  const _WindowHeaderIconButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.color,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: 17, color: color ?? colors.onSurfaceVariant),
      style: IconButton.styleFrom(
        minimumSize: const Size(34, 34),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: glass.field,
        side: BorderSide(color: glass.border),
        shape: const CircleBorder(),
      ),
    );
  }
}

class _FolderPromptPanel extends StatelessWidget {
  const _FolderPromptPanel({
    required this.prompt,
    required this.expanded,
    required this.copied,
    required this.busy,
    required this.reduceMotion,
    required this.onToggleExpand,
    required this.onCopy,
    required this.onEdit,
  });

  final String prompt;
  final bool expanded;
  final bool copied;
  final bool busy;
  final bool reduceMotion;
  final VoidCallback onToggleExpand;
  final VoidCallback onCopy;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final trimmed = prompt.trim();

    if (trimmed.isEmpty) {
      return Material(
        color: glass.field,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: glass.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: busy ? null : onEdit,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              children: [
                Icon(Icons.notes_rounded,
                    size: 15, color: colors.onSurfaceVariant),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '添加角色描述提示词，保存后可一键复制',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(Icons.add_rounded,
                    size: 16, color: colors.onSurfaceVariant),
              ],
            ),
          ),
        ),
      );
    }

    final panel = Container(
      decoration: BoxDecoration(
        color: glass.field,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: glass.border),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.notes_rounded, size: 14, color: colors.primary),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '角色描述提示词',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Tooltip(
                message: '复制角色描述提示词',
                child: Material(
                  color: copied ? colors.tertiaryContainer : glass.panel,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                    side: BorderSide(color: glass.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: busy ? null : onCopy,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 4),
                      child: AnimatedSwitcher(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 160),
                        child: Row(
                          key: ValueKey(copied),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              copied
                                  ? Icons.check_rounded
                                  : Icons.copy_rounded,
                              size: 13,
                              color: copied
                                  ? colors.onTertiaryContainer
                                  : colors.primary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              copied ? '已复制' : '复制',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: copied
                                    ? colors.onTertiaryContainer
                                    : colors.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          GestureDetector(
            onTap: onToggleExpand,
            child: Text(
              trimmed,
              maxLines: expanded ? 10 : 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                height: 1.42,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
    if (reduceMotion) return panel;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: panel,
    );
  }
}
