import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:image/image.dart' as img;
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/core/utils/vibe_file_codec.dart';
import 'package:nai_huishi/domain/entities/vibe_encoding.dart';
import 'package:nai_huishi/domain/usecases/manage_vibe_encodings.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/viewmodels/vibe_encoding_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/floating_toast.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';
import 'package:nai_huishi/presentation/widgets/fullscreen_image_preview.dart';
import 'package:nai_huishi/presentation/widgets/left_to_right_reveal.dart';
import 'package:nai_huishi/presentation/widgets/progressive_top_blur.dart';
import 'package:nai_huishi/presentation/widgets/studio_alert_dialog.dart';
import 'package:nai_huishi/presentation/widgets/studio_background.dart';
import 'package:nai_huishi/presentation/widgets/studio_popup_menu.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

enum _VibeSort { newest, title }

enum _VibeHeaderAction { importFile, sortNewest, sortTitle }

enum _VibeCardAction { download, share, rename, delete }

class VibeEncodingLibraryPage extends StatefulWidget {
  const VibeEncodingLibraryPage({
    super.key,
    this.viewModel,
  });

  final VibeEncodingViewModel? viewModel;

  @override
  State<VibeEncodingLibraryPage> createState() =>
      _VibeEncodingLibraryPageState();
}

class _VibeEncodingLibraryPageState extends State<VibeEncodingLibraryPage>
    with TickerProviderStateMixin {
  late final VibeEncodingViewModel _vm;
  final _scrollController = ScrollController();
  final _scrollOffset = ValueNotifier<double>(0.0);
  final _searchController = TextEditingController();
  late final AnimationController _headerEntranceController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  late final AnimationController _gridEntranceController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 440),
  );

  bool _gridRevealed = false;
  bool _busy = false;
  _VibeSort _sort = _VibeSort.newest;
  List<VibeEncoding>? _catalog;
  _VibeSort? _catalogSort;
  List<VibeEncoding> _ordered = const [];
  String? _lastQuery;
  List<VibeEncoding> _matches = const [];

  @override
  void initState() {
    super.initState();
    _vm = widget.viewModel ?? sl<VibeEncodingViewModel>();
    _headerEntranceController.forward();
    unawaited(_vm.load());
    _vm.addListener(_onChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _headerEntranceController.value = 1.0;
      _gridEntranceController.value = 1.0;
    }
    if (!_vm.isLoading && _vm.encodings.isNotEmpty) {
      _maybeTriggerGridReveal();
    }
  }

  void _maybeTriggerGridReveal() {
    if (!mounted || _gridRevealed || _vm.encodings.isEmpty) return;
    _gridRevealed = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _gridEntranceController.value = 1.0;
    } else {
      _gridEntranceController.forward(from: 0.0);
    }
  }

  void _onChanged() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {});
        if (!_vm.isLoading && _vm.encodings.isNotEmpty) {
          _maybeTriggerGridReveal();
        }
      });
      return;
    }
    setState(() {});
    if (!_vm.isLoading && _vm.encodings.isNotEmpty) {
      _maybeTriggerGridReveal();
    }
  }

  void _updateScrollOffset(double pixels) {
    final next = pixels.clamp(0.0, ProgressiveTopBlur.fullBlurOffset);
    if (_scrollOffset.value == next) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scrollController.hasClients) {
          _updateScrollOffset(_scrollController.offset);
        }
      });
      return;
    }
    _scrollOffset.value = next;
  }

  @override
  void dispose() {
    _vm.removeListener(_onChanged);
    _scrollController.dispose();
    _scrollOffset.dispose();
    _searchController.dispose();
    _headerEntranceController.dispose();
    _gridEntranceController.dispose();
    super.dispose();
  }

  List<VibeEncoding> _visibleEncodings() {
    if (!identical(_catalog, _vm.encodings) || _catalogSort != _sort) {
      _catalog = _vm.encodings;
      _catalogSort = _sort;
      _lastQuery = null;
      _ordered = _vm.encodings;
      if (_sort == _VibeSort.title) {
        _ordered = List.of(_ordered)
          ..sort((a, b) =>
              a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      } else {
        // SQLite already returns newest first. Only sort unsorted sources.
        for (var i = 1; i < _ordered.length; i++) {
          if (_ordered[i].updatedAt.isAfter(_ordered[i - 1].updatedAt)) {
            _ordered = List.of(_ordered)
              ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
            break;
          }
        }
      }
    }
    final keyword = _searchController.text.trim().toLowerCase();
    if (_lastQuery == keyword) return _matches;
    _lastQuery = keyword;
    if (keyword.isEmpty) return _matches = _ordered;
    final terms = keyword.split(RegExp(r'\s+'));
    return _matches = _ordered.where((encoding) {
      final model = encoding.encodedModel ?? '';
      final badge = _shortModelBadge(encoding.encodedModel);
      final haystack =
          '${encoding.title} $model $badge ${_fullModelLabel(encoding.encodedModel)}'
              .toLowerCase();
      return terms.every(haystack.contains);
    }).toList(growable: false);
  }

  Future<void> _rename(
    VibeEncoding encoding, {
    BuildContext? actionContext,
  }) async {
    final hostContext = actionContext ?? context;
    var draft = encoding.title;
    final title = await showStudioAlertDialog<String>(
      context: hostContext,
      builder: (dialogContext) => StudioAlertDialog(
        title: const Text('重命名氛围编码'),
        content: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextFormField(
              initialValue: draft,
              autofocus: true,
              onChanged: (value) => draft = value,
              onFieldSubmitted: (value) =>
                  Navigator.pop(dialogContext, value.trim()),
            ),
          ),
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.pop(dialogContext, draft.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty || encoding.id == null) return;
    await _vm.updateTitle(encoding, title);
    if (mounted && hostContext.mounted) {
      showFloatingToast(hostContext, '已更新编码名称');
    }
  }

  Future<bool> _delete(
    VibeEncoding encoding, {
    BuildContext? actionContext,
  }) async {
    if (encoding.id == null) return false;
    final hostContext = actionContext ?? context;
    final confirmed = await showStudioAlertDialog<bool>(
      context: hostContext,
      builder: (dialogContext) => StudioAlertDialog(
        title: const Text('删除氛围编码？'),
        content: const Text('只会删除本地保存的编码和缩略图，不会删除相册原图。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return false;
    await _vm.delete(encoding.id!);
    if (hostContext.mounted) {
      showFloatingToast(
        hostContext,
        '已删除氛围编码',
        icon: CupertinoIcons.delete,
      );
    }
    return true;
  }

  Future<void> _transfer(
    VibeEncoding encoding, {
    required bool share,
    BuildContext? actionContext,
  }) async {
    if (_busy || encoding.id == null) return;
    final hostContext = actionContext ?? context;
    setState(() => _busy = true);
    try {
      final full = await sl<ManageVibeEncodingsUseCase>().getById(encoding.id!);
      if (full == null) throw StateError('编码已不存在');
      final bytes = await compute(VibeFileCodec.encode, full);
      final name =
          '${encoding.title.replaceAll(RegExp(r'[<>:"/\\|?*]'), '_')}.naiv4vibe';
      if (share) {
        final folder =
            await (await getTemporaryDirectory()).createTemp('vibe_share_');
        final file = File('${folder.path}/$name');
        await file.writeAsBytes(bytes, flush: true);
        if (!mounted) return;
        final box = context.findRenderObject() as RenderBox?;
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'application/octet-stream')],
          sharePositionOrigin:
              box == null ? null : box.localToGlobal(Offset.zero) & box.size,
        );
      } else {
        final path = await FilePicker.platform
            .saveFile(fileName: name, bytes: bytes, type: FileType.any);
        if (path != null) {
          if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
            await File(path).writeAsBytes(bytes, flush: true);
          }
          if (mounted && hostContext.mounted) {
            showFloatingToast(hostContext, '已保存 Vibe 文件');
          }
        }
      }
    } catch (error) {
      if (mounted && hostContext.mounted) {
        showFloatingToast(hostContext, '导出失败：$error');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _busy = true);
    Directory? temporary;
    try {
      final picked = await FilePicker.platform.pickFiles(type: FileType.any);
      if (picked == null) return;
      final file = picked.files.single;
      if (file.size > 100 * 1024 * 1024) {
        throw const FormatException('文件过大，最多 100 MB');
      }
      final entries = file.bytes != null
          ? await compute(VibeFileCodec.decode, file.bytes!)
          : await compute(VibeFileCodec.decodeFile, file.path!);
      temporary =
          await (await getTemporaryDirectory()).createTemp('vibe_import_');
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i];
        final preview = File('${temporary.path}/$i.png');
        await preview.writeAsBytes(
          entry.thumbnail ??
              Uint8List.fromList(
                img.encodePng(img.Image(width: 32, height: 32)),
              ),
        );
        await sl<ManageVibeEncodingsUseCase>().createFromEncoding(
          title: entry.title,
          encodedVibe: entry.encoding,
          sourceImagePath: preview.path,
          encodedModel: entry.model,
          informationExtracted: entry.information,
        );
      }
      await _vm.load();
      if (mounted) {
        showFloatingToast(context, '已导入 ${entries.length} 条编码，无需重新编码');
      }
    } catch (error) {
      if (mounted) showFloatingToast(context, '导入失败：$error');
    } finally {
      if (temporary != null) await temporary.delete(recursive: true);
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openDetail(
    VibeEncoding encoding, {
    Rect? sourceRect,
  }) async {
    if (_busy || ModalRoute.of(context)?.isCurrent != true) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    await Navigator.of(context).push<void>(
      _VibeDetailWindowRoute<void>(
        sourceRect: sourceRect,
        reduceMotion: reduceMotion,
        settings: const RouteSettings(name: '/vibe-encoding-detail'),
        builder: (detailContext) => _VibeDetailWindow(
          initialEncoding: encoding,
          vm: _vm,
          busy: _busy,
          onDownload: (current) =>
              _transfer(current, share: false, actionContext: detailContext),
          onShare: (current) =>
              _transfer(current, share: true, actionContext: detailContext),
          onRename: (current) =>
              _rename(current, actionContext: detailContext),
          onDelete: (current) async {
            final deleted =
                await _delete(current, actionContext: detailContext);
            if (deleted &&
                detailContext.mounted &&
                ModalRoute.of(detailContext)?.isCurrent == true) {
              Navigator.of(detailContext).pop();
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final overlayStyle = theme.appBarTheme.systemOverlayStyle ??
        (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
            .copyWith(statusBarColor: Colors.transparent);
    final topPadding = MediaQuery.paddingOf(context).top;
    final headerHeight = topPadding + 56.0;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final visible = _visibleEncodings();
    final hasAnyEncodings = _vm.encodings.isNotEmpty;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: Stack(
          children: [
            const Positioned.fill(child: StudioBackground()),
            Scaffold(
              backgroundColor: Colors.transparent,
              body: Stack(
                fit: StackFit.expand,
                children: [
                  NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.depth == 0 &&
                          notification.metrics.axis == Axis.vertical) {
                        _updateScrollOffset(notification.metrics.pixels);
                      }
                      return false;
                    },
                    child: BackdropGroup(
                      child: CustomScrollView(
                        controller: _scrollController,
                        primary: false,
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        slivers: [
                          SliverToBoxAdapter(
                            child: _buildHeaderControls(
                              context,
                              topInset: headerHeight,
                              visibleCount: visible.length,
                              totalCount: _vm.encodings.length,
                              reduceMotion: reduceMotion,
                            ),
                          ),
                          if ((_vm.isLoading && hasAnyEncodings) || _busy)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(16, 2, 16, 6),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: const LinearProgressIndicator(
                                    minHeight: 3,
                                  ),
                                ),
                              ),
                            ),
                          if (_vm.isLoading && !hasAnyEncodings)
                            const SliverFillRemaining(
                              hasScrollBody: false,
                              child: Center(
                                child: CupertinoActivityIndicator(radius: 13),
                              ),
                            )
                          else if (_vm.error != null && !hasAnyEncodings)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: _VibeErrorCard(
                                message: _vm.error!,
                                onRetry: _vm.load,
                              ),
                            )
                          else if (visible.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: hasAnyEncodings
                                  ? _VibeFilteredEmptyCard(
                                      onClear: () => setState(
                                        _searchController.clear,
                                      ),
                                    )
                                  : _VibeEmptyStateCard(
                                      busy: _busy,
                                      onImport: _import,
                                    ),
                            )
                          else
                            _buildGrid(context, visible, reduceMotion),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: headerHeight + 36,
                    child: ProgressiveTopBlur(
                      key: const ValueKey('vibe-top-blur'),
                      scrollOffset: _scrollOffset,
                    ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                        child: BackdropGroup(
                          child: SizedBox(
                            height: 44,
                            child: Row(
                              children: [
                                TopBarGlassIconButton(
                                  tooltip: '返回',
                                  icon: Icons.arrow_back_rounded,
                                  onPressed: _busy
                                      ? null
                                      : () => Navigator.of(context).maybePop(),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _VibeHeaderTitlePill(
                                    count: _vm.encodings.length,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                TopBarGlassIconButton(
                                  tooltip: '导入 .naiv4vibe',
                                  icon: Icons.file_upload_outlined,
                                  onPressed: _busy ? null : _import,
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
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderControls(
    BuildContext context, {
    required double topInset,
    required int visibleCount,
    required int totalCount,
    required bool reduceMotion,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final keyword = _searchController.text.trim();
    final sortLabel = switch (_sort) {
      _VibeSort.newest => '按最近更新',
      _VibeSort.title => '按名称排序',
    };

    return Padding(
      padding: EdgeInsets.fromLTRB(16, topInset + 6, 16, 6),
      child: LeftToRightReveal(
        animation: _headerEntranceController,
        start: 0.0,
        end: 0.72,
        reduceMotion: reduceMotion,
        slideDistance: 16,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('vibe-library-search'),
                    controller: _searchController,
                    onChanged: (_) => setState(() {}),
                    textInputAction: TextInputAction.search,
                    style: theme.textTheme.bodyMedium,
                    decoration: InputDecoration(
                      hintText: '搜索 Vibe 编码名称或模型',
                      hintStyle: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: glass.field,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: glass.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(
                          color: colors.primary,
                          width: 1.2,
                        ),
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 20,
                        color: colors.onSurfaceVariant,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 38,
                      ),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清除搜索',
                              onPressed: () =>
                                  setState(_searchController.clear),
                              icon: const Icon(Icons.close_rounded, size: 18),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(36, 36),
                                padding: EdgeInsets.zero,
                              ),
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _VibeActionsMenuButton(
                  key: const ValueKey('vibe-library-actions-menu'),
                  enabled: !_busy,
                  sort: _sort,
                  onSelected: (action) {
                    switch (action) {
                      case _VibeHeaderAction.importFile:
                        unawaited(_import());
                      case _VibeHeaderAction.sortNewest:
                        setState(() => _sort = _VibeSort.newest);
                      case _VibeHeaderAction.sortTitle:
                        setState(() => _sort = _VibeSort.title);
                    }
                  },
                ),
              ],
            ),
            if (totalCount > 0) ...[
              const SizedBox(height: 9),
              Row(
                children: [
                  Text(
                    keyword.isEmpty
                        ? '共 $visibleCount 个氛围编码'
                        : '筛选结果 $visibleCount / $totalCount',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    sortLabel,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildGrid(
    BuildContext context,
    List<VibeEncoding> items,
    bool reduceMotion,
  ) {
    final textExtra = MediaQuery.textScalerOf(context).scale(28) - 28;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(16, 6, 16, 24 + bottomPad),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 198,
          mainAxisExtent: 226 + textExtra,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: items.length,
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final index = items.indexWhere(
            (e) => 'vibe-card-${e.id ?? e.title}' == key.value,
          );
          return index < 0 ? null : index;
        },
        itemBuilder: (context, index) {
          final encoding = items[index];
          final card = _VibeEncodingCard(
            key: ValueKey('vibe-card-${encoding.id ?? encoding.title}'),
            encoding: encoding,
            onOpen: _busy
                ? null
                : (rect) => _openDetail(encoding, sourceRect: rect),
            onRename: () => _rename(encoding),
            onDelete: () => _delete(encoding),
            onDownload:
                _busy ? null : () => _transfer(encoding, share: false),
            onShare: _busy ? null : () => _transfer(encoding, share: true),
          );
          return LeftToRightReveal.gridItem(
            animation: _gridEntranceController,
            index: index,
            reduceMotion: reduceMotion,
            slideDistance: 20,
            child: card,
          );
        },
      ),
    );
  }
}

class _VibeHeaderTitlePill extends StatelessWidget {
  const _VibeHeaderTitlePill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final highContrast = MediaQuery.highContrastOf(context);
    final blurEnabled = glass.blurEnabled && !highContrast;

    final trackColor = isDark
        ? Color.fromRGBO(36, 36, 40, blurEnabled ? 0.72 : 0.92)
        : (isCoffeePaper
            ? colors.surface.withValues(alpha: blurEnabled ? 0.88 : 0.98)
            : Colors.white.withValues(alpha: blurEnabled ? 0.76 : 0.94));
    final borderColor =
        isDark ? Colors.white.withValues(alpha: 0.14) : glass.border;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter.grouped(
        enabled: blurEnabled,
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                CupertinoIcons.waveform,
                size: 16,
                color: isCoffeePaper ? colors.primary : colors.onSurface,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'Vibe 编码库',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: isCoffeePaper
                        ? colors.primaryContainer
                        : colors.primary.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$count',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: isCoffeePaper
                          ? colors.onPrimaryContainer
                          : colors.onSurface,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _VibeActionsMenuButton extends StatelessWidget {
  const _VibeActionsMenuButton({
    super.key,
    required this.enabled,
    required this.sort,
    required this.onSelected,
  });

  final bool enabled;
  final _VibeSort sort;
  final ValueChanged<_VibeHeaderAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return StudioPopupMenuButton<_VibeHeaderAction>(
      tooltip: '功能与排序',
      enabled: enabled,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(14),
      color: isDark ? colors.surfaceContainerHigh : colors.surface,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: glass.border),
      ),
      onSelected: onSelected,
      itemBuilder: (menuContext) => [
        StudioPopupMenuItem<_VibeHeaderAction>(
          value: _VibeHeaderAction.importFile,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.file_upload_outlined,
                size: 18,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              const Text('导入 .naiv4vibe'),
            ],
          ),
        ),
        studioPopupMenuDivider,
        StudioPopupMenuItem<_VibeHeaderAction>(
          value: _VibeHeaderAction.sortNewest,
          selected: sort == _VibeSort.newest,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 18,
                color: sort == _VibeSort.newest
                    ? colors.primary
                    : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              const Text('按最近更新'),
              if (sort == _VibeSort.newest) ...[
                const SizedBox(width: 10),
                Icon(Icons.check_rounded, size: 16, color: colors.primary),
              ],
            ],
          ),
        ),
        StudioPopupMenuItem<_VibeHeaderAction>(
          value: _VibeHeaderAction.sortTitle,
          selected: sort == _VibeSort.title,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.sort_by_alpha_rounded,
                size: 18,
                color: sort == _VibeSort.title
                    ? colors.primary
                    : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              const Text('按名称排序'),
              if (sort == _VibeSort.title) ...[
                const SizedBox(width: 10),
                Icon(Icons.check_rounded, size: 16, color: colors.primary),
              ],
            ],
          ),
        ),
      ],
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: enabled ? glass.field : glass.field.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: glass.border),
        ),
        alignment: Alignment.center,
        child: Icon(
          Icons.tune_rounded,
          size: 20,
          color: enabled
              ? colors.onSurfaceVariant
              : colors.onSurfaceVariant.withValues(alpha: 0.38),
        ),
      ),
    );
  }
}

class _VibeEncodingCard extends StatefulWidget {
  const _VibeEncodingCard({
    super.key,
    required this.encoding,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
    this.onDownload,
    this.onShare,
  });

  final VibeEncoding encoding;
  final void Function(Rect? sourceRect)? onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback? onDownload;
  final VoidCallback? onShare;

  @override
  State<_VibeEncodingCard> createState() => _VibeEncodingCardState();
}

class _VibeEncodingCardState extends State<_VibeEncodingCard> {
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
    final enabled = widget.onOpen != null;
    final duration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 150);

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

    final badgeLabel = _shortModelBadge(widget.encoding.encodedModel);
    final badgeTextColor = isDark
        ? Colors.white.withValues(alpha: 0.86)
        : colors.onSurfaceVariant;

    return Semantics(
      button: true,
      enabled: enabled,
      label: '${widget.encoding.title}，氛围编码，模型 $badgeLabel',
      child: AnimatedScale(
        scale: _pressed && enabled ? 0.972 : 1.0,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: KeyedSubtree(
          key: _cardKey,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: highContrast
                  ? null
                  : [
                      BoxShadow(
                        color: (isDark ? Colors.black : colors.shadow)
                            .withValues(
                          alpha: isDark
                              ? 0.42
                              : (isCoffeePaper ? 0.08 : 0.12),
                        ),
                        blurRadius: 18,
                        spreadRadius: -2,
                        offset: const Offset(0, 8),
                      ),
                      BoxShadow(
                        color: (isDark ? Colors.black : colors.shadow)
                            .withValues(
                          alpha: isDark ? 0.24 : 0.04,
                        ),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              // The library background is a solid colour or a soft gradient.
              // Keep its glass tint without filtering it again for each tile.
              child: RepaintBoundary(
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
                                    const EdgeInsets.fromLTRB(12, 34, 12, 6),
                                child: _VibeFramedThumbnail(
                                  thumbnailPath: widget.encoding.thumbnailPath,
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
                                    CupertinoIcons.waveform,
                                    size: 14,
                                    color: isCoffeePaper
                                        ? colors.primary
                                        : colors.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      widget.encoding.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          theme.textTheme.titleSmall?.copyWith(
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
                      Positioned(
                        top: 10,
                        left: 11,
                        child: IgnorePointer(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                CupertinoIcons.waveform,
                                size: 13,
                                color: badgeTextColor,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                badgeLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: badgeTextColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: StudioPopupMenuButton<_VibeCardAction>(
                          key: ValueKey(
                            'vibe-card-menu-${widget.encoding.id ?? widget.encoding.title}',
                          ),
                          tooltip: '编码操作',
                          position: PopupMenuPosition.under,
                          offset: const Offset(0, 4),
                          padding: EdgeInsets.zero,
                          borderRadius: BorderRadius.circular(999),
                          color: isDark
                              ? colors.surfaceContainerHigh
                              : colors.surface,
                          elevation: 4,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(color: glass.border),
                          ),
                          onSelected: (action) {
                            switch (action) {
                              case _VibeCardAction.download:
                                widget.onDownload?.call();
                              case _VibeCardAction.share:
                                widget.onShare?.call();
                              case _VibeCardAction.rename:
                                widget.onRename();
                              case _VibeCardAction.delete:
                                widget.onDelete();
                            }
                          },
                          itemBuilder: (menuContext) => [
                            StudioPopupMenuItem<_VibeCardAction>(
                              value: _VibeCardAction.download,
                              enabled: widget.onDownload != null,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.download_rounded,
                                    size: 17,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 10),
                                  const Text('下载 .naiv4vibe'),
                                ],
                              ),
                            ),
                            StudioPopupMenuItem<_VibeCardAction>(
                              value: _VibeCardAction.share,
                              enabled: widget.onShare != null,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.share_outlined,
                                    size: 17,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 10),
                                  const Text('分享到其它应用'),
                                ],
                              ),
                            ),
                            StudioPopupMenuItem<_VibeCardAction>(
                              value: _VibeCardAction.rename,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.edit_outlined,
                                    size: 17,
                                    color: colors.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 10),
                                  const Text('重命名'),
                                ],
                              ),
                            ),
                            studioPopupMenuDivider,
                            StudioPopupMenuItem<_VibeCardAction>(
                              value: _VibeCardAction.delete,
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
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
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

class _VibeFramedThumbnail extends StatelessWidget {
  const _VibeFramedThumbnail({
    required this.thumbnailPath,
    required this.fanned,
    required this.reduceMotion,
    required this.isDark,
    required this.isCoffeePaper,
  });

  final String thumbnailPath;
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

    final frameBorderColor = isDark
        ? Colors.white.withValues(alpha: 0.22)
        : (isCoffeePaper
            ? const Color(0xFFFFFFFF)
            : Colors.white.withValues(alpha: 0.96));

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = (constraints.maxWidth * 0.84).clamp(64.0, 148.0);
        final h = (constraints.maxHeight * 0.90).clamp(64.0, 148.0);
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final decodeSize = ((w > h ? w : h) * dpr * 1.25).ceil().clamp(96, 512);

        final backMatrix = Matrix4.identity()
          ..translateByDouble(fanned ? 9.0 : 6.0, fanned ? -3.0 : -1.0, 0, 1)
          ..rotateZ(fanned ? 0.095 : 0.065)
          ..scaleByDouble(0.94, 0.94, 1, 1);

        return Center(
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                transformAlignment: Alignment.center,
                transform: backMatrix,
                width: w,
                height: h,
                decoration: BoxDecoration(
                  color: isDark
                      ? colors.surfaceContainerHigh.withValues(alpha: 0.68)
                      : colors.surface.withValues(alpha: 0.82),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: glass.border, width: 1.0),
                  boxShadow: [
                    BoxShadow(
                      color:
                          Colors.black.withValues(alpha: isDark ? 0.22 : 0.06),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  boxShadow: [
                    BoxShadow(
                      color: (isDark ? Colors.black : colors.shadow).withValues(
                        alpha: isDark ? 0.38 : 0.14,
                      ),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: SizedBox(
                  width: w,
                  height: h,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: glass.field),
                        Image(
                          image: ResizeImage(
                            FileImage(File(thumbnailPath)),
                            width: decodeSize,
                            height: decodeSize,
                            policy: ResizeImagePolicy.fit,
                          ),
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                          gaplessPlayback: true,
                          errorBuilder: (_, __, ___) => Center(
                            child: Icon(
                              CupertinoIcons.photo,
                              size: 24,
                              color: colors.onSurfaceVariant
                                  .withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(13),
                                border: Border.all(
                                  color: frameBorderColor,
                                  width: isDark ? 1.0 : 1.4,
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
            ],
          ),
        );
      },
    );
  }
}

class _VibeEmptyStateCard extends StatelessWidget {
  const _VibeEmptyStateCard({
    required this.busy,
    required this.onImport,
  });

  final bool busy;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: FrostedSurface(
            radius: 22,
            topHighlight: true,
            shadows: FrostedSurface.cardShadows(context, subtle: true),
            padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: glass.field,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: glass.border),
                  ),
                  child: Icon(
                    CupertinoIcons.waveform,
                    size: 26,
                    color: isCoffeePaper ? colors.primary : colors.onSurface,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  '暂无已保存的氛围编码',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '首次使用本地氛围参考图完成编码后，会自动出现在这里。也可以直接导入 .naiv4vibe 编码文件。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    height: 1.5,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: busy ? null : onImport,
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        isCoffeePaper ? colors.onSurface : colors.primary,
                    foregroundColor:
                        isCoffeePaper ? colors.surface : colors.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  label: const Text('导入 .naiv4vibe'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _VibeFilteredEmptyCard extends StatelessWidget {
  const _VibeFilteredEmptyCard({required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: FrostedSurface(
          radius: 20,
          shadows: FrostedSurface.cardShadows(context, subtle: true),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 28,
                color: colors.onSurfaceVariant,
              ),
              const SizedBox(height: 10),
              Text(
                '没有匹配的氛围编码',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: onClear,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: glass.border),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                ),
                child: const Text('清除搜索'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _VibeErrorCard extends StatelessWidget {
  const _VibeErrorCard({
    required this.message,
    required this.onRetry,
  });

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: FrostedSurface(
          radius: 20,
          shadows: FrostedSurface.cardShadows(context, subtle: true),
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 28, color: colors.error),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  height: 1.5,
                  color: colors.error,
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.tonal(
                onPressed: onRetry,
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Source-anchored transparent modal route that smoothly morphs a Vibe card into
/// a floating frosted-glass detail window.
class _VibeDetailWindowRoute<T> extends PageRoute<T> {
  _VibeDetailWindowRoute({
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
  String? get barrierLabel => '关闭详情';

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 320);

  @override
  Duration get reverseTransitionDuration =>
      reduceMotion ? Duration.zero : const Duration(milliseconds: 230);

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

class _VibeDetailWindow extends StatefulWidget {
  const _VibeDetailWindow({
    required this.initialEncoding,
    required this.vm,
    required this.busy,
    required this.onDownload,
    required this.onShare,
    required this.onRename,
    required this.onDelete,
  });

  final VibeEncoding initialEncoding;
  final VibeEncodingViewModel vm;
  final bool busy;
  final Future<void> Function(VibeEncoding encoding) onDownload;
  final Future<void> Function(VibeEncoding encoding) onShare;
  final Future<void> Function(VibeEncoding encoding) onRename;
  final Future<void> Function(VibeEncoding encoding) onDelete;

  @override
  State<_VibeDetailWindow> createState() => _VibeDetailWindowState();
}

class _VibeDetailWindowState extends State<_VibeDetailWindow>
    with TickerProviderStateMixin {
  late final _dragOffset = AnimationController.unbounded(vsync: this);

  late final AnimationController _entranceController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
  );

  @override
  void initState() {
    super.initState();
    _entranceController.forward();
  }

  @override
  void dispose() {
    _dragOffset.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final next = _dragOffset.value + details.delta.dy;
    _dragOffset.value = next < 0 ? next * 0.18 : next;
  }

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_dragOffset.value > 88 || velocity > 520) {
      Navigator.of(context).maybePop();
      return;
    }
    _snapBack();
  }

  void _snapBack() {
    _dragOffset.animateTo(0,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic);
  }

  VibeEncoding _resolveCurrent() {
    final id = widget.initialEncoding.id;
    if (id == null) return widget.initialEncoding;
    for (final item in widget.vm.encodings) {
      if (item.id == id) return item;
    }
    return widget.initialEncoding;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.vm,
      builder: (context, _) {
        final current = _resolveCurrent();
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final glass = FrostedTheme.of(context);
        final isDark = theme.brightness == Brightness.dark;
        final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
        final highContrast = MediaQuery.highContrastOf(context);
        final blurWindow = glass.blurEnabled && !highContrast;
        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        final mediaSize = MediaQuery.sizeOf(context);

        final windowBg = isCoffeePaper
            ? colors.surface.withValues(alpha: glass.blurEnabled ? 0.94 : 1.0)
            : (isDark
                ? const Color(0xFF222226)
                    .withValues(alpha: glass.blurEnabled ? 0.88 : 1.0)
                : colors.surface
                    .withValues(alpha: glass.blurEnabled ? 0.90 : 1.0));

        final maxHeight = (mediaSize.height * 0.82).clamp(320.0, 740.0);
        final targetWidth = (mediaSize.width * 0.92).clamp(280.0, 448.0);
        final fullModel = _fullModelLabel(current.encodedModel);

        return SafeArea(
          child: Center(
            child: AnimatedBuilder(
              animation: _dragOffset,
              builder: (context, child) {
                final dy = _dragOffset.value;
                final scale = (1 - dy / 1400).clamp(0.92, 1.0);
                return Transform.translate(
                  offset: Offset(0, dy),
                  child: Transform.scale(scale: scale, child: child),
                );
              },
              child: RepaintBoundary(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: targetWidth,
                    maxHeight: maxHeight,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(26),
                      boxShadow: highContrast
                          ? null
                          : [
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
                          key: ValueKey(
                            'vibe-detail-window-${current.id ?? current.title}',
                          ),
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
                              GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onVerticalDragUpdate: _handleDragUpdate,
                                onVerticalDragEnd: _handleDragEnd,
                                onVerticalDragCancel: _snapBack,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Center(
                                      child: Container(
                                        margin: const EdgeInsets.only(
                                          top: 10,
                                          bottom: 4,
                                        ),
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
                                        16,
                                        4,
                                        12,
                                        12,
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 40,
                                            height: 40,
                                            decoration: BoxDecoration(
                                              color: glass.field,
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              border: Border.all(
                                                color: glass.border,
                                              ),
                                            ),
                                            child: Icon(
                                              CupertinoIcons.waveform,
                                              size: 20,
                                              color: isCoffeePaper
                                                  ? colors.primary
                                                  : colors.onSurface,
                                            ),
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
                                                    current.title,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: theme
                                                        .textTheme.titleMedium
                                                        ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.w700,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 1.5),
                                                  Text(
                                                    fullModel,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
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
                                          IconButton(
                                            tooltip: '关闭详情',
                                            onPressed: () =>
                                                Navigator.of(context).pop(),
                                            icon: Icon(
                                              Icons.close_rounded,
                                              size: 17,
                                              color: colors.onSurfaceVariant,
                                            ),
                                            style: IconButton.styleFrom(
                                              minimumSize: const Size(34, 34),
                                              padding: EdgeInsets.zero,
                                              tapTargetSize:
                                                  MaterialTapTargetSize
                                                      .shrinkWrap,
                                              backgroundColor: glass.field,
                                              side: BorderSide(
                                                color: glass.border,
                                              ),
                                              shape: const CircleBorder(),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Divider(
                                height: 1,
                                thickness: 1,
                                color: glass.border,
                              ),
                              Flexible(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    14,
                                    16,
                                    16,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(18),
                                          boxShadow: highContrast
                                              ? null
                                              : [
                                                  BoxShadow(
                                                    color: (isDark
                                                            ? Colors.black
                                                            : colors.shadow)
                                                        .withValues(
                                                      alpha:
                                                          isDark ? 0.34 : 0.12,
                                                    ),
                                                    blurRadius: 16,
                                                    offset: const Offset(0, 6),
                                                  ),
                                                ],
                                        ),
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(18),
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              minHeight: 160,
                                              maxHeight: 280,
                                            ),
                                            child: Material(
                                              color: glass.stage,
                                              child: InkWell(
                                                onTap: () =>
                                                    showFullscreenImagePreview(
                                                  context,
                                                  imagePath:
                                                      current.thumbnailPath,
                                                ),
                                                child: Stack(
                                                  fit: StackFit.passthrough,
                                                  children: [
                                                    Image.file(
                                                      File(
                                                          current.thumbnailPath),
                                                      fit: BoxFit.cover,
                                                      alignment:
                                                          Alignment.topCenter,
                                                      errorBuilder:
                                                          (_, __, ___) =>
                                                              SizedBox(
                                                        height: 180,
                                                        child: Center(
                                                          child: Icon(
                                                            CupertinoIcons
                                                                .photo,
                                                            size: 32,
                                                            color: colors
                                                                .onSurfaceVariant,
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    Positioned.fill(
                                                      child: IgnorePointer(
                                                        child: DecoratedBox(
                                                          decoration:
                                                              BoxDecoration(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        18),
                                                            border: Border.all(
                                                              color: isDark
                                                                  ? Colors.white
                                                                      .withValues(
                                                                          alpha:
                                                                              0.14)
                                                                  : glass
                                                                      .border,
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
                                      const SizedBox(height: 12),
                                      LeftToRightReveal(
                                        animation: _entranceController,
                                        start: 0.12,
                                        end: 0.52,
                                        reduceMotion: reduceMotion,
                                        slideDistance: 16,
                                        child: Wrap(
                                          spacing: 8,
                                          runSpacing: 6,
                                          children: [
                                            _VibeMetadataPill(
                                              icon: CupertinoIcons.waveform,
                                              label: fullModel,
                                              accent: true,
                                            ),
                                            _VibeMetadataPill(
                                              icon: Icons.tune_rounded,
                                              label:
                                                  '信息提取 ${current.informationExtracted.toStringAsFixed(2)}',
                                            ),
                                            _VibeMetadataPill(
                                              icon: Icons.schedule_rounded,
                                              label: _formatDate(
                                                  current.updatedAt),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      LeftToRightReveal(
                                        animation: _entranceController,
                                        start: 0.18,
                                        end: 0.58,
                                        reduceMotion: reduceMotion,
                                        slideDistance: 16,
                                        child: Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            FilledButton.icon(
                                              onPressed: widget.busy
                                                  ? null
                                                  : () => widget
                                                      .onDownload(current),
                                              style: FilledButton.styleFrom(
                                                minimumSize:
                                                    const Size(44, 42),
                                                backgroundColor: isCoffeePaper
                                                    ? colors.onSurface
                                                    : colors.primary,
                                                foregroundColor: isCoffeePaper
                                                    ? colors.surface
                                                    : colors.onPrimary,
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.download_rounded,
                                                size: 18,
                                              ),
                                              label:
                                                  const Text('下载 .naiv4vibe'),
                                            ),
                                            FilledButton.tonalIcon(
                                              onPressed: widget.busy
                                                  ? null
                                                  : () =>
                                                      widget.onShare(current),
                                              style: FilledButton.styleFrom(
                                                minimumSize:
                                                    const Size(44, 42),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.share_outlined,
                                                size: 18,
                                              ),
                                              label: const Text('分享'),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: widget.busy
                                                  ? null
                                                  : () =>
                                                      widget.onRename(current),
                                              style: OutlinedButton.styleFrom(
                                                minimumSize:
                                                    const Size(44, 42),
                                                side: BorderSide(
                                                  color: glass.border,
                                                ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 17,
                                              ),
                                              label: const Text('重命名'),
                                            ),
                                            OutlinedButton.icon(
                                              onPressed: widget.busy
                                                  ? null
                                                  : () =>
                                                      widget.onDelete(current),
                                              style: OutlinedButton.styleFrom(
                                                minimumSize:
                                                    const Size(44, 42),
                                                foregroundColor: colors.error,
                                                side: BorderSide(
                                                  color: colors.error
                                                      .withValues(alpha: 0.35),
                                                ),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(12),
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.delete_outline_rounded,
                                                size: 18,
                                              ),
                                              label: const Text('删除'),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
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
            ),
          ),
        );
      },
    );
  }
}

class _VibeMetadataPill extends StatelessWidget {
  const _VibeMetadataPill({
    required this.icon,
    required this.label,
    this.accent = false,
  });

  final IconData icon;
  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final bg = accent
        ? colors.tertiaryContainer.withValues(alpha: 0.72)
        : glass.field;
    final fg = accent ? colors.onTertiaryContainer : colors.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: glass.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

String _shortModelBadge(String? model) {
  final lower = (model ?? '').trim().toLowerCase();
  if (lower.isEmpty) return 'Vibe';
  if (lower.contains('diffusion-5') || lower.contains('v5')) return 'V5';
  if (lower.contains('4-5') ||
      lower.contains('4.5') ||
      lower.contains('v4-5') ||
      lower.contains('v4.5')) {
    return 'V4.5';
  }
  if (lower.contains('diffusion-4') || lower.contains('v4')) return 'V4';
  return 'Vibe';
}

String _fullModelLabel(String? model) {
  final raw = (model ?? '').trim();
  if (raw.isEmpty) return 'NovelAI Vibe';
  final lower = raw.toLowerCase();
  if (lower.contains('diffusion-5')) return 'NovelAI V5 · $raw';
  if (lower.contains('4-5') || lower.contains('4.5')) {
    return 'NovelAI V4.5 · $raw';
  }
  if (lower.contains('diffusion-4')) return 'NovelAI V4 · $raw';
  return raw;
}

String _formatDate(DateTime time) {
  final local = time.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}';
}
