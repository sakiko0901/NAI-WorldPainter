import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoDialogAction;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, SystemUiOverlayStyle;
import 'package:image_picker/image_picker.dart';
import 'package:nai_huishi/data/repositories/character_reference_catalog_repository.dart';
import 'package:nai_huishi/domain/entities/character_reference_asset.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/navigation/studio_page_route.dart';
import 'package:nai_huishi/presentation/widgets/floating_toast.dart';
import 'package:nai_huishi/presentation/widgets/fullscreen_image_preview.dart';
import 'package:nai_huishi/presentation/widgets/left_to_right_reveal.dart';
import 'package:nai_huishi/presentation/widgets/progressive_top_blur.dart';
import 'package:nai_huishi/presentation/widgets/studio_alert_dialog.dart';
import 'package:nai_huishi/presentation/widgets/studio_background.dart';
import 'package:nai_huishi/presentation/widgets/studio_popup_menu.dart';
import 'package:nai_huishi/presentation/widgets/studio_scaffold.dart';
import 'package:path/path.dart' as p;

part 'character_reference_folder_window.dart';

class CharacterReferenceLibraryPage extends StatefulWidget {
  const CharacterReferenceLibraryPage({
    super.key,
    required this.repository,
    this.onApplyPrecise,
    this.onApplyVibe,
    this.onApplyPreciseSelection,
    this.maxPreciseSelection,
    this.startOnSaved = false,
    this.applyUnavailableReason,
    this.picker,
  });

  final CharacterReferenceCatalogRepository repository;
  final Future<bool> Function(SavedCharacterReference reference)?
      onApplyPrecise;
  final Future<bool> Function(SavedCharacterReference reference)? onApplyVibe;
  final Future<bool> Function(List<SavedCharacterReference> references)?
      onApplyPreciseSelection;
  final int? maxPreciseSelection;
  final bool startOnSaved;
  final String? applyUnavailableReason;
  final ImagePicker? picker;

  @override
  State<CharacterReferenceLibraryPage> createState() =>
      _CharacterReferenceLibraryPageState();
}

enum _LibraryTab { online, saved }

enum _LibraryWork { reading, editing }

enum _SavedAction { importImages, createFolder, toggleOrganize }

const _importCategory = '本地导入';

class _LibraryFilters {
  final query = TextEditingController();
  String? game;
  String? category;

  List<String> games(List<CharacterReferenceAsset> assets) => assets
      .map((asset) => asset.game)
      .where((game) => game.isNotEmpty)
      .toSet()
      .toList()
    ..sort();

  List<String> categories(List<CharacterReferenceAsset> assets) => assets
      .where((asset) => game == null || asset.game == game)
      .map((asset) => asset.category)
      .where((category) => category.isNotEmpty)
      .toSet()
      .toList()
    ..sort();

  void reconcile(List<CharacterReferenceAsset> assets) {
    if (game != null && !games(assets).contains(game)) game = null;
    if (category != null && !categories(assets).contains(category)) {
      category = null;
    }
  }

  bool includes(CharacterReferenceAsset asset, String keyword) =>
      (game == null || asset.game == game) &&
      (category == null || asset.category == category) &&
      (keyword.isEmpty || asset.matches(keyword));
}

typedef _Progress = ({String label, double? value, bool canCancel});
typedef _DownloadResult = ({
  int saved,
  int failed,
  Object? error,
  bool cancelled
});

sealed class _SavedGridEntry {
  const _SavedGridEntry();
  String get gridKey;
}

class _FolderGridEntry extends _SavedGridEntry {
  const _FolderGridEntry({
    required this.folder,
    required this.previewItems,
    required this.totalCount,
    this.matchedCount,
  });

  final CharacterReferenceFolder folder;
  final List<SavedCharacterReference> previewItems;
  final int totalCount;
  final int? matchedCount;

  @override
  String get gridKey => 'folder:${folder.id}';
}

class _AssetGridEntry extends _SavedGridEntry {
  const _AssetGridEntry(this.saved);

  final SavedCharacterReference saved;

  @override
  String get gridKey => 'asset:${saved.asset.id}';
}

class _CharacterReferenceLibraryPageState
    extends State<CharacterReferenceLibraryPage> with TickerProviderStateMixin {
  final _onlineFilters = _LibraryFilters();
  final _savedFilters = _LibraryFilters();
  final _onlineScrollController = ScrollController();
  final _savedScrollController = ScrollController();
  final _scrollOffset = ValueNotifier<double>(0.0);
  final _work = ValueNotifier<_LibraryWork?>(null);
  final _progress = ValueNotifier<_Progress?>(null);
  final _stateVersion = ValueNotifier<int>(0);
  late final AnimationController _headerEntranceController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 360),
  );
  late final AnimationController _gridEntranceController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 440),
  );
  bool _savedGridRevealed = false;
  bool _onlineGridRevealed = false;
  late final Listenable _windowListenable =
      Listenable.merge([_work, _stateVersion]);
  late final ImagePicker _picker = widget.picker ?? ImagePicker();
  late _LibraryTab _tab =
      widget.startOnSaved ? _LibraryTab.saved : _LibraryTab.online;
  List<CharacterReferenceAsset> _catalog = const [];
  final _saved = <String, SavedCharacterReference>{};
  CharacterReferenceLibraryOrganization _organization =
      const CharacterReferenceLibraryOrganization();
  final _selection = <String>{};
  bool _organizing = false;
  bool _showOnlineFilters = false;
  bool _requestedOnline = false;
  bool _loadingOnline = false;
  String? _onlineError;
  String? _savedError;
  CancelToken? _downloadToken;

  void _syncScrollOffset() {
    final controller = _tab == _LibraryTab.online
        ? _onlineScrollController
        : _savedScrollController;
    final offset = controller.hasClients
        ? controller.offset.clamp(0.0, ProgressiveTopBlur.fullBlurOffset)
        : 0.0;
    _updateScrollOffset(offset);
  }

  void _updateScrollOffset(double pixels) {
    final next = pixels.clamp(0.0, ProgressiveTopBlur.fullBlurOffset);
    if (_scrollOffset.value == next) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncScrollOffset();
      });
      return;
    }
    _scrollOffset.value = next;
  }

  bool get _busy => _work.value != null;
  bool get _editing => _work.value == _LibraryWork.editing;
  bool get _selecting => _organizing || widget.onApplyPreciseSelection != null;

  List<CharacterReferenceAsset> get _savedAssets =>
      _saved.values.map((saved) => saved.asset).toList(growable: false);

  CharacterReferenceFolder? _folderById(String id) {
    for (final folder in _organization.folders) {
      if (folder.id == id) return folder;
    }
    return null;
  }

  List<SavedCharacterReference> _itemsInFolder(String folderId) => _saved.values
      .where((item) => _organization.folderIdFor(item.asset.id) == folderId)
      .toList(growable: false);

  int _folderAssetCount(String folderId) => _saved.values
      .where((item) => _organization.folderIdFor(item.asset.id) == folderId)
      .length;

  int _folderSelectedCount(String folderId) => _saved.values
      .where((item) =>
          _organization.folderIdFor(item.asset.id) == folderId &&
          _selection.contains(item.asset.id))
      .length;

  bool _folderMatchesKeyword(CharacterReferenceFolder folder, String keyword) {
    final normalized = keyword.trim().toLowerCase();
    if (normalized.isEmpty) return true;
    final haystack = '${folder.name} ${folder.prompt}'.toLowerCase();
    return normalized.split(RegExp(r'\s+')).every(haystack.contains);
  }

  List<_SavedGridEntry> _buildSavedEntries() {
    final keyword = _savedFilters.query.text.trim();
    final hasFacetFilter =
        _savedFilters.game != null || _savedFilters.category != null;
    final hasAnyFilter = keyword.isNotEmpty || hasFacetFilter;
    final validFolderIds =
        _organization.folders.map((folder) => folder.id).toSet();

    final entries = <_SavedGridEntry>[];
    for (final folder in _organization.folders) {
      final items = _itemsInFolder(folder.id);
      if (!hasAnyFilter) {
        entries.add(_FolderGridEntry(
          folder: folder,
          previewItems: items,
          totalCount: items.length,
        ));
        continue;
      }
      final matched = items
          .where((item) => _savedFilters.includes(item.asset, keyword))
          .toList(growable: false);
      final metaMatched = !hasFacetFilter &&
          keyword.isNotEmpty &&
          _folderMatchesKeyword(folder, keyword);
      if (matched.isNotEmpty || metaMatched) {
        entries.add(_FolderGridEntry(
          folder: folder,
          previewItems: matched.isNotEmpty ? matched : items,
          totalCount: items.length,
          matchedCount: matched.isNotEmpty ? matched.length : null,
        ));
      }
    }

    for (final saved in _saved.values) {
      final assigned = _organization.folderIdFor(saved.asset.id);
      if (assigned != null && validFolderIds.contains(assigned)) continue;
      if (_savedFilters.includes(saved.asset, keyword)) {
        entries.add(_AssetGridEntry(saved));
      }
    }
    return entries;
  }

  void _notifyState([VoidCallback? update]) {
    if (!mounted) return;
    setState(update ?? () {});
    _stateVersion.value++;
  }

  @override
  void initState() {
    super.initState();
    _headerEntranceController.forward();
    if (_tab == _LibraryTab.online) unawaited(_loadOnline());
    unawaited(_loadSaved());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _headerEntranceController.value = 1.0;
      _gridEntranceController.value = 1.0;
    }
  }

  void _triggerGridRevealForTab(_LibraryTab tab) {
    if (!mounted) return;
    if (tab == _LibraryTab.online) {
      if (_onlineGridRevealed || _catalog.isEmpty) return;
      _onlineGridRevealed = true;
    } else {
      if (_savedGridRevealed ||
          (_saved.isEmpty && _organization.folders.isEmpty)) {
        return;
      }
      _savedGridRevealed = true;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      _gridEntranceController.value = 1.0;
    } else {
      _gridEntranceController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _downloadToken?.cancel();
    _onlineScrollController.dispose();
    _savedScrollController.dispose();
    _scrollOffset.dispose();
    _work.dispose();
    _progress.dispose();
    _stateVersion.dispose();
    _headerEntranceController.dispose();
    _gridEntranceController.dispose();
    _onlineFilters.query.dispose();
    _savedFilters.query.dispose();
    super.dispose();
  }

  Future<void> _loadOnline({bool refresh = false}) async {
    if (_loadingOnline) return;
    _requestedOnline = true;
    setState(() {
      _loadingOnline = true;
      _onlineError = null;
    });
    try {
      final assets = await widget.repository.load(refresh: refresh);
      if (!mounted) return;
      setState(() {
        _catalog = assets;
        _onlineFilters.reconcile(assets);
      });
      if (_tab == _LibraryTab.online) {
        _triggerGridRevealForTab(_LibraryTab.online);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _onlineError = _errorText(error, '在线目录加载失败，请检查网络后重试。'));
      }
    } finally {
      if (mounted) setState(() => _loadingOnline = false);
    }
  }

  Future<void> _loadSaved() async {
    if (_busy) return;
    _savedError = null;
    _work.value = _LibraryWork.reading;
    try {
      final saved = await widget.repository.listSaved();
      if (!mounted) return;
      _saved
        ..clear()
        ..addEntries(saved.map((item) => MapEntry(item.asset.id, item)));
      _selection.retainAll(_saved.keys);
      final organization = await widget.repository.loadOrganization();
      if (!mounted) return;
      _organization = organization;
    } catch (error) {
      _savedError = _errorText(error, '无法读取已保存的参考图，请重试。');
    } finally {
      if (mounted) {
        _savedFilters.reconcile(_savedAssets);
        _stateVersion.value++;
        _work.value = null;
        if (_tab == _LibraryTab.saved) {
          _triggerGridRevealForTab(_LibraryTab.saved);
        }
      }
    }
  }

  Future<void> _runWork(
    BuildContext actionContext,
    String failure,
    Future<void> Function() action,
  ) async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    _work.value = _LibraryWork.editing;
    try {
      await action();
    } catch (error) {
      if (actionContext.mounted) {
        _notice(actionContext, _errorText(error, failure));
      }
    } finally {
      if (mounted) {
        _progress.value = null;
        _stateVersion.value++;
        _work.value = null;
      }
    }
  }

  Future<_DownloadResult> _download(
    List<CharacterReferenceAsset> assets,
  ) async {
    final token = _downloadToken = CancelToken();
    var savedCount = 0;
    var failedCount = 0;
    Object? firstError;
    try {
      for (var i = 0; i < assets.length; i++) {
        if (!mounted || token.isCancelled) break;
        final asset = assets[i];
        if (_saved.containsKey(asset.id)) continue;
        final label = assets.length == 1
            ? '正在下载 ${asset.name}'
            : '正在下载 ${i + 1}/${assets.length} · ${asset.name}';
        _progress.value = (
          label: label,
          value: assets.length == 1 ? null : i / assets.length,
          canCancel: true,
        );
        try {
          final reference = await widget.repository.download(
            asset,
            cancelToken: token,
            onProgress: (received, total) {
              if (!mounted || token.isCancelled || total <= 0) return;
              final fraction = (received / total).clamp(0.0, 1.0);
              _progress.value = (
                label: label,
                value: (i + fraction) / assets.length,
                canCancel: true,
              );
            },
          );
          if (!mounted) break;
          _saved[reference.asset.id] = reference;
          savedCount++;
        } catch (error) {
          if (token.isCancelled) break;
          failedCount++;
          firstError ??= error;
        }
      }
      return (
        saved: savedCount,
        failed: failedCount,
        error: firstError,
        cancelled: token.isCancelled,
      );
    } finally {
      _downloadToken = null;
      if (mounted) _progress.value = null;
    }
  }

  void _cancelDownload() {
    final token = _downloadToken;
    if (token == null || token.isCancelled) return;
    token.cancel();
    _progress.value = (label: '正在取消下载…', value: null, canCancel: false);
  }

  Future<SavedCharacterReference?> _ensureSaved(
    CharacterReferenceAsset asset,
  ) async {
    final existing = _saved[asset.id];
    if (existing != null) return existing;
    final result = await _download([asset]);
    if (result.error case final error?) throw error;
    return result.cancelled ? null : _saved[asset.id];
  }

  Future<void> _save(
          BuildContext actionContext, CharacterReferenceAsset asset) =>
      _runWork(actionContext, '参考图下载失败，请重试。', () async {
        final reference = await _ensureSaved(asset);
        if (actionContext.mounted) {
          _notice(actionContext, reference == null ? '已取消下载' : '已保存至参考预设');
        }
      });

  Future<void> _apply(
    BuildContext previewContext,
    CharacterReferenceAsset asset,
    Future<bool> Function(SavedCharacterReference) apply,
  ) =>
      _runWork(previewContext, '应用参考图失败，请重试。', () async {
        final saved = await _ensureSaved(asset);
        if (!mounted || saved == null || !previewContext.mounted) return;
        _progress.value = (label: '正在应用参考图…', value: null, canCancel: false);
        if (await apply(saved) &&
            previewContext.mounted &&
            ModalRoute.of(previewContext)?.isCurrent == true) {
          Navigator.of(previewContext).pop(true);
        }
      });

  void _toggleOrganizing() {
    _notifyState(() {
      _organizing = !_organizing;
      _selection.clear();
    });
  }

  void _toggleSelection(String id, {BuildContext? feedbackContext}) {
    if (_busy) return;
    if (_selection.contains(id)) {
      _notifyState(() => _selection.remove(id));
      return;
    }
    final limit = _organizing ? null : widget.maxPreciseSelection;
    if (limit != null && _selection.length >= limit) {
      _notice(feedbackContext ?? context, '当前还可导入 $limit 张角色参考图');
      return;
    }
    _notifyState(() => _selection.add(id));
  }

  Future<bool> _applySelection([BuildContext? actionContext]) async {
    final targetContext = actionContext ?? context;
    final apply = widget.onApplyPreciseSelection;
    if (apply == null || _selection.isEmpty) return false;
    final references = _selection
        .map((id) => _saved[id])
        .whereType<SavedCharacterReference>()
        .toList(growable: false);
    final limit = widget.maxPreciseSelection;
    if (limit != null && references.length > limit) {
      _notice(targetContext, '当前还可导入 $limit 张角色参考图，请减少选择。');
      return false;
    }
    if (references.isEmpty) return false;
    var applied = false;
    await _runWork(targetContext, '导入角色参考图失败，请重试。', () async {
      _progress.value = (label: '正在导入参考图…', value: null, canCancel: false);
      applied = await apply(references);
    });
    if (applied &&
        actionContext == null &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(true);
    }
    return applied;
  }

  Future<void> _openFolderWindow(
    String folderId, {
    Rect? sourceRect,
    bool initialOrganizing = false,
  }) async {
    if (_editing || ModalRoute.of(context)?.isCurrent != true) return;
    if (_folderById(folderId) == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final applied = await Navigator.of(context).push<bool>(
      _FolderWindowRoute<bool>(
        sourceRect: sourceRect,
        reduceMotion: reduceMotion,
        settings: const RouteSettings(name: '/character-reference-folder'),
        builder: (windowContext) => _FolderWindowSheet(
          folderId: folderId,
          repository: widget.repository,
          stateListenable: _windowListenable,
          progress: _progress,
          onCancelDownload: _cancelDownload,
          resolveFolder: () => _folderById(folderId),
          resolveItems: () => _itemsInFolder(folderId),
          resolveBusy: () => _busy,
          resolveEditing: () => _editing,
          batchSelectable: widget.onApplyPreciseSelection != null,
          maxPreciseSelection: widget.maxPreciseSelection,
          selection: _selection,
          onToggleSelection: (id) =>
              _toggleSelection(id, feedbackContext: windowContext),
          onClearSelection: () => _notifyState(_selection.clear),
          onApplySelection: (ctx) => _applySelection(ctx),
          onOpenPreview: (ctx, asset) =>
              _openPreview(asset, originContext: ctx),
          onImportToFolder: (ctx) =>
              _importLocal(actionContext: ctx, targetFolderId: folderId),
          onEditFolder: (ctx, folder) =>
              _editFolder(actionContext: ctx, folder: folder),
          onDeleteFolder: (ctx, folder) => _removeFolder(ctx, folder),
          onCopyPrompt: (ctx, folder) => _copyPrompt(folder, feedbackContext: ctx),
          onMoveReferences: (ctx, ids) => _moveReferences(
            ctx,
            ids,
            currentFolderId: folderId,
            openDestinationWindow: false,
          ),
          onRemoveFromFolder: (ctx, ids) => _removeFromFolder(ctx, ids),
          initialOrganizing: initialOrganizing,
        ),
      ),
    );
    if (mounted &&
        applied == true &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(true);
    }
  }

  Future<CharacterReferenceFolder?> _editFolder({
    BuildContext? actionContext,
    CharacterReferenceFolder? folder,
    List<String> referenceIds = const [],
    bool openWindowAfterCreate = false,
  }) async {
    final hostContext = actionContext ?? context;
    var name = folder?.name ?? '';
    var prompt = folder?.prompt ?? '';
    final confirmed = await showStudioAlertDialog<bool>(
      context: hostContext,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) => StudioAlertDialog(
          title: Text(folder == null ? '新建文件夹' : '编辑文件夹'),
          content: Material(
            color: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    initialValue: name,
                    key: const ValueKey('reference-folder-name'),
                    decoration: const InputDecoration(
                      labelText: '文件夹名称',
                      hintText: '例如：旅人 · 常服',
                      isDense: true,
                    ),
                    textInputAction: TextInputAction.next,
                    onChanged: (value) => updateDialog(() => name = value),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: prompt,
                    key: const ValueKey('reference-folder-prompt'),
                    decoration: const InputDecoration(
                      labelText: '角色描述提示词',
                      hintText: '可填写发色、瞳色、服装等描述，保存后支持一键复制',
                      alignLabelWithHint: true,
                      isDense: true,
                    ),
                    maxLines: 4,
                    minLines: 2,
                    onChanged: (value) => prompt = value,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: name.trim().isEmpty
                  ? null
                  : () => Navigator.of(dialogContext).pop(true),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || !hostContext.mounted || confirmed != true) return null;
    CharacterReferenceFolder? updated;
    await _runWork(hostContext, '保存文件夹失败，请重试。', () async {
      updated = await widget.repository.saveFolder(
        id: folder?.id,
        name: name,
        prompt: prompt,
        referenceIds: referenceIds,
      );
      final organization = await widget.repository.loadOrganization();
      if (!mounted) return;
      _notifyState(() {
        _organization = organization;
        if (referenceIds.isNotEmpty) {
          _selection.clear();
          _organizing = false;
        }
      });
    });
    if (updated != null &&
        folder == null &&
        openWindowAfterCreate &&
        mounted) {
      await _openFolderWindow(updated!.id);
    }
    return updated;
  }

  Future<void> _moveSelection() => _moveReferences(
        context,
        _selection.toList(growable: false),
        openDestinationWindow: true,
      );

  Future<bool> _moveReferences(
    BuildContext actionContext,
    List<String> referenceIds, {
    String? currentFolderId,
    required bool openDestinationWindow,
  }) async {
    if (referenceIds.isEmpty) return false;
    final availableFolders = _organization.folders
        .where((folder) => folder.id != currentFolderId)
        .toList(growable: false);
    final destination = await showDialog<({String? id, bool create})>(
      context: actionContext,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colors = theme.colorScheme;
        final glass = FrostedTheme.of(dialogContext);
        final canUnassign = currentFolderId == null &&
            referenceIds.any((id) => _organization.folderIdFor(id) != null);
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: glass.border),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
          contentPadding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
          actionsPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('移动到文件夹'),
              const SizedBox(height: 4),
              Text(
                '将已选的 ${referenceIds.length} 张参考图归入目标文件夹',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _MoveDestinationTile(
                icon: Icons.create_new_folder_outlined,
                iconColor: colors.primary,
                iconBackground: colors.primary.withValues(alpha: 0.12),
                title: '新建文件夹',
                subtitle: '创建新分组并归入所选图片',
                onTap: () =>
                    Navigator.of(dialogContext).pop((id: null, create: true)),
              ),
              if (availableFolders.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Divider(height: 1, color: glass.border),
                ),
                for (final folder in availableFolders)
                  _MoveDestinationTile(
                    icon: Icons.folder_outlined,
                    iconColor: colors.onSurface,
                    iconBackground: glass.field,
                    title: folder.name,
                    trailingCount: _folderAssetCount(folder.id),
                    onTap: () => Navigator.of(dialogContext)
                        .pop((id: folder.id, create: false)),
                  ),
              ],
              if (canUnassign) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Divider(height: 1, color: glass.border),
                ),
                _MoveDestinationTile(
                  icon: Icons.folder_off_outlined,
                  iconColor: colors.onSurfaceVariant,
                  iconBackground: glass.field,
                  title: '移出文件夹',
                  subtitle: '保留在「已保存」全部图片中',
                  onTap: () => Navigator.of(dialogContext)
                      .pop((id: null, create: false)),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
          ],
        );
      },
    );
    if (!mounted || !actionContext.mounted || destination == null) return false;
    if (destination.create) {
      final created = await _editFolder(
        actionContext: actionContext,
        referenceIds: referenceIds,
        openWindowAfterCreate: openDestinationWindow,
      );
      return created != null;
    }
    var moved = false;
    await _runWork(actionContext, '移动参考图失败，请重试。', () async {
      await widget.repository.assignToFolder(referenceIds, destination.id);
      final organization = await widget.repository.loadOrganization();
      if (!mounted) return;
      _notifyState(() {
        _organization = organization;
        if (currentFolderId == null) {
          _selection.clear();
          _organizing = false;
        }
      });
      moved = true;
    });
    if (moved && mounted) {
      if (destination.id != null && openDestinationWindow) {
        await _openFolderWindow(destination.id!);
      } else if (actionContext.mounted) {
        final targetName = destination.id == null
            ? null
            : _folderById(destination.id!)?.name;
        _notice(
          actionContext,
          targetName == null ? '已移出文件夹' : '已移入「$targetName」',
        );
      }
    }
    return moved;
  }

  Future<bool> _removeFromFolder(
    BuildContext actionContext,
    List<String> referenceIds,
  ) async {
    if (referenceIds.isEmpty) return false;
    var removed = false;
    await _runWork(actionContext, '移出文件夹失败，请重试。', () async {
      await widget.repository.assignToFolder(referenceIds, null);
      final organization = await widget.repository.loadOrganization();
      if (!mounted) return;
      _notifyState(() => _organization = organization);
      removed = true;
    });
    if (removed && actionContext.mounted) {
      _notice(actionContext, '已将 ${referenceIds.length} 张参考图移出文件夹');
    }
    return removed;
  }

  Future<bool> _removeFolder(
    BuildContext actionContext,
    CharacterReferenceFolder folder,
  ) async {
    final confirmed = await _confirm(
      actionContext,
      title: '删除文件夹？',
      description: '「${folder.name}」中的参考图将保留在「已保存」中。',
      label: '删除',
      destructive: true,
    );
    if (!mounted || !actionContext.mounted || !confirmed) return false;
    var removed = false;
    await _runWork(actionContext, '删除文件夹失败，请重试。', () async {
      await widget.repository.removeFolder(folder.id);
      final organization = await widget.repository.loadOrganization();
      if (!mounted) return;
      _notifyState(() => _organization = organization);
      removed = true;
    });
    return removed;
  }

  Future<void> _copyPrompt(
    CharacterReferenceFolder folder, {
    BuildContext? feedbackContext,
  }) async {
    await Clipboard.setData(ClipboardData(text: folder.prompt));
    final ctx = feedbackContext ?? context;
    if (ctx.mounted) _notice(ctx, '已复制角色描述提示词');
  }

  Future<void> _downloadSeries(String game) async {
    if (_busy || ModalRoute.of(context)?.isCurrent != true) return;
    if (_savedError != null) {
      await _loadSaved();
      if (!mounted ||
          _tab != _LibraryTab.online ||
          _onlineFilters.game != game ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (_savedError case final error?) {
        _notice(context, error);
        return;
      }
    }
    final pending = _catalog
        .where((asset) => asset.game == game && !_saved.containsKey(asset.id))
        .toList(growable: false);
    if (pending.isEmpty) {
      _notice(context, '这部作品的参考图已全部保存');
      return;
    }

    final bytes = pending
        .where((asset) => asset.bytes > 0)
        .fold(0, (total, asset) => total + asset.bytes);
    final unknown = pending.where((asset) => asset.bytes <= 0).length;
    final size = unknown == 0
        ? '约 ${_formatBytes(bytes)}'
        : bytes == 0
            ? '大小未知'
            : '至少 ${_formatBytes(bytes)}，另有 $unknown 张大小未知';
    final confirmed = await _confirm(
      context,
      title: '下载整部作品？',
      description: '「$game」还有 ${pending.length} 张参考图待下载，$size。',
      label: '开始下载',
    );
    if (!mounted || !confirmed) return;

    await _runWork(context, '作品参考图下载失败，请重试。', () async {
      final result = await _download(pending);
      if (!mounted) return;
      if (result.cancelled) {
        _notice(context, '已取消下载，本次保存 ${result.saved} 张');
        return;
      }
      if (result.failed > 0) {
        final message = _errorText(result.error!, '请检查网络后重试。');
        _notice(
            context, '已保存 ${result.saved} 张，${result.failed} 张下载失败。$message');
        return;
      }
      _notice(context, '已保存 ${result.saved} 张参考图');
    });
  }

  Future<void> _remove(
    BuildContext previewContext,
    SavedCharacterReference saved,
  ) async {
    if (_busy || ModalRoute.of(previewContext)?.isCurrent != true) return;
    final confirmed = await _confirm(
      previewContext,
      title: '移除已保存的参考图？',
      description: '「${saved.asset.name}」将从参考预设的本地列表中移除。',
      label: '移除',
      destructive: true,
    );
    if (!previewContext.mounted || !confirmed) return;
    await _runWork(previewContext, '移除参考图失败，请重试。', () async {
      await widget.repository.remove(saved);
      if (!mounted) return;
      _notifyState(() {
        _saved.remove(saved.asset.id);
        _selection.remove(saved.asset.id);
        _savedFilters.reconcile(_savedAssets);
      });
      if (previewContext.mounted &&
          ModalRoute.of(previewContext)?.isCurrent == true) {
        Navigator.of(previewContext).pop();
      }
    });
  }

  Future<void> _importLocal({
    BuildContext? actionContext,
    String? targetFolderId,
  }) {
    final hostContext = actionContext ?? context;
    return _runWork(hostContext, '无法导入参考图，请检查所选图片。', () async {
      final images = await _picker.pickMultiImage();
      if (!mounted || !hostContext.mounted || images.isEmpty) return;
      final game = await _chooseImportGame(hostContext, images.length);
      if (!mounted || game == null) return;

      var imported = 0;
      var failed = 0;
      final importedIds = <String>{};
      Object? firstError;
      for (var i = 0; i < images.length; i++) {
        if (!mounted) return;
        final image = images[i];
        final name = p.basenameWithoutExtension(image.name).trim();
        _progress.value = (
          label: '正在导入 ${i + 1}/${images.length}',
          value: i / images.length,
          canCancel: false,
        );
        try {
          final saved = await widget.repository.importLocal(
            path: image.path,
            name: name.isEmpty ? '参考图' : name,
            game: game,
            category: _importCategory,
          );
          if (!mounted) return;
          _saved[saved.asset.id] = saved;
          importedIds.add(saved.asset.id);
          imported++;
        } catch (error) {
          failed++;
          firstError ??= error;
        }
      }
      if (!mounted) return;
      if (targetFolderId != null && importedIds.isNotEmpty) {
        try {
          await widget.repository.assignToFolder(importedIds, targetFolderId);
          final organization = await widget.repository.loadOrganization();
          if (!mounted) return;
          _notifyState(() => _organization = organization);
        } catch (error) {
          if (!mounted) return;
          if (hostContext.mounted) {
            _notice(hostContext, '已导入 $imported 张参考图，放入文件夹失败，可重新整理。');
          }
          return;
        }
      } else {
        _notifyState();
      }
      final detail = firstError == null
          ? ''
          : '，$failed 张未导入。${_errorText(firstError, '请检查图片格式后重试。')}';
      if (hostContext.mounted) {
        _notice(hostContext, '已导入 $imported 张参考图$detail');
      }
    });
  }

  Future<String?> _chooseImportGame(BuildContext hostContext, int count) {
    var game = '';
    return showStudioAlertDialog<String>(
      context: hostContext,
      builder: (dialogContext) {
        void finish(String value) => Navigator.of(dialogContext)
            .pop(value.trim().isEmpty ? '其他' : value.trim());

        return StudioAlertDialog(
          title: const Text('导入角色参考图'),
          content: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('已选 $count 张图片，角色名取自文件名。'),
                const SizedBox(height: 12),
                Material(
                  color: Colors.transparent,
                  child: TextField(
                    key: const ValueKey('reference-import-game'),
                    decoration: const InputDecoration(
                      labelText: '作品',
                      hintText: '其他',
                      isDense: true,
                    ),
                    textInputAction: TextInputAction.done,
                    onChanged: (value) => game = value,
                    onSubmitted: finish,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () => finish(game),
              child: const Text('导入'),
            ),
          ],
        );
      },
    );
  }

  Future<bool> _openPreview(
    CharacterReferenceAsset asset, {
    BuildContext? originContext,
  }) async {
    final navContext = originContext ?? context;
    if (_editing || ModalRoute.of(navContext)?.isCurrent != true) return false;
    FocusManager.instance.primaryFocus?.unfocus();
    final canRemove = _tab == _LibraryTab.saved;

    final applied = await Navigator.of(navContext).push<bool>(
      studioPageRoute<bool>(
        name: '/character-reference-preview',
        context: navContext,
        builder: (context) => ValueListenableBuilder<_LibraryWork?>(
          valueListenable: _work,
          builder: (context, work, _) {
            final saved = _saved[asset.id];
            final batch = widget.onApplyPreciseSelection;
            final precise = widget.onApplyPrecise ??
                (batch == null
                    ? null
                    : (SavedCharacterReference reference) =>
                        batch([reference]));
            final vibe = widget.onApplyVibe;
            final canGoBack = work != _LibraryWork.editing;
            return PopScope<bool>(
              canPop: canGoBack,
              child: _ReferencePreview(
                asset: asset,
                saved: saved,
                repository: widget.repository,
                working: work != null,
                canGoBack: canGoBack,
                progress: _ReferenceProgress(
                  progress: _progress,
                  onCancel: _cancelDownload,
                ),
                onSave: saved == null ? () => _save(context, asset) : null,
                onApplyPrecise: precise == null
                    ? null
                    : () => _apply(context, asset, precise),
                onApplyVibe:
                    vibe == null ? null : () => _apply(context, asset, vibe),
                onRemove: canRemove && saved != null
                    ? () => _remove(context, saved)
                    : null,
                applyUnavailableReason: widget.applyUnavailableReason,
              ),
            );
          },
        ),
      ),
    );
    if (originContext == null &&
        mounted &&
        applied == true &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop(true);
    }
    return applied == true;
  }

  Future<void> _showSource() => showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final theme = Theme.of(dialogContext);
          final colors = theme.colorScheme;
          final glass = FrostedTheme.of(dialogContext);
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
              side: BorderSide(color: glass.border),
            ),
            titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            actionsPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            title: const Text('目录来源'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  CharacterReferenceCatalogRepository.sourceName,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                for (final (title, link) in const [
                  ('上游项目', CharacterReferenceCatalogRepository.sourceProject),
                  (
                    '图片资源库',
                    CharacterReferenceCatalogRepository.sourceResources
                  ),
                ])
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
                    decoration: BoxDecoration(
                      color: glass.field,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: glass.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                              const SizedBox(height: 3),
                              SelectableText(
                                link,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: '复制$title链接',
                          icon: const Icon(Icons.copy_rounded, size: 18),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: link));
                            if (dialogContext.mounted &&
                                ModalRoute.of(dialogContext)?.isCurrent ==
                                    true) {
                              Navigator.of(dialogContext).pop();
                            }
                            if (mounted) _notice(context, '已复制$title链接');
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('关闭'),
              ),
            ],
          );
        },
      );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_LibraryWork?>(
        valueListenable: _work,
        builder: (context, work, _) {
          final online = _tab == _LibraryTab.online;
          final filters = online ? _onlineFilters : _savedFilters;
          final assets = online ? _catalog : _savedAssets;
          final keyword = filters.query.text.trim();
          final onlineVisible = online
              ? assets
                  .where((asset) => filters.includes(asset, keyword))
                  .toList(growable: false)
              : const <CharacterReferenceAsset>[];
          final savedEntries =
              online ? const <_SavedGridEntry>[] : _buildSavedEntries();
          final isEmptyResult =
              online ? onlineVisible.isEmpty : savedEntries.isEmpty;
          final hasSavedBase =
              _saved.isNotEmpty || _organization.folders.isNotEmpty;
          final hasBaseItems = online ? assets.isNotEmpty : hasSavedBase;
          final loading =
              online ? _loadingOnline : work == _LibraryWork.reading;
          final error = online ? _onlineError : _savedError;
          final VoidCallback reload =
              online ? () => _loadOnline(refresh: true) : _loadSaved;
          final reduceMotion = MediaQuery.disableAnimationsOf(context);
          final showSelectionBar =
              !online && _selecting && _selection.isNotEmpty;
          final theme = Theme.of(context);
          final dark = theme.brightness == Brightness.dark;
          final overlayStyle = theme.appBarTheme.systemOverlayStyle ??
              (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
                  .copyWith(statusBarColor: Colors.transparent);
          final topPadding = MediaQuery.paddingOf(context).top;
          final headerHeight = topPadding + 56.0;

          final page = AnnotatedRegion<SystemUiOverlayStyle>(
            value: overlayStyle,
            child: ColoredBox(
              color: theme.scaffoldBackgroundColor,
              child: Stack(
                children: [
                  const Positioned.fill(child: StudioBackground()),
                  Scaffold(
                    backgroundColor: Colors.transparent,
                    bottomNavigationBar: reduceMotion
                        ? (showSelectionBar ? _buildSelectionActions() : null)
                        : AnimatedSize(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.topCenter,
                            child: showSelectionBar
                                ? _buildSelectionActions()
                                : const SizedBox.shrink(),
                          ),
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
                            child: AnimatedSwitcher(
                              duration: reduceMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 200),
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              child: CustomScrollView(
                                key: PageStorageKey<String>(
                                    'reference-library-${_tab.name}'),
                                controller: online
                                    ? _onlineScrollController
                                    : _savedScrollController,
                                primary: false,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                slivers: [
                                  SliverToBoxAdapter(
                                    child: online
                                        ? _buildOnlineFilters(
                                            filters,
                                            assets,
                                            onlineVisible.length,
                                            topInset: headerHeight,
                                          )
                                        : _buildSavedHeader(
                                            filters,
                                            assets,
                                            savedEntries,
                                            topInset: headerHeight,
                                          ),
                                  ),
                                  if (loading && hasBaseItems)
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(
                                            16, 2, 16, 6),
                                        child: ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          child: const LinearProgressIndicator(
                                              minHeight: 3),
                                        ),
                                      ),
                                    ),
                                  if (error != null && hasBaseItems)
                                    SliverToBoxAdapter(
                                      child: _ReferenceMessage(
                                        icon: Icons.error_outline_rounded,
                                        label: error,
                                        onRetry: reload,
                                      ),
                                    ),
                                  if (isEmptyResult)
                                    SliverFillRemaining(
                                      hasScrollBody: false,
                                      child: loading && !hasBaseItems
                                          ? const Center(
                                              child: CupertinoActivityIndicator(
                                                radius: 13,
                                              ),
                                            )
                                          : _ReferenceMessage(
                                              icon: error != null
                                                  ? Icons.cloud_off_rounded
                                                  : Icons.image_search_outlined,
                                              label: hasBaseItems
                                                  ? '没有符合条件的参考图'
                                                  : error ??
                                                      (online
                                                          ? '在线目录暂无参考图'
                                                          : '还没有已保存的参考图，可在线下载或从本机导入。'),
                                              onRetry: error != null &&
                                                      !hasBaseItems
                                                  ? reload
                                                  : null,
                                            ),
                                    )
                                  else if (online)
                                    _buildOnlineGrid(onlineVisible)
                                  else
                                    _buildSavedGrid(savedEntries),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: headerHeight + 36,
                          child: ProgressiveTopBlur(
                            key: const ValueKey('reference-top-blur'),
                            scrollOffset: _scrollOffset,
                          ),
                        ),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: SafeArea(
                            bottom: false,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(12, 6, 12, 6),
                                  child: BackdropGroup(
                                    child: SizedBox(
                                      height: 44,
                                      child: Row(
                                        children: [
                                          TopBarGlassIconButton(
                                            tooltip: '返回',
                                            icon: Icons.arrow_back_rounded,
                                            onPressed: _editing
                                                ? null
                                                : () => Navigator.of(context)
                                                    .maybePop(),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: _LibrarySegmentBar(
                                              selected: _tab,
                                              savedCount: _saved.length,
                                              enabled: !_editing,
                                              onChanged: (next) {
                                                FocusManager
                                                    .instance.primaryFocus
                                                    ?.unfocus();
                                                setState(() => _tab = next);
                                                _triggerGridRevealForTab(next);
                                                WidgetsBinding.instance
                                                    .addPostFrameCallback((_) {
                                                  if (mounted) {
                                                    _syncScrollOffset();
                                                  }
                                                });
                                                if (_tab ==
                                                        _LibraryTab.online &&
                                                    !_requestedOnline) {
                                                  unawaited(_loadOnline());
                                                }
                                              },
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          if (online) ...[
                                            TopBarGlassIconButton(
                                              tooltip: '目录来源',
                                              icon: Icons.info_outline_rounded,
                                              onPressed: _showSource,
                                            ),
                                            const SizedBox(width: 6),
                                          ],
                                          TopBarGlassIconButton(
                                            tooltip:
                                                online ? '刷新在线目录' : '刷新已保存',
                                            icon: Icons.refresh_rounded,
                                            onPressed:
                                                loading || (!online && _busy)
                                                    ? null
                                                    : reload,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                _ReferenceProgress(
                                  progress: _progress,
                                  onCancel: _cancelDownload,
                                ),
                              ],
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
          return PopScope<bool>(canPop: !_editing, child: page);
        },
      );

  Widget _buildSelectionActions() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final limit = !_organizing ? widget.maxPreciseSelection : null;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: isCoffeePaper ? colors.surface : glass.raised,
        border: Border(top: BorderSide(color: glass.border)),
        boxShadow: isCoffeePaper
            ? [
                BoxShadow(
                  color: colors.shadow.withValues(alpha: 0.06),
                  blurRadius: 16,
                  offset: const Offset(0, -4),
                ),
              ]
            : null,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: glass.field,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: glass.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '已选 ${_selection.length} 张',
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
                onPressed: _busy ? null : () => _notifyState(_selection.clear),
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  foregroundColor: colors.onSurfaceVariant,
                ),
                child: const Text('清空选择'),
              ),
              const SizedBox(width: 6),
              if (_organizing)
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _moveSelection,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(44, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.drive_file_move_outlined, size: 18),
                  label: const Text('移动到文件夹'),
                )
              else
                FilledButton.icon(
                  onPressed: _busy ? null : _applySelection,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(44, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    backgroundColor:
                        isCoffeePaper ? colors.onSurface : colors.primary,
                    foregroundColor:
                        isCoffeePaper ? colors.surface : colors.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('导入所选'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSavedHeader(
    _LibraryFilters filters,
    List<CharacterReferenceAsset> assets,
    List<_SavedGridEntry> entries, {
    required double topInset,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final unavailableReason = widget.applyUnavailableReason;
    final showUnavailable = widget.startOnSaved && unavailableReason != null;
    final folderCount = entries.whereType<_FolderGridEntry>().length;
    final looseCount = entries.whereType<_AssetGridEntry>().length;

    final summaryParts = <String>[
      if (folderCount > 0) '$folderCount 个文件夹',
      if (looseCount > 0) '$looseCount 张独立参考图',
      if (folderCount == 0 && looseCount == 0 && _saved.isNotEmpty)
        '共 ${_saved.length} 张参考图',
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(16, topInset + 6, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showUnavailable)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: glass.field,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: glass.border),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded,
                      size: 16, color: colors.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      unavailableReason,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // Unified single-line search bar + compact function menu trigger
          LeftToRightReveal(
            animation: _headerEntranceController,
            start: 0.0,
            end: 0.72,
            reduceMotion: MediaQuery.disableAnimationsOf(context),
            slideDistance: 16,
            child: Row(
              children: [
                Expanded(
                  child: _buildSearchField(
                    filters,
                    hintText: '搜索文件夹、角色或作品',
                  ),
                ),
                const SizedBox(width: 8),
                _SavedActionsMenuButton(
                  key: const ValueKey('reference-saved-actions-menu'),
                  enabled: !_busy,
                  organizing: _organizing,
                  canOrganize: _saved.isNotEmpty || _organizing,
                  onSelected: (action) {
                    switch (action) {
                      case _SavedAction.importImages:
                        unawaited(_importLocal());
                      case _SavedAction.createFolder:
                        unawaited(_editFolder(openWindowAfterCreate: true));
                      case _SavedAction.toggleOrganize:
                        _toggleOrganizing();
                    }
                  },
                ),
              ],
            ),
          ),
          if (summaryParts.isNotEmpty || _organizing) ...[
            const SizedBox(height: 9),
            Row(
              children: [
                if (summaryParts.isNotEmpty)
                  Text(
                    summaryParts.join(' · '),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                const Spacer(),
                if (_organizing) ...[
                  Text(
                    '点选散图归入文件夹',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: colors.primary.withValues(alpha: 0.14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                      side: BorderSide(
                          color: colors.primary.withValues(alpha: 0.35)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _busy ? null : _toggleOrganizing,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 3.5),
                        child: Text(
                          '结束整理',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ] else if (widget.onApplyPreciseSelection != null &&
                    folderCount > 0)
                  Text(
                    '点击堆叠卡片展开选择',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOnlineFilters(
    _LibraryFilters filters,
    List<CharacterReferenceAsset> assets,
    int count, {
    required double topInset,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final game = filters.game;
    final activeFacetCount =
        (filters.game != null ? 1 : 0) + (filters.category != null ? 1 : 0);
    final filtersExpanded = _showOnlineFilters || activeFacetCount > 0;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, topInset + 6, 16, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LeftToRightReveal(
            animation: _headerEntranceController,
            start: 0.0,
            end: 0.72,
            reduceMotion: reduceMotion,
            slideDistance: 16,
            child: Row(
              children: [
                Expanded(
                  child: _buildSearchField(filters, hintText: '搜索角色、作品或别名'),
                ),
                if (assets.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  _LibraryFilterToggleButton(
                    key: const ValueKey('reference-online-filter-toggle'),
                    expanded: filtersExpanded,
                    activeCount: activeFacetCount,
                    onTap: () => setState(() {
                      if (filtersExpanded && activeFacetCount > 0) {
                        filters.game = null;
                        filters.category = null;
                        _showOnlineFilters = false;
                      } else {
                        _showOnlineFilters = !_showOnlineFilters;
                      }
                    }),
                  ),
                ],
              ],
            ),
          ),
          if (reduceMotion)
            if (filtersExpanded && assets.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: _ReferenceFilter(
                        key: const ValueKey('reference-game-filter'),
                        icon: Icons.auto_stories_outlined,
                        label: '全部作品',
                        value: game,
                        options: filters.games(assets),
                        onChanged: (value) => setState(() {
                          filters.game = value;
                          filters.reconcile(assets);
                        }),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ReferenceFilter(
                        key: const ValueKey('reference-category-filter'),
                        icon: Icons.category_outlined,
                        label: '全部分类',
                        value: filters.category,
                        options: filters.categories(assets),
                        onChanged: (value) =>
                            setState(() => filters.category = value),
                      ),
                    ),
                  ],
                ),
              )
            else
              const SizedBox.shrink()
          else
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: filtersExpanded && assets.isNotEmpty
                  ? Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: _ReferenceFilter(
                              key: const ValueKey('reference-game-filter'),
                              icon: Icons.auto_stories_outlined,
                              label: '全部作品',
                              value: game,
                              options: filters.games(assets),
                              onChanged: (value) => setState(() {
                                filters.game = value;
                                filters.reconcile(assets);
                              }),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _ReferenceFilter(
                              key: const ValueKey('reference-category-filter'),
                              icon: Icons.category_outlined,
                              label: '全部分类',
                              value: filters.category,
                              options: filters.categories(assets),
                              onChanged: (value) =>
                                  setState(() => filters.category = value),
                            ),
                          ),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          if (assets.isNotEmpty || game != null) ...[
            const SizedBox(height: 9),
            Row(
              children: [
                if (assets.isNotEmpty)
                  Expanded(
                    child: Text(
                      '$count 张角色参考图',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  const Spacer(),
                if (game != null)
                  _StudioActionChip(
                    icon: Icons.download_for_offline_outlined,
                    label: '下载整部作品',
                    highlighted: true,
                    onTap: _busy ? null : () => _downloadSeries(game),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSearchField(
    _LibraryFilters filters, {
    required String hintText,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    return TextField(
      key: ValueKey('reference-search-${_tab.name}'),
      controller: filters.query,
      onChanged: (_) => setState(() {}),
      textInputAction: TextInputAction.search,
      style: theme.textTheme.bodyMedium,
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: theme.textTheme.bodyMedium?.copyWith(
          color: colors.onSurfaceVariant,
        ),
        isDense: true,
        filled: true,
        fillColor: glass.field,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: glass.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colors.primary, width: 1.2),
        ),
        prefixIcon: Icon(
          Icons.search_rounded,
          size: 20,
          color: colors.onSurfaceVariant,
        ),
        prefixIconConstraints:
            const BoxConstraints(minWidth: 40, minHeight: 38),
        suffixIcon: filters.query.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                onPressed: () => setState(filters.query.clear),
                icon: const Icon(Icons.close_rounded, size: 18),
                style: IconButton.styleFrom(
                  minimumSize: const Size(36, 36),
                  padding: EdgeInsets.zero,
                ),
              ),
      ),
    );
  }

  Widget _buildOnlineGrid(List<CharacterReferenceAsset> assets) {
    final textExtra = MediaQuery.textScalerOf(context).scale(28) - 28;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(16, 6, 16, 20 + bottomPad),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 198,
          mainAxisExtent: 222 + textExtra,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: assets.length,
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final index = assets.indexWhere((asset) => asset.id == key.value);
          return index < 0 ? null : index;
        },
        itemBuilder: (_, index) {
          final asset = assets[index];
          final saved = _saved[asset.id];
          final reduceMotion = MediaQuery.disableAnimationsOf(context);
          final card = _ReferenceCard(
            key: ValueKey(asset.id),
            repository: widget.repository,
            asset: asset,
            saved: saved,
            showSave: true,
            selectable: false,
            selected: false,
            onOpen: _editing ? null : () => _openPreview(asset),
            onPreview: null,
            onSave: _busy || saved != null ? null : () => _save(context, asset),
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

  Widget _buildSavedGrid(List<_SavedGridEntry> entries) {
    final textExtra = MediaQuery.textScalerOf(context).scale(28) - 28;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(16, 6, 16, 24 + bottomPad),
      sliver: SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 198,
          mainAxisExtent: 222 + textExtra,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
        ),
        itemCount: entries.length,
        findChildIndexCallback: (key) {
          if (key is! ValueKey<String>) return null;
          final value = key.value;
          final index = entries.indexWhere((entry) => switch (entry) {
                _FolderGridEntry(:final folder) =>
                  value == 'reference-folder-${folder.id}',
                _AssetGridEntry(:final saved) => value == saved.asset.id,
              });
          return index < 0 ? null : index;
        },
        itemBuilder: (_, index) {
          final entry = entries[index];
          final card = switch (entry) {
            _FolderGridEntry(
              :final folder,
              :final previewItems,
              :final totalCount,
              :final matchedCount,
            ) =>
              _FolderStackCard(
                key: ValueKey('reference-folder-${folder.id}'),
                folder: folder,
                items: previewItems,
                totalCount: totalCount,
                matchedCount: matchedCount,
                selectedCount:
                    _organizing ? 0 : _folderSelectedCount(folder.id),
                organizing: _organizing,
                onEdit: _busy ? null : () => _editFolder(folder: folder),
                onDelete:
                    _busy ? null : () => _removeFolder(context, folder),
                onOpen: _editing
                    ? null
                    : (sourceRect) => _openFolderWindow(
                          folder.id,
                          sourceRect: sourceRect,
                          initialOrganizing: _organizing,
                        ),
              ),
            _AssetGridEntry(:final saved) => _ReferenceCard(
                key: ValueKey(saved.asset.id),
                repository: widget.repository,
                asset: saved.asset,
                saved: saved,
                showSave: false,
                selectable: _selecting,
                selected: _selecting && _selection.contains(saved.asset.id),
                onOpen: _editing || (_selecting && _busy)
                    ? null
                    : _selecting
                        ? () => _toggleSelection(saved.asset.id)
                        : () => _openPreview(saved.asset),
                onPreview: _selecting && !_editing
                    ? () => _openPreview(saved.asset)
                    : null,
                onSave: null,
              ),
          };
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

class _LibrarySegmentBar extends StatelessWidget {
  const _LibrarySegmentBar({
    required this.selected,
    required this.savedCount,
    required this.enabled,
    required this.onChanged,
  });

  final _LibraryTab selected;
  final int savedCount;
  final bool enabled;
  final ValueChanged<_LibraryTab> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final isDark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final blurEnabled = glass.blurEnabled && !highContrast;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final trackColor = isDark
        ? Color.fromRGBO(36, 36, 40, blurEnabled ? 0.72 : 0.92)
        : (isCoffeePaper
            ? colors.surfaceContainerHighest
                .withValues(alpha: blurEnabled ? 0.84 : 0.96)
            : Colors.white.withValues(alpha: blurEnabled ? 0.68 : 0.92));
    final pillColor = isCoffeePaper
        ? colors.surface
        : (isDark
            ? Color.fromRGBO(58, 58, 64, blurEnabled ? 0.90 : 1.0)
            : colors.surface);
    final borderColor =
        isDark ? Colors.white.withValues(alpha: 0.14) : glass.border;
    final duration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 230);

    Widget buildTab({
      required _LibraryTab tab,
      required IconData icon,
      required String label,
      int? badgeCount,
    }) {
      final active = selected == tab;
      final activeFg = colors.onSurface;
      final inactiveFg = colors.onSurfaceVariant;

      return Expanded(
        child: Semantics(
          button: true,
          selected: active,
          enabled: enabled,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: !enabled || active ? null : () => onChanged(tab),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    icon,
                    size: 15,
                    color: active ? activeFg : inactiveFg,
                  ),
                  const SizedBox(width: 4.5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontSize: 13,
                        fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                        color: active ? activeFg : inactiveFg,
                      ),
                    ),
                  ),
                  if (badgeCount != null && badgeCount > 0) ...[
                    const SizedBox(width: 4.5),
                    AnimatedContainer(
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: active
                            ? (isCoffeePaper
                                ? colors.primaryContainer
                                : colors.primary.withValues(alpha: 0.16))
                            : colors.onSurface.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$badgeCount',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: active ? activeFg : inactiveFg,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter.grouped(
        enabled: blurEnabled,
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: Container(
          height: 40,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: trackColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
          ),
          child: Stack(
            children: [
              Positioned.fill(
                child: AnimatedAlign(
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  alignment: selected == _LibraryTab.online
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: 0.5,
                    heightFactor: 1.0,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: pillColor,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: borderColor),
                        boxShadow: !isDark
                            ? [
                                BoxShadow(
                                  color: colors.shadow.withValues(alpha: 0.06),
                                  blurRadius: 6,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
              Row(
                children: [
                  buildTab(
                    tab: _LibraryTab.online,
                    icon: Icons.public_outlined,
                    label: '在线目录',
                  ),
                  buildTab(
                    tab: _LibraryTab.saved,
                    icon: Icons.collections_bookmark_outlined,
                    label: '已保存',
                    badgeCount: savedCount,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SavedActionsMenuButton extends StatelessWidget {
  const _SavedActionsMenuButton({
    super.key,
    required this.enabled,
    required this.organizing,
    required this.canOrganize,
    required this.onSelected,
  });

  final bool enabled;
  final bool organizing;
  final bool canOrganize;
  final ValueChanged<_SavedAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;

    final bg = organizing
        ? (isCoffeePaper
            ? colors.onSurface
            : colors.primary.withValues(alpha: 0.16))
        : glass.field;
    final fg = organizing
        ? (isCoffeePaper ? colors.surface : colors.primary)
        : colors.onSurfaceVariant;
    final border = organizing && !isCoffeePaper
        ? colors.primary.withValues(alpha: 0.45)
        : glass.border;

    return StudioPopupMenuButton<_SavedAction>(
      tooltip: '功能栏',
      enabled: enabled,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      padding: EdgeInsets.zero,
      borderRadius: BorderRadius.circular(14),
      color: isDark ? colors.surfaceContainerHigh : colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: glass.border),
      ),
      onSelected: onSelected,
      itemBuilder: (menuContext) => [
        StudioPopupMenuItem<_SavedAction>(
          value: _SavedAction.importImages,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add_photo_alternate_outlined,
                  size: 18, color: colors.onSurfaceVariant),
              const SizedBox(width: 10),
              const Text('导入图片'),
            ],
          ),
        ),
        StudioPopupMenuItem<_SavedAction>(
          value: _SavedAction.createFolder,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.create_new_folder_outlined,
                  size: 18, color: colors.onSurfaceVariant),
              const SizedBox(width: 10),
              const Text('新建文件夹'),
            ],
          ),
        ),
        StudioPopupMenuItem<_SavedAction>(
          value: _SavedAction.toggleOrganize,
          enabled: canOrganize,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                organizing ? Icons.close_rounded : Icons.checklist_rounded,
                size: 18,
                color: !canOrganize
                    ? colors.onSurfaceVariant.withValues(alpha: 0.38)
                    : (organizing ? colors.primary : colors.onSurfaceVariant),
              ),
              const SizedBox(width: 10),
              Text(
                organizing ? '结束整理' : '整理图片',
                style: TextStyle(
                  color: !canOrganize
                      ? colors.onSurfaceVariant.withValues(alpha: 0.38)
                      : (organizing ? colors.primary : colors.onSurface),
                ),
              ),
            ],
          ),
        ),
      ],
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: enabled ? bg : bg.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: border),
        ),
        alignment: Alignment.center,
        child: Icon(
          organizing ? Icons.checklist_rounded : Icons.apps_rounded,
          size: 20,
          color: enabled ? fg : fg.withValues(alpha: 0.38),
        ),
      ),
    );
  }
}

class _LibraryFilterToggleButton extends StatelessWidget {
  const _LibraryFilterToggleButton({
    super.key,
    required this.expanded,
    required this.activeCount,
    required this.onTap,
  });

  final bool expanded;
  final int activeCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final highlighted = expanded || activeCount > 0;
    final bg = activeCount > 0
        ? (isCoffeePaper
            ? colors.onSurface
            : colors.primary.withValues(alpha: 0.16))
        : (expanded ? glass.panel : glass.field);
    final fg = activeCount > 0
        ? (isCoffeePaper ? colors.surface : colors.primary)
        : (expanded ? colors.onSurface : colors.onSurfaceVariant);

    return Tooltip(
      message: activeCount > 0
          ? '清除作品与分类筛选'
          : (expanded ? '收起筛选' : '按作品与分类筛选'),
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: highlighted && activeCount > 0 && !isCoffeePaper
                ? colors.primary.withValues(alpha: 0.45)
                : glass.border,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  activeCount > 0
                      ? Icons.filter_alt_rounded
                      : Icons.tune_rounded,
                  size: 19,
                  color: fg,
                ),
                if (activeCount > 0)
                  Positioned(
                    top: 7,
                    right: 7,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: colors.primary,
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

class _StudioActionChip extends StatelessWidget {
  const _StudioActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.highlighted = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final bg = highlighted
        ? (isCoffeePaper ? colors.onSurface : colors.primary)
        : glass.panel;
    final fg = highlighted
        ? (isCoffeePaper ? colors.surface : colors.onPrimary)
        : colors.onSurface;
    final disabled = onTap == null;

    return Material(
      color: disabled ? bg.withValues(alpha: 0.5) : bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: highlighted ? bg : glass.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 11,
            vertical: 7.5,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: disabled
                    ? fg.withValues(alpha: 0.42)
                    : (highlighted ? fg : colors.onSurfaceVariant),
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: disabled ? fg.withValues(alpha: 0.42) : fg,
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

class _MoveDestinationTile extends StatelessWidget {
  const _MoveDestinationTile({
    required this.icon,
    required this.iconColor,
    required this.iconBackground,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.trailingCount,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBackground;
  final String title;
  final String? subtitle;
  final int? trailingCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: iconBackground,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: glass.border),
                  ),
                  child: Icon(icon, size: 19, color: iconColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontSize: 11.5,
                          ),
                        ),
                    ],
                  ),
                ),
                if (trailingCount != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: glass.field,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$trailingCount 张',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.onSurfaceVariant,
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

class _ReferenceFilter extends StatelessWidget {
  const _ReferenceFilter({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final String? value;
  final List<String> options;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final active = value != null;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: active
            ? (isCoffeePaper
                ? colors.primaryContainer
                : colors.primary.withValues(alpha: 0.14))
            : glass.panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: active ? colors.primary.withValues(alpha: 0.45) : glass.border,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        child: Row(
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? colors.primary : colors.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  isExpanded: true,
                  isDense: true,
                  borderRadius: BorderRadius.circular(14),
                  dropdownColor:
                      isDark ? colors.surfaceContainerHigh : colors.surface,
                  icon: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: active ? colors.primary : colors.onSurfaceVariant,
                  ),
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    color: colors.onSurface,
                  ),
                  value: value ?? '',
                  onChanged: options.isEmpty
                      ? null
                      : (option) => onChanged(option == '' ? null : option),
                  items: [
                    DropdownMenuItem(value: '', child: Text(label)),
                    for (final option in options)
                      DropdownMenuItem(
                        value: option,
                        child: Text(
                          option,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
}

class _ReferenceCard extends StatefulWidget {
  const _ReferenceCard({
    super.key,
    required this.repository,
    required this.asset,
    required this.saved,
    required this.showSave,
    required this.selectable,
    required this.selected,
    required this.onOpen,
    required this.onPreview,
    required this.onSave,
  });

  final CharacterReferenceCatalogRepository repository;
  final CharacterReferenceAsset asset;
  final SavedCharacterReference? saved;
  final bool showSave;
  final bool selectable;
  final bool selected;
  final VoidCallback? onOpen;
  final VoidCallback? onPreview;
  final VoidCallback? onSave;

  @override
  State<_ReferenceCard> createState() => _ReferenceCardState();
}

class _ReferenceCardState extends State<_ReferenceCard> {
  bool _pressed = false;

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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final animDuration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 160);

    final card = AnimatedScale(
      scale: _pressed && widget.onOpen != null ? 0.974 : 1.0,
      duration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 130),
      curve: Curves.easeOutCubic,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            if (widget.selected)
              BoxShadow(
                color: colors.primary.withValues(alpha: isDark ? 0.34 : 0.24),
                blurRadius: 14,
                spreadRadius: 0.5,
              )
            else
              BoxShadow(
                color: (isDark ? Colors.black : colors.shadow)
                    .withValues(alpha: isDark ? 0.28 : 0.08),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
          ],
        ),
        child: _FlowingSelectionBorder(
          key: ValueKey('reference-flowing-border-${widget.asset.id}'),
          selected: widget.selected,
          borderRadius: 18,
          reduceMotion: reduceMotion,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: glass.stage),
                _ReferenceImage(
                  repository: widget.repository,
                  asset: widget.asset,
                  localPath: widget.saved?.path,
                  compact: true,
                  fit: BoxFit.cover,
                  alignment: Alignment.topCenter,
                ),
                // Bottom gradient scrim for crisp single-line filename legibility
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 62,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.45, 1.0],
                          colors: [
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.34),
                            Colors.black.withValues(alpha: 0.74),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // Filename only — no bottom bar, divider, or subtitle metadata
                Positioned(
                  left: 10,
                  right: 10,
                  bottom: 9,
                  child: IgnorePointer(
                    child: Text(
                      widget.asset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        shadows: const [
                          Shadow(
                            color: Color(0x8A000000),
                            blurRadius: 6,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: widget.selected ? 1.0 : 0.0,
                    duration: animDuration,
                    child: ColoredBox(
                      color: colors.primary.withValues(alpha: 0.12),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: widget.onOpen,
                      onLongPress: widget.onPreview,
                      onHighlightChanged:
                          widget.onOpen == null ? null : _setPressed,
                    ),
                  ),
                ),
                if (!widget.selected)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.12)
                                : glass.border,
                            width: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.selectable || widget.selected)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: IgnorePointer(
                      child: AnimatedSwitcher(
                        duration: animDuration,
                        transitionBuilder: (child, anim) => ScaleTransition(
                          scale: CurvedAnimation(
                            parent: anim,
                            curve: Curves.easeOutBack,
                          ),
                          child: FadeTransition(opacity: anim, child: child),
                        ),
                        child: widget.selected
                            ? DecoratedBox(
                                key: ValueKey(
                                    'reference-selected-${widget.asset.id}'),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: colors.primary,
                                  border:
                                      Border.all(color: glass.panel, width: 2),
                                  boxShadow: [
                                    BoxShadow(
                                      color:
                                          Colors.black.withValues(alpha: 0.22),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(Icons.check_rounded,
                                      size: 16, color: colors.onPrimary),
                                ),
                              )
                            : Container(
                                key: ValueKey(
                                    'reference-unselected-${widget.asset.id}'),
                                width: 22,
                                height: 22,
                                margin: const EdgeInsets.all(1),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black.withValues(alpha: 0.18),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.92),
                                    width: 1.8,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color:
                                          Colors.black.withValues(alpha: 0.24),
                                      blurRadius: 4,
                                      offset: const Offset(0, 1),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ),
                if (widget.onPreview != null)
                  Positioned(
                    top: 6,
                    left: 6,
                    child: IconButton(
                      tooltip: '预览参考图',
                      onPressed: widget.onPreview,
                      icon: const Icon(Icons.zoom_in_rounded, size: 16),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(30, 30),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.black.withValues(alpha: 0.44),
                        side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.22)),
                      ),
                    ),
                  ),
                if (widget.showSave)
                  Positioned(
                    top: 6,
                    right: 6,
                    child: IconButton(
                      key: ValueKey('reference-save-${widget.asset.id}'),
                      onPressed: widget.onSave,
                      tooltip: widget.saved == null ? '保存参考图' : '已保存',
                      icon: Icon(
                        widget.saved == null
                            ? Icons.download_rounded
                            : Icons.download_done_rounded,
                        size: 17,
                      ),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(32, 32),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        foregroundColor: Colors.white,
                        disabledForegroundColor: Colors.white,
                        backgroundColor: Colors.black.withValues(alpha: 0.48),
                        disabledBackgroundColor: const Color(0xCC2E7D5B),
                        side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.20)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return Semantics(
      selected:
          widget.onPreview == null && !widget.selected ? null : widget.selected,
      child: card,
    );
  }
}

class _FlowingSelectionBorder extends StatefulWidget {
  const _FlowingSelectionBorder({
    super.key,
    required this.selected,
    required this.borderRadius,
    required this.reduceMotion,
    required this.child,
  });

  final bool selected;
  final double borderRadius;
  final bool reduceMotion;
  final Widget child;

  @override
  State<_FlowingSelectionBorder> createState() =>
      _FlowingSelectionBorderState();
}

class _FlowingSelectionBorderState extends State<_FlowingSelectionBorder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  );

  @override
  void initState() {
    super.initState();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant _FlowingSelectionBorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected != widget.selected ||
        oldWidget.reduceMotion != widget.reduceMotion) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    if (widget.selected && !widget.reduceMotion) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else if (_controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;

    final Color accent;
    final Color highlight;
    if (isCoffeePaper) {
      accent = const Color(0xFFF09A72);
      highlight = const Color(0xFFFFF5EB);
    } else if (isDark) {
      accent = const Color(0xFF8CC8FF);
      highlight = Colors.white;
    } else {
      accent = const Color(0xFF9AC2EC);
      highlight = Colors.white;
    }

    return CustomPaint(
      foregroundPainter: _FlowingBorderPainter(
        animation: widget.selected && !widget.reduceMotion ? _controller : null,
        selected: widget.selected,
        reduceMotion: widget.reduceMotion,
        borderRadius: widget.borderRadius,
        baseColor: colors.primary,
        accentColor: accent,
        highlightColor: highlight,
      ),
      child: widget.child,
    );
  }
}

class _FlowingBorderPainter extends CustomPainter {
  _FlowingBorderPainter({
    required this.animation,
    required this.selected,
    required this.reduceMotion,
    required this.borderRadius,
    required this.baseColor,
    required this.accentColor,
    required this.highlightColor,
  }) : super(repaint: animation);

  final Animation<double>? animation;
  final bool selected;
  final bool reduceMotion;
  final double borderRadius;
  final Color baseColor;
  final Color accentColor;
  final Color highlightColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (!selected || size.isEmpty) return;

    final rect = Offset.zero & size;
    final rrect =
        RRect.fromRectAndRadius(rect, Radius.circular(borderRadius)).deflate(1.5);

    // Steady luminous base highlight along the entire rounded border
    final basePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..color = baseColor.withValues(alpha: 0.80);
    canvas.drawRRect(rrect, basePaint);

    if (reduceMotion) return;

    final angle = (animation?.value ?? 0.0) * math.pi * 2;
    final shader = SweepGradient(
      colors: [
        accentColor.withValues(alpha: 0.0),
        accentColor.withValues(alpha: 0.58),
        highlightColor,
        accentColor.withValues(alpha: 0.58),
        accentColor.withValues(alpha: 0.0),
        accentColor.withValues(alpha: 0.0),
        accentColor.withValues(alpha: 0.45),
        highlightColor.withValues(alpha: 0.90),
        accentColor.withValues(alpha: 0.45),
        accentColor.withValues(alpha: 0.0),
      ],
      stops: const [0.0, 0.10, 0.18, 0.26, 0.38, 0.50, 0.60, 0.68, 0.76, 1.0],
      transform: GradientRotation(angle),
    ).createShader(rect);

    final glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 4.0)
      ..shader = shader;
    canvas.drawRRect(rrect, glowPaint);

    final corePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..shader = shader;
    canvas.drawRRect(rrect, corePaint);
  }

  @override
  bool shouldRepaint(_FlowingBorderPainter oldDelegate) =>
      oldDelegate.selected != selected ||
      oldDelegate.reduceMotion != reduceMotion ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.accentColor != accentColor ||
      oldDelegate.highlightColor != highlightColor ||
      oldDelegate.animation != animation;
}

class _ReferencePreview extends StatelessWidget {
  const _ReferencePreview({
    required this.asset,
    required this.saved,
    required this.repository,
    required this.working,
    required this.canGoBack,
    required this.progress,
    required this.onSave,
    required this.onApplyPrecise,
    required this.onApplyVibe,
    required this.onRemove,
    required this.applyUnavailableReason,
  });

  final CharacterReferenceAsset asset;
  final SavedCharacterReference? saved;
  final CharacterReferenceCatalogRepository repository;
  final bool working;
  final bool canGoBack;
  final Widget progress;
  final VoidCallback? onSave;
  final VoidCallback? onApplyPrecise;
  final VoidCallback? onApplyVibe;
  final VoidCallback? onRemove;
  final String? applyUnavailableReason;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isCoffeePaper = glass.appearanceMode == AppearanceMode.coffeePaper;
    final subtitle = [asset.game, asset.category, asset.variant]
        .where((part) => part.isNotEmpty)
        .join(' · ');

    return StudioScaffold(
      appBar: AppBar(
        title: Text(asset.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        leading: canGoBack
            ? null
            : const IconButton(
                onPressed: null,
                tooltip: '返回',
                icon: BackButtonIcon(),
              ),
        actions: [
          if (onRemove != null)
            IconButton(
              onPressed: working ? null : onRemove,
              tooltip: '移除已保存的参考图',
              icon: Icon(
                Icons.delete_outline_rounded,
                color: colors.error.withValues(alpha: 0.9),
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            children: [
              _AdaptivePreviewFrame(
                key: ValueKey('reference-preview-frame-${asset.id}'),
                repository: repository,
                asset: asset,
                localPath: saved?.path,
                maxWidth: math.max(160.0, constraints.maxWidth - 32.0),
                maxHeight: (constraints.maxHeight * 0.62).clamp(200.0, 560.0),
                allowFullscreen: !working,
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: glass.panel,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: glass.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      asset.name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (asset.width > 0 && asset.height > 0 ||
                        asset.bytes > 0 ||
                        saved != null) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          if (asset.width > 0 && asset.height > 0)
                            _MetadataPill(
                              icon: Icons.aspect_ratio_rounded,
                              label: '${asset.width} × ${asset.height}',
                            ),
                          if (asset.bytes > 0)
                            _MetadataPill(
                              icon: Icons.data_usage_rounded,
                              label: _formatBytes(asset.bytes),
                            ),
                          if (saved != null)
                            const _MetadataPill(
                              icon: Icons.offline_pin_outlined,
                              label: '已保存，可离线使用',
                              accent: true,
                            ),
                        ],
                      ),
                    ],
                    progress,
                    if (onSave != null ||
                        onApplyPrecise != null ||
                        onApplyVibe != null) ...[
                      const SizedBox(height: 14),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (onApplyPrecise != null)
                            FilledButton.icon(
                              onPressed: working ? null : onApplyPrecise,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(48, 44),
                                backgroundColor: isCoffeePaper
                                    ? colors.onSurface
                                    : colors.primary,
                                foregroundColor: isCoffeePaper
                                    ? colors.surface
                                    : colors.onPrimary,
                              ),
                              icon: const Icon(Icons.person_pin_outlined,
                                  size: 18),
                              label: const Text('用作角色精确参考'),
                            ),
                          if (onApplyVibe != null)
                            FilledButton.tonalIcon(
                              onPressed: working ? null : onApplyVibe,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(48, 44),
                              ),
                              icon: const Icon(Icons.auto_awesome_outlined,
                                  size: 18),
                              label: const Text('用作氛围转移'),
                            ),
                          if (onSave != null)
                            OutlinedButton.icon(
                              onPressed: working ? null : onSave,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(48, 44),
                                side: BorderSide(color: glass.border),
                              ),
                              icon: const Icon(Icons.download_rounded, size: 18),
                              label: const Text('保存参考图'),
                            ),
                        ],
                      ),
                    ],
                    if (onApplyPrecise == null &&
                        onApplyVibe == null &&
                        applyUnavailableReason != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: glass.field,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: glass.border),
                        ),
                        child: Text(
                          applyUnavailableReason!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetadataPill extends StatelessWidget {
  const _MetadataPill({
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
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _AdaptivePreviewFrame extends StatefulWidget {
  const _AdaptivePreviewFrame({
    super.key,
    required this.repository,
    required this.asset,
    required this.localPath,
    required this.maxWidth,
    required this.maxHeight,
    required this.allowFullscreen,
  });

  final CharacterReferenceCatalogRepository repository;
  final CharacterReferenceAsset asset;
  final String? localPath;
  final double maxWidth;
  final double maxHeight;
  final bool allowFullscreen;

  @override
  State<_AdaptivePreviewFrame> createState() => _AdaptivePreviewFrameState();
}

class _AdaptivePreviewFrameState extends State<_AdaptivePreviewFrame> {
  double? _resolvedRatio;
  ImageStream? _stream;
  ImageStreamListener? _listener;

  @override
  void initState() {
    super.initState();
    _resolveIntrinsicAspect();
  }

  @override
  void didUpdateWidget(covariant _AdaptivePreviewFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id ||
        oldWidget.localPath != widget.localPath ||
        oldWidget.asset.width != widget.asset.width ||
        oldWidget.asset.height != widget.asset.height) {
      _clearStream();
      _resolvedRatio = null;
      _resolveIntrinsicAspect();
    }
  }

  @override
  void dispose() {
    _clearStream();
    super.dispose();
  }

  void _clearStream() {
    if (_stream != null && _listener != null) {
      _stream!.removeListener(_listener!);
    }
    _stream = null;
    _listener = null;
  }

  Future<void> _resolveIntrinsicAspect() async {
    if (widget.asset.width > 0 && widget.asset.height > 0) return;
    final path =
        widget.localPath ?? await widget.repository.previewPath(widget.asset);
    if (!mounted || path == null) return;
    final stream = FileImage(File(path)).resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!mounted) {
          stream.removeListener(listener);
          return;
        }
        final w = info.image.width;
        final h = info.image.height;
        stream.removeListener(listener);
        _stream = null;
        _listener = null;
        if (w > 0 && h > 0) {
          setState(() => _resolvedRatio = w / h);
        }
      },
      onError: (_, __) {
        stream.removeListener(listener);
        _stream = null;
        _listener = null;
      },
    );
    _stream = stream;
    _listener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final rawRatio = widget.asset.width > 0 && widget.asset.height > 0
        ? widget.asset.width / widget.asset.height
        : (_resolvedRatio ?? 0.80);
    final effectiveRatio = rawRatio.clamp(0.58, 2.2);

    var frameW = widget.maxWidth;
    var frameH = frameW / effectiveRatio;
    if (frameH > widget.maxHeight) {
      frameH = widget.maxHeight;
      frameW = frameH * effectiveRatio;
    }

    return Center(
      child: Container(
        width: frameW,
        height: frameH,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: (isDark ? Colors.black : colors.shadow)
                  .withValues(alpha: isDark ? 0.36 : 0.10),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: glass.stage),
              _ReferenceImage(
                repository: widget.repository,
                asset: widget.asset,
                localPath: widget.localPath,
                fit: BoxFit.cover,
                alignment: Alignment.center,
                allowFullscreen: widget.allowFullscreen,
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.14)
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
    );
  }
}

ImageProvider _coverResizeProvider(
  String path, {
  required double boxWidth,
  required double boxHeight,
  required double dpr,
  int assetWidth = 0,
  int assetHeight = 0,
  int maxDecodeExtent = 1600,
}) {
  final fileProvider = FileImage(File(path));
  if (!boxWidth.isFinite ||
      !boxHeight.isFinite ||
      boxWidth <= 0 ||
      boxHeight <= 0) {
    return fileProvider;
  }
  final targetW = (boxWidth * dpr).clamp(64.0, maxDecodeExtent.toDouble());
  final targetH = (boxHeight * dpr).clamp(64.0, maxDecodeExtent.toDouble());
  if (assetWidth > 0 && assetHeight > 0) {
    final scale = math.max(targetW / assetWidth, targetH / assetHeight);
    if (scale >= 1.0) {
      return ResizeImage(
        fileProvider,
        width: assetWidth,
        height: assetHeight,
      );
    }
    return ResizeImage(
      fileProvider,
      width: math.max(1, (assetWidth * scale).round()),
      height: math.max(1, (assetHeight * scale).round()),
    );
  }
  final squareBound =
      (math.max(targetW, targetH) * 1.35).round().clamp(64, maxDecodeExtent);
  return ResizeImage(
    fileProvider,
    width: squareBound,
    height: squareBound,
    policy: ResizeImagePolicy.fit,
  );
}

class _ReferenceImage extends StatefulWidget {
  const _ReferenceImage({
    required this.repository,
    required this.asset,
    required this.localPath,
    this.compact = false,
    this.allowFullscreen = false,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.topCenter,
  });

  final CharacterReferenceCatalogRepository repository;
  final CharacterReferenceAsset asset;
  final String? localPath;
  final bool compact;
  final bool allowFullscreen;
  final BoxFit fit;
  final AlignmentGeometry alignment;

  @override
  State<_ReferenceImage> createState() => _ReferenceImageState();
}

class _ReferenceImageState extends State<_ReferenceImage> {
  Future<String?>? _preview;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ReferenceImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id ||
        !listEquals(
            oldWidget.asset.thumbnailUrls, widget.asset.thumbnailUrls) ||
        oldWidget.repository != widget.repository ||
        oldWidget.localPath != widget.localPath) {
      _load();
    }
  }

  void _load() {
    _preview = widget.localPath != null
        ? null
        : Future.sync(() => widget.repository.previewPath(widget.asset));
  }

  Widget _unavailable() => widget.compact
      ? Center(
          child: Icon(
            Icons.image_not_supported_outlined,
            size: 24,
            color: Theme.of(context)
                .colorScheme
                .onSurfaceVariant
                .withValues(alpha: 0.45),
          ),
        )
      : _ReferenceMessage(
          icon: Icons.image_not_supported_outlined,
          label: '参考图预览加载失败',
          onRetry: widget.localPath == null ? () => setState(_load) : null,
        );

  Widget _image(String path) => LayoutBuilder(
        builder: (context, constraints) {
          final ratio = MediaQuery.devicePixelRatioOf(context);
          final provider = _coverResizeProvider(
            path,
            boxWidth: constraints.maxWidth,
            boxHeight: constraints.maxHeight,
            dpr: ratio,
            assetWidth: widget.asset.width,
            assetHeight: widget.asset.height,
            maxDecodeExtent: 1600,
          );
          return Image(
            image: provider,
            fit: widget.fit,
            alignment: widget.alignment,
            semanticLabel: widget.asset.name,
            errorBuilder: (_, __, ___) => _unavailable(),
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (!widget.allowFullscreen || frame == null) return child;
              return Stack(
                fit: StackFit.expand,
                children: [
                  child,
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: IconButton(
                      tooltip: '全屏预览',
                      onPressed: () =>
                          showFullscreenImagePreview(context, imagePath: path),
                      icon: const Icon(Icons.fullscreen_rounded, size: 20),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(38, 38),
                        padding: EdgeInsets.zero,
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.black.withValues(alpha: 0.54),
                        side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.22)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      );

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: FrostedTheme.of(context).stage,
        child: switch (widget.localPath) {
          final path? => _image(path),
          null => FutureBuilder<String?>(
              future: _preview,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: CupertinoActivityIndicator(radius: 10),
                  );
                }
                final path = snapshot.data;
                return path == null ? _unavailable() : _image(path);
              },
            ),
        },
      );
}

class _ReferenceProgress extends StatelessWidget {
  const _ReferenceProgress({required this.progress, required this.onCancel});

  final ValueListenable<_Progress?> progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_Progress?>(
        valueListenable: progress,
        builder: (context, state, _) {
          if (state == null) return const SizedBox.shrink();
          final theme = Theme.of(context);
          final glass = FrostedTheme.of(context);
          return Container(
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
            decoration: BoxDecoration(
              color: glass.panel,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: glass.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        state.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (state.canCancel)
                      TextButton(
                        onPressed: onCancel,
                        style: TextButton.styleFrom(
                          minimumSize: const Size(40, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('取消下载'),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: state.value,
                    minHeight: 4,
                  ),
                ),
              ],
            ),
          );
        },
      );
}

class _ReferenceMessage extends StatelessWidget {
  const _ReferenceMessage(
      {required this.icon, required this.label, this.onRetry});

  final IconData icon;
  final String label;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: glass.field,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: glass.border),
              ),
              child: Icon(icon, size: 26, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 12),
              FilledButton.tonal(
                onPressed: onRetry,
                style: FilledButton.styleFrom(
                  minimumSize: const Size(92, 40),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('重试'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String description,
  required String label,
  bool destructive = false,
}) async =>
    await showStudioAlertDialog<bool>(
      context: context,
      builder: (dialogContext) => StudioAlertDialog(
        title: Text(title),
        content: Text(description),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDefaultAction: !destructive,
            isDestructiveAction: destructive,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(label),
          ),
        ],
      ),
    ) ??
    false;

void _notice(BuildContext context, String message) {
  showFloatingToast(context, message);
}

String _errorText(Object error, String fallback) => switch (error) {
      FormatException(:final message) when message.isNotEmpty => message,
      StateError(:final message) when message.toString().isNotEmpty =>
        message.toString(),
      _ => fallback,
    };

String _formatBytes(int bytes) {
  const kib = 1024;
  const mib = kib * kib;
  if (bytes < kib) return '$bytes B';
  if (bytes < mib) return '${(bytes / kib).toStringAsFixed(1)} KB';
  return '${(bytes / mib).toStringAsFixed(1)} MB';
}
