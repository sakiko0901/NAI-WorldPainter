import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:nai_huishi/presentation/widgets/prompt_tag_field.dart';
import 'package:nai_huishi/presentation/widgets/batch_generation_control.dart';
import 'package:nai_huishi/presentation/widgets/inpaint_brush_sheet.dart';
import 'package:nai_huishi/presentation/widgets/prompt_editor_field.dart';
import 'package:nai_huishi/presentation/widgets/emphasis_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/core/services/app_update_install_guard.dart';
import 'package:nai_huishi/core/services/background_keepalive_service.dart';
import 'package:nai_huishi/data/datasources/local/inpaint_workspace_draft_store.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/domain/entities/inpaint_workspace.dart';
import 'package:nai_huishi/domain/entities/inpaint_source_transparency.dart';
import 'package:nai_huishi/domain/repositories/history_repository.dart';
import 'package:nai_huishi/domain/services/inpaint_rasterizer.dart';
import 'package:nai_huishi/core/queue/generation_queue.dart';
import 'package:nai_huishi/core/utils/batch_delay_strategy.dart';
import 'package:nai_huishi/domain/usecases/save_image.dart';
import 'package:nai_huishi/core/utils/image_utils.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/history_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/floating_toast.dart';
import 'package:nai_huishi/presentation/widgets/inpaint_canvas_painter.dart';
import 'package:nai_huishi/presentation/widgets/inpaint_comparison.dart';
import 'package:nai_huishi/presentation/widgets/inpaint_stream_preview.dart';
import 'package:nai_huishi/presentation/widgets/character_position_editor.dart';
import 'package:nai_huishi/presentation/controllers/inpaint_preview_scheduler.dart';
import 'package:nai_huishi/presentation/controllers/inpaint_mask_controller.dart';

/// 工作区顶部的选择模式。
enum InpaintUiMode {
  view, // 整体移动：图片与输出框同步
  image, // 移动源图：输出框固定
  frame, // 移动输出框：源图固定
  brush, // 绘制当前图层
  erase, // 擦除当前图层
}

// ============================================================================
// 后台 isolate 图像处理（避免 UI 主线程长时间阻塞触发 ANR 闪退）。
// ============================================================================

/// 图片文件解码：返回 PNG 字节（RGBA）+ 宽高。
class _DecodeImageInput {
  final Uint8List fileBytes;
  const _DecodeImageInput(this.fileBytes);
}

class _DecodeImageResult {
  final Uint8List pngBytes;
  final InpaintSourceTransparency transparency;
  final int width;
  final int height;
  const _DecodeImageResult(
      this.pngBytes, this.width, this.height, this.transparency);
}

_DecodeImageResult _decodeImageIsolate(_DecodeImageInput input) {
  final decoded = img.decodeImage(input.fileBytes);
  if (decoded == null) {
    throw const FormatException('无法解码图片');
  }
  final rgba = decoded.convert(numChannels: 4);
  return _DecodeImageResult(
    Uint8List.fromList(img.encodePng(rgba)),
    rgba.width,
    rgba.height,
    InpaintSourceTransparency.fromImage(rgba),
  );
}

/// 光栅化 + 编码：选择框世界坐标 → base 图 / 工作区图 / 遮罩 PNG。
class _RasterizeInput {
  final Uint8List sourcePng;
  final List<InpaintStroke> strokes;
  final InpaintViewport worldRect;
  final int outputWidth;
  final int outputHeight;
  final int expandPixels;
  final List<_CompositeLayerInput> comparisonLayers;
  const _RasterizeInput({
    required this.sourcePng,
    required this.strokes,
    required this.worldRect,
    required this.outputWidth,
    required this.outputHeight,
    required this.expandPixels,
    this.comparisonLayers = const [],
  });
}

class _RasterizeResult {
  final Uint8List basePng;
  final Uint8List maskPng;
  final Uint8List comparisonBasePng;
  final Uint8List requestMaskPng;
  const _RasterizeResult(
      this.basePng, this.maskPng, this.comparisonBasePng, this.requestMaskPng);
}

_RasterizeResult _rasterizeIsolate(_RasterizeInput input) {
  final source = img.decodePng(input.sourcePng);
  if (source == null) throw const FormatException('源图解码失败');
  const rasterizer = InpaintRasterizer();
  final composed = input.strokes.any(
    (stroke) => stroke.target == InpaintPaintTarget.image,
  )
      ? rasterizer.composeBase(source: source, strokes: input.strokes)
      : source;
  final result = rasterizer.rasterize(
    source: composed,
    worldRect: input.worldRect,
    outputWidth: input.outputWidth,
    outputHeight: input.outputHeight,
    strokes: input.strokes,
    expandPixels: input.expandPixels,
    preserveRoundBrush: true,
  );
  final basePng = Uint8List.fromList(img.encodePng(result.image));
  var comparisonBasePng = basePng;
  if (input.comparisonLayers.isNotEmpty) {
    final comparisonBase = img.Image.from(result.image);
    for (final entry in input.comparisonLayers) {
      final layer = img.decodePng(entry.imagePng);
      if (layer == null) throw const FormatException('结果图层解码失败');
      final placed = rasterizer.rasterize(
        source: layer,
        sourceBounds: entry.worldRect,
        worldRect: input.worldRect,
        outputWidth: input.outputWidth,
        outputHeight: input.outputHeight,
        strokes: const [],
      );
      img.compositeImage(comparisonBase, placed.image);
    }
    comparisonBasePng = Uint8List.fromList(img.encodePng(comparisonBase));
  }
  return _RasterizeResult(
    basePng,
    rasterizer.encodeMask(result.mask, alignToLatentGrid: false),
    comparisonBasePng,
    rasterizer.encodeMask(result.mask),
  );
}

/// 候选转为带蒙版透明度的独立结果图层。
class _MaskLayerInput {
  final Uint8List basePng;
  final Uint8List maskPng;
  final Uint8List generatedPng;
  final int featherPixels;
  const _MaskLayerInput({
    required this.basePng,
    required this.maskPng,
    required this.generatedPng,
    required this.featherPixels,
  });
}

class _CandidateImages {
  final Uint8List layerPng;
  final Uint8List comparisonPng;
  const _CandidateImages(this.layerPng, this.comparisonPng);
}

_CandidateImages _maskLayerIsolate(_MaskLayerInput input) {
  final base = img.decodePng(input.basePng);
  final mask = img.decodePng(input.maskPng);
  final generated = img.decodePng(input.generatedPng);
  if (base == null || mask == null || generated == null) {
    throw const FormatException('候选图片解码失败');
  }
  const rasterizer = InpaintRasterizer();
  final layer = rasterizer.maskGeneratedLayer(
    generated: generated,
    mask: mask,
    outwardFeatherPixels: input.featherPixels,
    base: base,
    clipToMask: true,
  );
  img.compositeImage(base, layer);
  return _CandidateImages(
    Uint8List.fromList(img.encodePng(layer)),
    Uint8List.fromList(img.encodePng(base)),
  );
}

class _CompositeLayerInput {
  final Uint8List imagePng;
  final InpaintViewport worldRect;

  const _CompositeLayerInput(this.imagePng, this.worldRect);
}

class _CompositeWorkspaceInput {
  final Uint8List sourcePng;
  final List<InpaintStroke> strokes;
  final List<_CompositeLayerInput> layers;

  const _CompositeWorkspaceInput(this.sourcePng, this.strokes, this.layers);
}

Uint8List _composeWorkspaceIsolate(_CompositeWorkspaceInput input) {
  final source = img.decodePng(input.sourcePng);
  if (source == null) throw const FormatException('原图解码失败');
  final layers = <InpaintRasterLayer>[];
  for (final layer in input.layers) {
    final image = img.decodePng(layer.imagePng);
    if (image == null) throw const FormatException('结果图层解码失败');
    layers.add(InpaintRasterLayer(image: image, worldRect: layer.worldRect));
  }
  final composite = const InpaintRasterizer().composeLayers(
    source: source,
    strokes: input.strokes,
    layers: layers,
  );
  return Uint8List.fromList(img.encodePng(composite));
}

/// 遮罩预览与提交共用精确轮廓，后台完成采样与蓝色边缘着色。
class _MaskPreviewInput {
  final Uint8List? sourcePng;
  final InpaintSourceTransparency transparency;
  final List<InpaintStroke> strokes;
  final InpaintViewport worldRect;
  final int outputWidth;
  final int outputHeight;
  final int expandPixels;
  final int borderPixels;
  const _MaskPreviewInput({
    required this.sourcePng,
    required this.transparency,
    required this.strokes,
    required this.worldRect,
    required this.outputWidth,
    required this.outputHeight,
    required this.expandPixels,
    required this.borderPixels,
  });
}

Uint8List _maskPreviewIsolate(_MaskPreviewInput input) {
  const rasterizer = InpaintRasterizer();
  final img.Image mask;
  if (input.sourcePng == null) {
    mask = rasterizer.rasterizeMask(
      source: input.transparency,
      worldRect: input.worldRect,
      outputWidth: input.outputWidth,
      outputHeight: input.outputHeight,
      strokes: input.strokes,
      expandPixels: input.expandPixels,
      preserveRoundBrush: true,
    );
  } else {
    final source = img.decodePng(input.sourcePng!);
    if (source == null) throw const FormatException('源图解码失败');
    final composed =
        rasterizer.composeBase(source: source, strokes: input.strokes);
    mask = rasterizer
        .rasterize(
          source: composed,
          worldRect: input.worldRect,
          outputWidth: input.outputWidth,
          outputHeight: input.outputHeight,
          strokes: input.strokes,
          expandPixels: input.expandPixels,
          preserveRoundBrush: true,
        )
        .mask;
  }
  final aligned = mask;
  final preview = img.Image(
    width: aligned.width,
    height: aligned.height,
    numChannels: 4,
  );
  for (var y = 0; y < aligned.height; y++) {
    for (var x = 0; x < aligned.width; x++) {
      final selected = aligned.getPixel(x, y).r > 0;
      var edge = false;
      if (selected) {
        for (var distance = 1; distance <= input.borderPixels; distance++) {
          if (x - distance < 0 ||
              y - distance < 0 ||
              x + distance >= aligned.width ||
              y + distance >= aligned.height ||
              aligned.getPixel(x - distance, y).r == 0 ||
              aligned.getPixel(x + distance, y).r == 0 ||
              aligned.getPixel(x, y - distance).r == 0 ||
              aligned.getPixel(x, y + distance).r == 0) {
            edge = true;
            break;
          }
        }
      }
      if (edge) {
        preview.setPixelRgba(x, y, 128, 216, 255, 255);
      } else {
        preview.setPixelRgba(x, y, 33, 150, 243, selected ? 128 : 0);
      }
    }
  }
  return Uint8List.fromList(img.encodePng(preview));
}

enum _GestureKind { none, draw, moveBox, panScene, moveGlobal }

/// 局部重绘工作区（嵌入生成页内的圆角卡片组件）。
class InpaintWorkspaceCard extends StatefulWidget {
  const InpaintWorkspaceCard({
    super.key,
    this.workspaceHeight,
    this.nextBatchDelay,
  });

  final double? workspaceHeight;
  final BatchDelayProvider? nextBatchDelay;

  /// 工作区手势激活中（绘制遮罩/拖框/移动图片/对比拖动）。
  /// 生成页监听它来锁定页面滚动，避免涂抹遮罩时页面跟着移动。
  static final ValueNotifier<bool> gestureActive = ValueNotifier(false);

  @override
  State<InpaintWorkspaceCard> createState() => _InpaintWorkspaceCardState();
}

class _InpaintWorkspaceCardState extends State<InpaintWorkspaceCard>
    with
        AutomaticKeepAliveClientMixin<InpaintWorkspaceCard>,
        SingleTickerProviderStateMixin,
        WidgetsBindingObserver {
  static const double _boxMinSize = 48;
  static const double _snapTolerancePx = 8;

  final _picker = ImagePicker();
  late final GenerationViewModel _generation;
  late final GenerationQueue _queue;
  late final SaveImageUseCase _saveImage;
  InpaintWorkspaceDraftStore? _draftStore;
  final CancellableDelay _batchDelay = CancellableDelay();
  final _promptController = TextEditingController();
  final _negativeController = TextEditingController();
  List<CharacterSpec> _characterSnapshot = const [];

  Duration _nextBatchDelay() =>
      widget.nextBatchDelay?.call() ??
      BatchDelayStrategy.standard.nextDelay();

  String? _sourcePath;
  String? _persistedSourcePath;

  /// 源图 RGBA PNG 字节（后台 isolate 复用），以及宽高。
  Uint8List? _sourcePngBytes;
  InpaintSourceTransparency? _sourceTransparency;
  int _sourceWidth = 0;
  int _sourceHeight = 0;
  InpaintTransform _transform = const InpaintTransform();

  /// 屏幕坐标下的选择框，宽高比固定为输出分辨率。
  InpaintBox? _box;
  InpaintViewport? _pendingRestoredWorldBox;
  Size _stageSize = Size.zero;

  final List<InpaintStroke> _strokes = [];
  final List<List<InpaintStroke>> _undo = [];
  final List<List<InpaintStroke>> _redo = [];
  final List<InpaintResultLayer> _resultLayers = [];
  final List<InpaintReviewCandidate> _candidates = [];
  final _streamFrame = ValueNotifier<GenerationFrame?>(null);
  Uint8List? _streamMaskBytes;
  String? _selectedCandidateId;
  bool _reviewOpen = false;
  int _brushSizeLevel = 3;
  double get _brushSize => _brushSizeLevel * 16.0;
  bool _brushSheetOpen = false;
  int _expandPixels = 8;
  int _featherPixels = 8;
  double _inpaintStrength = 0.96;
  bool _showMask = true;
  bool _disabledOriginalImage = false;
  bool _colorCorrect = true;
  bool _charactersExpanded = false;
  final Set<int> _expandedInpaintCharacters = {};
  bool _workspaceMenuExpanded = false;
  late final AnimationController _menuController;
  late final CurvedAnimation _menuAnimation;
  bool _busy = false;
  InpaintStroke? _draft;
  final List<InpaintPoint> _draftPoints = [];
  final InpaintMaskController _strokeCache = InpaintMaskController();
  int _strokesRevision = 0;
  int _batchCompleted = 0;
  int _batchTotal = 1;
  final Map<int, Offset> _pointers = {};
  _GestureKind _gesture = _GestureKind.none;
  Offset? _lastGestureCenter;
  double? _lastGestureDistance;
  String? _sessionSourcePath;
  String? _sessionMaskPath;
  String? _loadingSourcePath;
  String? _failedSourcePath;
  int _sourceLoadRevision = 0;
  int _generationRevision = 0;
  String? _activeRevision;
  bool _officialUpscaling = false;
  bool _addingLayer = false;
  int _layerSequence = 0;
  Timer? _draftSaveTimer;
  bool _draftDirty = false;
  bool _restoringDraft = false;
  int _historySaveRevision = 0;
  int _savingHistoryCount = 0;
  Future<void> _historySaveQueue = Future.value();

  /// 遮罩预览：后台生成，签名匹配才显示（防抖 + 防错位）。
  String? _maskPreviewSignature;
  Uint8List? _maskPreviewBytes;
  final InpaintPreviewScheduler _maskPreviewScheduler =
      InpaintPreviewScheduler();

  InpaintUiMode _uiMode = InpaintUiMode.view;

  /// 笔刷形状：圆形（默认）或方形。
  bool _squareBrush = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _menuController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    _menuAnimation = CurvedAnimation(
      parent: _menuController,
      curve: Curves.easeInOutCubic,
    );
    _generation = sl<GenerationViewModel>();
    _queue = sl<GenerationQueue>();
    _saveImage = sl<SaveImageUseCase>();
    _draftStore = sl.isRegistered<InpaintWorkspaceDraftStore>()
        ? sl<InpaintWorkspaceDraftStore>()
        : sl.isRegistered<SharedPreferences>()
            ? InpaintWorkspaceDraftStore(sl<SharedPreferences>())
            : null;
    if (sl.isRegistered<AppUpdateInstallGuard>()) {
      final guard = sl<AppUpdateInstallGuard>();
      guard.register(
          this,
          () => _busy ||
                  _officialUpscaling ||
                  _addingLayer ||
                  _savingHistoryCount > 0
              ? '局部重绘工作区仍在处理图片'
              : null);
      guard.registerUnsaved(
          this,
          () => _strokes.isNotEmpty ||
                  _draftPoints.isNotEmpty ||
                  _resultLayers.isNotEmpty ||
                  _candidates.isNotEmpty
              ? '局部重绘有临时遮罩、图层或候选，请先保存重要图片；更新会清空临时编辑和撤销记录'
              : null);
    }
    // 页面底部生成按钮触发时，由工作区执行完整生成本轮局部重绘。
    _generation.inpaintWorkspaceHandler = _prepareGeneration;
    // 生成页"局部重绘"按钮导入新图时（VM sourceImagePath 变化），重新加载。
    _generation.addListener(_onVmChanged);
    _promptController.text = _generation.inpaintPrompt;
    _negativeController.text = _generation.inpaintNegativePrompt;
    _characterSnapshot = List.of(_generation.characters);
    _charactersExpanded = _characterSnapshot.isNotEmpty;
    if (_characterSnapshot.isNotEmpty) _expandedInpaintCharacters.add(0);
    _inpaintStrength = _generation.inpaintStrength;
    _disabledOriginalImage = _generation.disabledOriginalImage;
    _colorCorrect = _generation.colorCorrect;
    final initial = _generation.sourceImagePath;
    if (initial != null && File(initial).existsSync()) {
      unawaited(_loadImage(initial, resetSession: false));
    } else {
      unawaited(_restoreDraftIfAvailable());
    }
  }

  /// VM sourceImagePath 变化 → 新图导入，重新加载。
  /// 忽略工作区自己写回的 session 产物（base/mask），避免把方框裁剪图
  /// 误当新图加载造成"图片被裁切"。
  void _onVmChanged() {
    if (_generation.isBatchCancelling) _batchDelay.cancel();
    final prompt = _generation.inpaintPrompt;
    if (_promptController.text != prompt) {
      _promptController.value = TextEditingValue(
        text: prompt,
        selection: TextSelection.collapsed(offset: prompt.length),
      );
    }
    final negativePrompt = _generation.inpaintNegativePrompt;
    if (_negativeController.text != negativePrompt) {
      _negativeController.value = TextEditingValue(
        text: negativePrompt,
        selection: TextSelection.collapsed(offset: negativePrompt.length),
      );
    }
    final characters = _generation.characters;
    if (!listEquals(_characterSnapshot, characters)) {
      _characterSnapshot = List.of(characters);
      _charactersExpanded = characters.isNotEmpty;
      if (characters.isEmpty) {
        _expandedInpaintCharacters.clear();
      } else if (_expandedInpaintCharacters.isEmpty) {
        _expandedInpaintCharacters.add(0);
      }
      if (mounted) setState(() {});
    }

    final path = _generation.sourceImagePath;
    if (path == null ||
        path == _sourcePath ||
        path == _loadingSourcePath ||
        path == _failedSourcePath) {
      return;
    }
    if (_sessionSourcePath != null && path == _sessionSourcePath) return;
    if (_sessionMaskPath != null && path == _sessionMaskPath) return;
    if (!File(path).existsSync()) return;
    _loadImage(path);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_persistDraftNow());
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _maskPreviewScheduler.suspend();
      _maskPreviewScheduler.invalidate();
      _maskPreviewSignature = null;
      _maskPreviewBytes = null;
      PaintingBinding.instance.imageCache.clear();
    } else if (state == AppLifecycleState.resumed &&
        mounted &&
        _showMask &&
        !_busy &&
        !_reviewOpen) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    if (_draftDirty && !_restoringDraft && _sourcePath != null) {
      unawaited(_persistDraftNow());
    }
    _draftSaveTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _batchDelay.cancel();
    if (sl.isRegistered<AppUpdateInstallGuard>()) {
      sl<AppUpdateInstallGuard>().unregister(this);
      sl<AppUpdateInstallGuard>().unregisterUnsaved(this);
    }
    InpaintWorkspaceCard.gestureActive.value = false;
    _generation.removeListener(_onVmChanged);
    if (_generation.inpaintWorkspaceHandler == _prepareGeneration) {
      _generation.inpaintWorkspaceHandler = null;
    }
    _menuAnimation.dispose();
    _menuController.dispose();
    _maskPreviewScheduler.dispose();
    _streamFrame.dispose();
    _promptController.dispose();
    _negativeController.dispose();
    _strokeCache.dispose();
    super.dispose();
  }

  InpaintViewport? get _currentWorldBox {
    final box = _box;
    if (box != null && _transform.scale > 0) {
      return InpaintViewport(
        x: (box.x - _transform.offsetX) / _transform.scale,
        y: (box.y - _transform.offsetY) / _transform.scale,
        width: box.width / _transform.scale,
        height: box.height / _transform.scale,
      );
    }
    return _pendingRestoredWorldBox;
  }

  InpaintWorkspaceDraft? _buildCurrentDraft() {
    final sourcePath = _persistedSourcePath ?? _sourcePath;
    if (sourcePath == null || sourcePath.isEmpty || _sourceWidth <= 0) {
      return null;
    }
    return InpaintWorkspaceDraft(
      sourcePath: sourcePath,
      worldBox: _currentWorldBox,
      strokes: List<InpaintStroke>.of(_strokes, growable: false),
      resultLayers: List<InpaintResultLayer>.of(_resultLayers, growable: false),
      candidates:
          List<InpaintReviewCandidate>.of(_candidates, growable: false),
      selectedCandidateId: _selectedCandidateId,
      reviewOpen: _reviewOpen,
      layerSequence: _layerSequence,
      expandPixels: _expandPixels,
      featherPixels: _featherPixels,
      inpaintStrength: _inpaintStrength,
      disabledOriginalImage: _disabledOriginalImage,
      colorCorrect: _colorCorrect,
      squareBrush: _squareBrush,
      brushSizeLevel: _brushSizeLevel,
      showMask: _showMask,
    );
  }

  void _scheduleDraftSave() {
    if (_draftStore == null || _restoringDraft) return;
    _draftDirty = true;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 250), () {
      if (mounted) {
        unawaited(_persistDraftNow());
      }
    });
  }

  Future<void> _persistDraftNow() async {
    _draftSaveTimer?.cancel();
    _draftSaveTimer = null;
    if (_restoringDraft) return;
    final store = _draftStore;
    if (store == null) return;
    final draft = _buildCurrentDraft();
    if (draft == null) return;
    _draftDirty = false;
    try {
      await store.save(draft);
    } catch (_) {
      // 草稿写入失败不应打断正常重绘操作。
    }
  }

  Future<String> _ensurePersistentSourcePath(
    String path,
    Uint8List rawBytes,
    Uint8List decodedPngBytes,
  ) async {
    if (_draftStore == null) return path;
    try {
      final imagesDir = await ImageUtils.getImageDirectory();
      final canonicalDir = p.canonicalize(imagesDir.path);
      final canonicalPath = p.canonicalize(path);
      if (p.isWithin(canonicalDir, canonicalPath)) {
        return path;
      }
      final ext = p.extension(path).toLowerCase();
      const allowed = {'.png', '.jpg', '.jpeg', '.webp'};
      final useOriginalBytes = allowed.contains(ext);
      final targetExt = useOriginalBytes ? ext : '.png';
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final targetPath = p.join(
        imagesDir.path,
        'inpaint_source_$timestamp$targetExt',
      );
      await File(targetPath).writeAsBytes(
        useOriginalBytes ? rawBytes : decodedPngBytes,
        flush: true,
      );
      return targetPath;
    } catch (_) {
      return path;
    }
  }

  Future<void> _restoreDraftIfAvailable() async {
    final store = _draftStore;
    if (store == null) return;
    final draft = store.load();
    if (draft == null) return;
    if (!File(draft.sourcePath).existsSync()) {
      unawaited(store.clear());
      return;
    }
    _loadingSourcePath = draft.sourcePath;
    final restoredLayers = draft.resultLayers
        .where((layer) => File(layer.imagePath).existsSync())
        .toList(growable: false);
    final restoredCandidates = draft.candidates
        .where((entry) =>
            File(entry.layerPath).existsSync() &&
            File(entry.comparisonPath).existsSync() &&
            File(entry.beforePath).existsSync())
        .toList(growable: false);
    final selectedId = draft.selectedCandidateId != null &&
            restoredCandidates
                .any((entry) => entry.candidate.id == draft.selectedCandidateId)
        ? draft.selectedCandidateId
        : (restoredCandidates.isEmpty
            ? null
            : restoredCandidates.last.candidate.id);
    await _loadImage(
      draft.sourcePath,
      resetSession: false,
      restoredDraft: draft,
      restoredLayers: restoredLayers,
      restoredCandidates: restoredCandidates,
      restoredSelectedCandidateId: selectedId,
    );
  }

  Future<void> _loadImage(
    String path, {
    bool resetSession = true,
    InpaintWorkspaceDraft? restoredDraft,
    List<InpaintResultLayer> restoredLayers = const [],
    List<InpaintReviewCandidate> restoredCandidates = const [],
    String? restoredSelectedCandidateId,
  }) async {
    final file = File(path);
    final revision = ++_sourceLoadRevision;
    _maskPreviewScheduler.suspend();
    _loadingSourcePath = path;
    _failedSourcePath = null;
    if (restoredDraft != null) _restoringDraft = true;
    try {
      if (!await file.exists()) {
        if (restoredDraft != null) unawaited(_draftStore?.clear());
        throw FileSystemException('找不到图片文件', path);
      }
      await _maskPreviewScheduler.settled;
      if (!mounted || revision != _sourceLoadRevision) return;
      // 后台解码大图，避免主线程阻塞。
      final fileBytes = await file.readAsBytes();
      final result = await compute<_DecodeImageInput, _DecodeImageResult>(
        _decodeImageIsolate,
        _DecodeImageInput(fileBytes),
      );
      if (!mounted || revision != _sourceLoadRevision) return;
      final effectivePath = restoredDraft == null
          ? await _ensurePersistentSourcePath(path, fileBytes, result.pngBytes)
          : path;
      if (!mounted || revision != _sourceLoadRevision) return;
      final effectiveReviewOpen = restoredDraft != null &&
          restoredDraft.reviewOpen &&
          restoredCandidates.isNotEmpty;
      final prunedMissing = restoredDraft != null &&
          (restoredLayers.length != restoredDraft.resultLayers.length ||
              restoredCandidates.length != restoredDraft.candidates.length ||
              restoredSelectedCandidateId !=
                  restoredDraft.selectedCandidateId ||
              effectiveReviewOpen != restoredDraft.reviewOpen);
      // 保留磁盘上的 PNG 字节供后台光栅化复用（RGBA 无损）。
      _sourcePngBytes = result.pngBytes;
      _sourceTransparency = result.transparency;
      _persistedSourcePath = effectivePath;
      _pendingRestoredWorldBox = restoredDraft?.worldBox;
      setState(() {
        _sourcePath = effectivePath;
        _sourceWidth = result.width;
        _sourceHeight = result.height;
        _transform = const InpaintTransform();
        _box = null;
        _draft = null;
        _draftPoints.clear();
        if (restoredDraft != null) {
          _strokes
            ..clear()
            ..addAll(restoredDraft.strokes);
          _strokeCache.cancelStroke();
          _strokeCache.replaceStrokes(_strokes);
          _strokesRevision++;
          _undo.clear();
          _redo.clear();
          _maskPreviewScheduler.invalidate();
          _maskPreviewSignature = null;
          _maskPreviewBytes = null;
          _resultLayers
            ..clear()
            ..addAll(restoredLayers);
          _candidates
            ..clear()
            ..addAll(restoredCandidates);
          _selectedCandidateId = restoredSelectedCandidateId;
          _reviewOpen = effectiveReviewOpen;
          _layerSequence = math.max(
            restoredDraft.layerSequence,
            restoredLayers.length,
          );
          _expandPixels = restoredDraft.expandPixels;
          _featherPixels = restoredDraft.featherPixels;
          _inpaintStrength = restoredDraft.inpaintStrength;
          _disabledOriginalImage = restoredDraft.disabledOriginalImage;
          _colorCorrect = restoredDraft.colorCorrect;
          _squareBrush = restoredDraft.squareBrush;
          _brushSizeLevel = restoredDraft.brushSizeLevel;
          _showMask = restoredDraft.showMask;
        } else {
          _strokes.clear();
          _strokeCache.cancelStroke();
          _strokeCache.replaceStrokes(const []);
          _strokesRevision++;
          _undo.clear();
          _redo.clear();
          _maskPreviewScheduler.invalidate();
          _maskPreviewSignature = null;
          _maskPreviewBytes = null;
          _showMask = true;
          _uiMode = InpaintUiMode.view;
          if (resetSession) {
            _resultLayers.clear();
            _candidates.clear();
            _selectedCandidateId = null;
            _reviewOpen = false;
            _layerSequence = 0;
            _sessionSourcePath = null;
            _sessionMaskPath = null;
            _activeRevision = null;
            _batchDelay.cancel();
            _busy = false;
            _addingLayer = false;
            _streamMaskBytes = null;
            _streamFrame.value = null;
          }
        }
      });
      if (restoredDraft != null) {
        _generation.updateInpaintStrength(restoredDraft.inpaintStrength);
        _generation.updateInpaintOptions(
          disabledOriginalImage: restoredDraft.disabledOriginalImage,
          colorCorrect: restoredDraft.colorCorrect,
        );
      }
      if (_generation.sourceImagePath != effectivePath) {
        _generation.setSourceImagePath(effectivePath);
      }
      _restoringDraft = false;
      if (restoredDraft == null || prunedMissing) {
        unawaited(_persistDraftNow());
      }
    } catch (error) {
      if (restoredDraft != null) {
        unawaited(_draftStore?.clear());
      }
      if (mounted && revision == _sourceLoadRevision) {
        _failedSourcePath = path;
        if (restoredDraft == null) {
          showFloatingToast(context, '图片加载失败：$error');
        }
      }
    } finally {
      if (revision == _sourceLoadRevision) {
        _restoringDraft = false;
        _loadingSourcePath = null;
        if (mounted) setState(() {});
      }
    }
  }

  Future<void> _pickSource() async {
    final file = await _picker.pickImage(source: ImageSource.gallery);
    if (file == null) return;
    // 先标记请求路径，避免 VM notify 与显式加载同时触发两次大图解码。
    _loadingSourcePath = file.path;
    _generation.setSourceImagePath(file.path);
    await _loadImage(file.path);
  }

  void _saveHistory() {
    _undo.add(List.of(_strokes));
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  List<InpaintStroke> get _allStrokes {
    final draft = _draft;
    if (draft == null) return List.of(_strokes);
    return [..._strokes, _strokeWithPoints(draft, _draftPoints)];
  }

  InpaintStroke _strokeWithPoints(
    InpaintStroke stroke,
    List<InpaintPoint> points,
  ) =>
      InpaintStroke(
        target: stroke.target,
        mode: stroke.mode,
        type: stroke.type,
        size: stroke.size,
        color: stroke.color,
        opacity: stroke.opacity,
        square: stroke.square,
        points: List<InpaintPoint>.unmodifiable(points),
        start: stroke.start,
        rectangle: stroke.rectangle,
      );

  void _rebuildMaskPath() {
    _strokeCache.replaceStrokes(_strokes);
    _strokesRevision++;
  }

  void _clearActiveStrokePreview() {
    _draft = null;
    _draftPoints.clear();
    _strokeCache.cancelStroke();
  }

  void _clearAllStrokes() {
    if (_busy) return;
    if (_strokes.isEmpty) return;
    _saveHistory();
    setState(() {
      _strokes.clear();
      _clearActiveStrokePreview();
      _rebuildMaskPath();
    });
    unawaited(_persistDraftNow());
  }

  void _undoStroke() {
    if (_undo.isEmpty || _busy) return;
    _redo.add(List.of(_strokes));
    final previous = _undo.removeLast();
    setState(() {
      _strokes
        ..clear()
        ..addAll(previous);
      _clearActiveStrokePreview();
      _rebuildMaskPath();
    });
    unawaited(_persistDraftNow());
  }

  void _redoStroke() {
    if (_redo.isEmpty || _busy) return;
    _undo.add(List.of(_strokes));
    final next = _redo.removeLast();
    setState(() {
      _strokes
        ..clear()
        ..addAll(next);
      _clearActiveStrokePreview();
      _rebuildMaskPath();
    });
    unawaited(_persistDraftNow());
  }

  Offset _screenToWorld(Offset point) => Offset(
        (point.dx - _transform.offsetX) / _transform.scale,
        (point.dy - _transform.offsetY) / _transform.scale,
      );

  double get _boxAspect {
    final resolution = _resolution;
    return resolution.$1 / resolution.$2;
  }

  void _panScene(Offset delta) {
    setState(() {
      _transform = _transform.copyWith(
        offsetX: _transform.offsetX + delta.dx,
        offsetY: _transform.offsetY + delta.dy,
      );
    });
  }

  void _zoomScene(double factor, Offset focalPoint) {
    final before = _screenToWorld(focalPoint);
    final scale = (_transform.scale * factor).clamp(0.05, 12.0).toDouble();
    setState(() {
      _transform = InpaintTransform(
        scale: scale,
        offsetX: focalPoint.dx - before.dx * scale,
        offsetY: focalPoint.dy - before.dy * scale,
      );
    });
  }

  /// 输出框双指缩放：以捏合中心为锚点等比缩放，允许框独立移出源图。
  void _zoomBox(double factor, Offset anchor) {
    final box = _box;
    if (box == null) return;
    final width = (box.width * factor).clamp(_boxMinSize, 8192.0).toDouble();
    var height = width / _boxAspect;
    final centerX = anchor.dx + (box.x + box.width / 2 - anchor.dx) * factor;
    final centerY = anchor.dy + (box.y + box.height / 2 - anchor.dy) * factor;
    setState(() => _box = InpaintBox(
          x: centerX - width / 2,
          y: centerY - height / 2,
          width: width,
          height: height,
        ));
  }

  /// 整体模式下源图与输出框围绕同一锚点缩放，保持相对位置。
  void _zoomGlobal(double factor, Offset anchor) {
    final before = _screenToWorld(anchor);
    final scale = (_transform.scale * factor).clamp(0.05, 12.0).toDouble();
    final box = _box;
    InpaintBox? nextBox;
    if (box != null) {
      final width = (box.width * factor).clamp(_boxMinSize, 8192.0).toDouble();
      final height = width / _boxAspect;
      final centerX = anchor.dx + (box.x + box.width / 2 - anchor.dx) * factor;
      final centerY = anchor.dy + (box.y + box.height / 2 - anchor.dy) * factor;
      nextBox = InpaintBox(
        x: centerX - width / 2,
        y: centerY - height / 2,
        width: width,
        height: height,
      );
    }
    setState(() {
      _transform = InpaintTransform(
        scale: scale,
        offsetX: anchor.dx - before.dx * scale,
        offsetY: anchor.dy - before.dy * scale,
      );
      if (nextBox != null) _box = nextBox;
    });
  }

  /// 整体模式下源图与输出框同步平移。
  void _moveGlobal(Offset delta) {
    final box = _box;
    setState(() {
      _transform = _transform.copyWith(
        offsetX: _transform.offsetX + delta.dx,
        offsetY: _transform.offsetY + delta.dy,
      );
      if (box != null) _box = box.translate(delta.dx, delta.dy);
    });
  }

  /// 移动输出框：允许框脱离源图，NovelAI 会将外侧区域作为待生成内容。
  void _moveBox(Offset delta) {
    final box = _box;
    if (box == null) return;
    setState(() => _box = box.translate(delta.dx, delta.dy));
  }

  void _fitStageToContent() {
    if (_sourceWidth <= 0 || _stageSize == Size.zero) return;
    final fitScale = _fitScale(_stageSize, _sourceWidth, _sourceHeight);
    _transform = InpaintTransform(
      scale: fitScale,
      offsetX: (_stageSize.width - _sourceWidth * fitScale) / 2,
      offsetY: (_stageSize.height - _sourceHeight * fitScale) / 2,
    );
    final restoredWorldBox = _pendingRestoredWorldBox;
    _pendingRestoredWorldBox = null;
    final InpaintBox nextBox;
    if (restoredWorldBox != null) {
      nextBox = InpaintBox(
        x: _transform.offsetX + restoredWorldBox.x * _transform.scale,
        y: _transform.offsetY + restoredWorldBox.y * _transform.scale,
        width: restoredWorldBox.width * _transform.scale,
        height: restoredWorldBox.height * _transform.scale,
      );
    } else {
      // 初始选择框：按输出分辨率 × 适应缩放，居中于图片。
      final resolution = _resolution;
      final width = resolution.$1 * fitScale;
      final height = resolution.$2 * fitScale;
      final centerX = _transform.offsetX + _sourceWidth * fitScale / 2;
      final centerY = _transform.offsetY + _sourceHeight * fitScale / 2;
      nextBox = InpaintBox(
        x: centerX - width / 2,
        y: centerY - height / 2,
        width: width,
        height: height,
      );
    }
    setState(() {
      _box = nextBox;
    });
    _scheduleDraftSave();
  }

  void _resetFrame() {
    if (_sourceWidth <= 0 || _sourceHeight <= 0) return;
    final resolution = _resolution;
    final width = resolution.$1 * _transform.scale;
    final height = resolution.$2 * _transform.scale;
    final centerX = _transform.offsetX + _sourceWidth * _transform.scale / 2;
    final centerY = _transform.offsetY + _sourceHeight * _transform.scale / 2;
    setState(() {
      _box = InpaintBox(
        x: centerX - width / 2,
        y: centerY - height / 2,
        width: width,
        height: height,
      );
    });
    _scheduleDraftSave();
  }

  void _zoomWorkspace(double factor) {
    final anchor = _uiMode == InpaintUiMode.frame
        ? Offset(_box?.x ?? _stageSize.width / 2,
                _box?.y ?? _stageSize.height / 2) +
            Offset((_box?.width ?? 0) / 2, (_box?.height ?? 0) / 2)
        : Offset(_stageSize.width / 2, _stageSize.height / 2);
    switch (_uiMode) {
      case InpaintUiMode.view:
        _zoomGlobal(factor, anchor);
      case InpaintUiMode.frame:
        _zoomBox(factor, anchor);
      case InpaintUiMode.image:
      case InpaintUiMode.brush:
      case InpaintUiMode.erase:
        _zoomScene(factor, anchor);
    }
    _scheduleDraftSave();
  }

  /// 切换分辨率后调整选择框：保持中心与宽度，重算高度。
  void _syncBoxToResolution() {
    final box = _box;
    if (box == null) return;
    final width = box.width;
    final height = width / _boxAspect;
    final centerX = box.x + box.width / 2;
    final centerY = box.y + box.height / 2;
    setState(() => _box = InpaintBox(
          x: centerX - width / 2,
          y: centerY - height / 2,
          width: width,
          height: height,
        ));
    _scheduleDraftSave();
  }

  /// 在屏幕上将输出框边缘吸附到源图边缘；输出框可以独立移出源图。
  InpaintBox _snapBox(InpaintBox box) {
    final bounds = _imageScreenBounds;
    if (bounds == null) return box;
    final dx = _nearestSnap([
      bounds.left - box.x,
      bounds.right - (box.x + box.width),
      bounds.left - (box.x + box.width),
      bounds.right - box.x,
    ]);
    final dy = _nearestSnap([
      bounds.top - box.y,
      bounds.bottom - (box.y + box.height),
      bounds.top - (box.y + box.height),
      bounds.bottom - box.y,
    ]);
    return box.translate(dx ?? 0, dy ?? 0);
  }

  Rect? get _imageScreenBounds {
    if (_sourceWidth <= 0 || _sourceHeight <= 0) return null;
    return Rect.fromLTWH(
      _transform.offsetX,
      _transform.offsetY,
      _sourceWidth * _transform.scale,
      _sourceHeight * _transform.scale,
    );
  }

  double? _nearestSnap(List<double> offsets) {
    final eligible = offsets.where((value) => value.abs() <= _snapTolerancePx);
    if (eligible.isEmpty) return null;
    return eligible.reduce((a, b) => a.abs() <= b.abs() ? a : b);
  }

  void _snapImageToFrame() {
    final box = _box;
    final bounds = _imageScreenBounds;
    if (box == null || bounds == null) return;
    final dx = _nearestSnap([
      box.x - bounds.left,
      box.x + box.width - bounds.right,
      box.x - bounds.right,
      box.x + box.width - bounds.left,
    ]);
    final dy = _nearestSnap([
      box.y - bounds.top,
      box.y + box.height - bounds.bottom,
      box.y - bounds.bottom,
      box.y + box.height - bounds.top,
    ]);
    if (dx == null && dy == null) return;
    _transform = _transform.copyWith(
      offsetX: _transform.offsetX + (dx ?? 0),
      offsetY: _transform.offsetY + (dy ?? 0),
    );
  }

  void _startStroke(Offset point) {
    if (_sourceWidth <= 0 || _busy) return;
    final world = _screenToWorld(point);
    final firstPoint = InpaintPoint(world.dx, world.dy);
    final draft = InpaintStroke(
      target: InpaintPaintTarget.mask,
      mode: _uiMode == InpaintUiMode.erase
          ? InpaintStrokeMode.erase
          : InpaintStrokeMode.paint,
      type: InpaintStrokeType.path,
      size: _brushSize,
      square: _squareBrush,
      points: [firstPoint],
      start: firstPoint,
    );
    _draft = draft;
    _draftPoints
      ..clear()
      ..add(firstPoint);
    _strokeCache.beginStroke(draft);
  }

  void _updateStroke(Offset point) {
    final draft = _draft;
    if (draft == null) return;
    final world = _screenToWorld(point);
    final next = InpaintPoint(world.dx, world.dy);
    _draftPoints.add(next);
    _strokeCache.appendPoint(next);
  }

  void _finishStroke() {
    final draft = _draft;
    if (draft == null) return;
    if (draft.type == InpaintStrokeType.path && _draftPoints.isEmpty) return;
    final completed = _strokeWithPoints(draft, _draftPoints);
    _saveHistory();
    _strokeCache.finishStroke(completed);
    setState(() {
      _strokes.add(completed);
      _strokesRevision++;
      _draft = null;
      _draftPoints.clear();
    });
    unawaited(_persistDraftNow());
  }

  // ---- 手势 ----

  void _onPointerDown(PointerDownEvent event) {
    _maskPreviewScheduler.suspend();
    _pointers[event.pointer] = event.localPosition;
    if (_pointers.length == 1) {
      if (_sourceWidth <= 0 || _busy) {
        _gesture = _GestureKind.none;
      } else if (_uiMode == InpaintUiMode.brush ||
          _uiMode == InpaintUiMode.erase) {
        _gesture = _GestureKind.draw;
        _startStroke(event.localPosition);
      } else {
        switch (_uiMode) {
          case InpaintUiMode.view:
            _gesture = _GestureKind.moveGlobal;
          case InpaintUiMode.frame:
            _gesture = _GestureKind.moveBox;
          case InpaintUiMode.image:
            _gesture = _GestureKind.panScene;
          case InpaintUiMode.brush:
          case InpaintUiMode.erase:
            _gesture = _GestureKind.draw;
        }
      }
    } else if (_pointers.length == 2) {
      _clearActiveStrokePreview();
      _gesture = _GestureKind.none;
      final points = _pointers.values.toList();
      _lastGestureCenter =
          points.reduce((a, b) => a + b) / points.length.toDouble();
      _lastGestureDistance = (points[0] - points[1]).distance;
    }
    // 通知生成页锁定页面滚动（工作区手势激活中）。
    InpaintWorkspaceCard.gestureActive.value = true;
    setState(() {});
  }

  void _onPointerMove(PointerMoveEvent event) {
    final previous = _pointers[event.pointer];
    _pointers[event.pointer] = event.localPosition;
    if (previous == null) return;
    if (_pointers.length > 1) {
      if (_pointers.length == 2) {
        final points = _pointers.values.toList();
        final center =
            points.reduce((a, b) => a + b) / points.length.toDouble();
        // 双指同向滑动遵循当前工具的移动目标。
        final oldCenter = _lastGestureCenter ?? center;
        final panDelta = center - oldCenter;
        switch (_uiMode) {
          case InpaintUiMode.view:
            _moveGlobal(panDelta);
          case InpaintUiMode.frame:
            _moveBox(panDelta);
          case InpaintUiMode.image:
          case InpaintUiMode.brush:
          case InpaintUiMode.erase:
            _panScene(panDelta);
        }
        // 双指张合：缩放。
        final distance = (points[0] - points[1]).distance;
        final oldDistance = _lastGestureDistance;
        if (oldDistance != null && oldDistance > 0 && distance > 0) {
          final factor = distance / oldDistance;
          switch (_uiMode) {
            case InpaintUiMode.view:
              _zoomGlobal(factor, center);
            case InpaintUiMode.frame:
              _zoomBox(factor, center);
            case InpaintUiMode.image:
            case InpaintUiMode.brush:
            case InpaintUiMode.erase:
              _zoomScene(factor, center);
          }
        }
        _lastGestureDistance = distance;
        _lastGestureCenter = center;
      }
      return;
    }
    switch (_gesture) {
      case _GestureKind.draw:
        _updateStroke(event.localPosition);
      case _GestureKind.moveBox:
        _moveBox(event.delta);
      case _GestureKind.panScene:
        _panScene(event.delta);
      case _GestureKind.moveGlobal:
        _moveGlobal(event.delta);
      case _GestureKind.none:
        break;
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty) {
      final finishedGesture = _gesture;
      if (_gesture == _GestureKind.draw) _finishStroke();
      if (_uiMode == InpaintUiMode.frame && _box != null) {
        setState(() => _box = _snapBox(_box!));
      } else if (_uiMode == InpaintUiMode.image) {
        _snapImageToFrame();
      }
      _gesture = _GestureKind.none;
      _lastGestureCenter = null;
      _lastGestureDistance = null;
      // 手势结束，解除页面滚动锁定。
      InpaintWorkspaceCard.gestureActive.value = false;
      if (finishedGesture == _GestureKind.moveBox ||
          finishedGesture == _GestureKind.panScene ||
          finishedGesture == _GestureKind.moveGlobal) {
        _scheduleDraftSave();
      }
    }
    setState(() {});
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _pointers.remove(event.pointer);
    if (_pointers.isEmpty) {
      _clearActiveStrokePreview();
      _gesture = _GestureKind.none;
      _lastGestureCenter = null;
      _lastGestureDistance = null;
      InpaintWorkspaceCard.gestureActive.value = false;
    }
    setState(() {});
  }

  // ---- 生成候选，确认后才加入结果图层 ----
  // 触发入口是页面底部的悬浮生成按钮（通过 VM 的钩子调用本方法）。

  /// 页面底部生成按钮触发：在工作区内完成本轮局部重绘生成。
  Future<bool> _prepareGeneration() async {
    if (_generation.isProcessingImage) return false;
    final box = _box;
    final sourcePng = _sourcePngBytes;
    if (sourcePng == null ||
        _sourcePath == null ||
        box == null ||
        _busy ||
        _sourceWidth <= 0) {
      return false;
    }
    if (_generation.currentProvider != ImageProviderType.novelAi) {
      showFloatingToast(context, '局部重绘仅支持 NovelAI 渠道');
      return false;
    }
    _finishStroke();
    final total = _generation.batchCount.clamp(1, 30).toInt();
    final resolution = _resolution;
    final strokes = List<InpaintStroke>.of(_allStrokes);
    final expandPixels = _expandPixels;
    final featherPixels = _featherPixels;
    final prompt = _promptController.text;
    final negativePrompt = _negativeController.text;
    final strength = _inpaintStrength;
    final disabledOriginalImage = _disabledOriginalImage;
    final colorCorrect = _colorCorrect;
    final revision = 'workspace-${++_generationRevision}';
    var receivedCandidate = false;
    // 选择框（屏幕坐标）→ 图像世界坐标。
    final worldRect = InpaintViewport(
      x: (box.x - _transform.offsetX) / _transform.scale,
      y: (box.y - _transform.offsetY) / _transform.scale,
      width: box.width / _transform.scale,
      height: box.height / _transform.scale,
    );
    setState(() {
      _busy = true;
      _batchCompleted = 0;
      _batchTotal = total;
      _activeRevision = revision;
      _reviewOpen = false;
    });
    _maskPreviewScheduler.suspend();
    BackgroundKeepAliveService.instance.acquire(
      notificationText: total > 1 ? '局部重绘 0/$total' : '正在局部重绘…',
    );
    try {
      // 固定本轮模型、分辨率、提示词与采样选项，避免光栅化期间 UI/VM
      // 变化让同一批结果落入不同尺寸或使用不同提示词。
      final requestTemplates = List<GenerationTask>.generate(
        total,
        (_) => _generation.buildInpaintTask(
          sourcePath: _sourcePath!,
          maskPath: '',
          prompt: prompt,
          negativePrompt: negativePrompt,
          strength: strength,
          disabledOriginalImage: disabledOriginalImage,
          colorCorrect: colorCorrect,
        ),
        growable: false,
      );
      await _maskPreviewScheduler.settled;
      if (!mounted || revision != _activeRevision) return false;
      // 光栅化与 PNG 编码在后台 isolate 执行，避免大图阻塞主线程导致 ANR 闪退。
      final raster = await compute<_RasterizeInput, _RasterizeResult>(
        _rasterizeIsolate,
        _RasterizeInput(
          sourcePng: sourcePng,
          strokes: strokes,
          worldRect: worldRect,
          outputWidth: resolution.$1,
          outputHeight: resolution.$2,
          expandPixels: expandPixels,
          comparisonLayers: [
            for (final layer in _resultLayers.where((layer) => layer.visible))
              _CompositeLayerInput(
                await File(layer.imagePath).readAsBytes(),
                layer.worldRect,
              ),
          ],
        ),
      );
      final dir = await ImageUtils.getImageDirectory();
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final basePath = '${dir.path}${Platform.pathSeparator}'
          'inpaint_${timestamp}_${revision}_base.png';
      final maskPath = '${dir.path}${Platform.pathSeparator}'
          'inpaint_${timestamp}_${revision}_mask.png';
      final beforePath = '${dir.path}${Platform.pathSeparator}'
          'inpaint_${timestamp}_${revision}_before.png';
      await Future.wait([
        File(basePath).writeAsBytes(raster.basePng, flush: true),
        File(maskPath).writeAsBytes(raster.requestMaskPng, flush: true),
      ]);
      if (!mounted || revision != _activeRevision) return false;
      _sessionSourcePath = basePath;
      _sessionMaskPath = maskPath;
      setState(() => _streamMaskBytes = raster.maskPng);
      for (var index = 0; index < total; index++) {
        if (_generation.isBatchCancelling) break;
        if (total > 1) {
          BackgroundKeepAliveService.instance
              .updateNotification('局部重绘 ${index + 1}/$total');
        }
        _streamFrame.value = null;
        final task = requestTemplates[index].copyWith(
          sourceImagePath: basePath,
          maskImagePath: maskPath,
        );
        final completed = await _queue.enqueueTransientAndWait(
          task,
          onFrame: (frame) {
            if (mounted && revision == _activeRevision) {
              _streamFrame.value = frame;
            }
          },
        );
        if (!mounted || revision != _activeRevision) return false;
        if (completed.status == 'success') {
          final generatedPath = await _saveImage.saveTransient(completed);
          if (!mounted || revision != _activeRevision) return false;
          final frame = _streamFrame.value;
          setState(() => _addingLayer = true);
          final candidateImages =
              await compute<_MaskLayerInput, _CandidateImages>(
            _maskLayerIsolate,
            _MaskLayerInput(
              basePng: raster.comparisonBasePng,
              maskPng: raster.maskPng,
              generatedPng: frame != null && frame.isFinal
                  ? frame.bytes
                  : await File(generatedPath).readAsBytes(),
              featherPixels: featherPixels,
            ),
          );
          final layerPath = '${dir.path}${Platform.pathSeparator}'
              'inpaint_layer_${DateTime.now().millisecondsSinceEpoch}_'
              '${index + 1}.png';
          final comparisonPath = '${dir.path}${Platform.pathSeparator}'
              'inpaint_compare_${timestamp}_${revision}_${index + 1}.png';
          await Future.wait([
            if (!receivedCandidate)
              File(beforePath)
                  .writeAsBytes(raster.comparisonBasePng, flush: true),
            File(layerPath).writeAsBytes(candidateImages.layerPng, flush: true),
            File(comparisonPath)
                .writeAsBytes(candidateImages.comparisonPng, flush: true),
          ]);
          if (!mounted || revision != _activeRevision) return false;
          // 工作区的成功候选也进入生成结果区，便于继续保存、查看或复用。
          // comparisonPath 是保留未遮罩区域的完整合成图；generatedPath 仅是模型输出。
          _generation.addCompletedWorkspaceResult(
            completed.copyWith(
              clearId: true,
              clearImageUrl: true,
              imagePath: comparisonPath,
              isInternal: false,
            ),
          );
          setState(() {
            if (!receivedCandidate) {
              _candidates.clear();
              receivedCandidate = true;
            }
            _candidates.add(InpaintReviewCandidate(
              InpaintCandidate(
                id: completed.taskId,
                imagePath: generatedPath,
                baseImagePath: basePath,
                workspaceImagePath: _sourcePath!,
                maskImagePath: maskPath,
                worldRect: worldRect,
                seed: completed.seed,
              ),
              layerPath,
              comparisonPath,
              beforePath,
              resolution.$1,
              resolution.$2,
            ));
            _selectedCandidateId = completed.taskId;
            _batchCompleted++;
            _addingLayer = false;
          });
          unawaited(_persistDraftNow());
        } else {
          showFloatingToast(context, completed.errorMessage ?? '重绘失败');
          break;
        }
        if (index + 1 < total && !_generation.isBatchCancelling) {
          await _batchDelay.wait(
            _nextBatchDelay(),
            isCancelled: () =>
                _generation.isBatchCancelling ||
                !mounted ||
                revision != _activeRevision,
          );
          if (!mounted || revision != _activeRevision) return false;
        }
      }
      return true;
    } catch (error) {
      if (mounted && revision == _activeRevision) {
        showFloatingToast(context, '生成失败：$error');
      }
      return false;
    } finally {
      BackgroundKeepAliveService.instance.release();
      if (mounted && revision == _activeRevision) {
        _streamFrame.value = null;
        setState(() {
          _busy = false;
          _streamMaskBytes = null;
          _addingLayer = false;
          _reviewOpen = _candidates.isNotEmpty;
        });
        unawaited(_persistDraftNow());
      }
    }
  }

  InpaintReviewCandidate? get _selectedCandidate {
    for (final entry in _candidates) {
      if (entry.candidate.id == _selectedCandidateId) return entry;
    }
    return null;
  }

  bool _isApplied(InpaintReviewCandidate entry) =>
      _resultLayers.any((layer) => layer.id == entry.candidate.id);

  void _applySelectedCandidate() {
    final entry = _selectedCandidate;
    if (entry == null || _busy || _isApplied(entry)) return;
    final ids = _candidates.map((item) => item.candidate.id).toSet();
    final oldIndex =
        _resultLayers.indexWhere((layer) => ids.contains(layer.id));
    final name =
        oldIndex < 0 ? '重绘 ${++_layerSequence}' : _resultLayers[oldIndex].name;
    setState(() {
      // 同一批的候选只能有一个应用层；重新选择时替换该层。
      _resultLayers.removeWhere((layer) => ids.contains(layer.id));
      _resultLayers.insert(
        oldIndex < 0 ? _resultLayers.length : oldIndex,
        InpaintResultLayer(
          id: entry.candidate.id,
          name: name,
          imagePath: entry.layerPath,
          width: entry.width,
          height: entry.height,
          worldRect: entry.candidate.worldRect,
        ),
      );
      _reviewOpen = false;
      _showMask = false;
      _uiMode = InpaintUiMode.view;
    });
    unawaited(_persistDraftNow());
    unawaited(_enqueueSaveAppliedCompositeToHistory(entry));
  }

  Future<void> _enqueueSaveAppliedCompositeToHistory(
    InpaintReviewCandidate entry,
  ) async {
    if (!sl.isRegistered<HistoryRepository>()) return;
    final sourcePng = _sourcePngBytes;
    final sourceWidth = _sourceWidth;
    final sourceHeight = _sourceHeight;
    if (sourcePng == null || sourceWidth <= 0 || sourceHeight <= 0) return;
    final historyRepo = sl<HistoryRepository>();
    final strokesSnapshot = List<InpaintStroke>.of(_strokes, growable: false);
    final visibleLayersSnapshot =
        _resultLayers.where((layer) => layer.visible).toList(growable: false);
    final sourcePathForHistory = _persistedSourcePath ?? _sourcePath;
    final taskTemplate = _generation.buildInpaintTask(
      sourcePath: sourcePathForHistory ?? '',
      maskPath: entry.candidate.maskImagePath,
      prompt: _promptController.text,
      negativePrompt: _negativeController.text,
      strength: _inpaintStrength,
      disabledOriginalImage: _disabledOriginalImage,
      colorCorrect: _colorCorrect,
      seed: entry.candidate.seed,
    );
    final saveRevision = ++_historySaveRevision;
    final guard = sl.isRegistered<AppUpdateInstallGuard>()
        ? sl<AppUpdateInstallGuard>()
        : null;
    final completer = Completer<void>();
    _historySaveQueue = _historySaveQueue.then((_) async {
      final finish = guard?.beginActivity('局部重绘合成图仍在保存到历史');
      _savingHistoryCount++;
      try {
        if (saveRevision != _historySaveRevision) return;
        final layerInputs = <_CompositeLayerInput>[
          for (final layer in visibleLayersSnapshot)
            if (File(layer.imagePath).existsSync())
              _CompositeLayerInput(
                await File(layer.imagePath).readAsBytes(),
                layer.worldRect,
              ),
        ];
        final composite = await compute<_CompositeWorkspaceInput, Uint8List>(
          _composeWorkspaceIsolate,
          _CompositeWorkspaceInput(sourcePng, strokesSnapshot, layerInputs),
        );
        if (saveRevision != _historySaveRevision) return;
        final dir = await ImageUtils.getImageDirectory();
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final compositePath = '${dir.path}${Platform.pathSeparator}'
            'inpaint_composite_${timestamp}_$saveRevision.png';
        await File(compositePath).writeAsBytes(composite, flush: true);
        final now = DateTime.now();
        final historyTask = taskTemplate.copyWith(
          clearId: true,
          clearImageUrl: true,
          taskId: const Uuid().v4(),
          status: AppConstants.taskSuccess,
          imagePath: compositePath,
          sourceImagePath: sourcePathForHistory,
          maskImagePath: entry.candidate.maskImagePath,
          width: sourceWidth,
          height: sourceHeight,
          size: '${sourceWidth}x$sourceHeight',
          seed: entry.candidate.seed,
          createdAt: now,
          completedAt: now,
          isInternal: false,
        );
        final savedTask = await historyRepo.saveTask(historyTask);
        if (sl.isRegistered<HistoryViewModel>()) {
          unawaited(sl<HistoryViewModel>().loadHistory(refresh: true));
        }
        if (mounted) {
          _generation.addCompletedWorkspaceResult(savedTask);
          showFloatingToast(context, '已应用图层并保存到历史');
        }
      } catch (error) {
        if (mounted) {
          showFloatingToast(context, '保存到历史失败：$error');
        }
      } finally {
        _savingHistoryCount--;
        finish?.call();
      }
    }).whenComplete(() {
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
  }

  void _discardSelectedCandidate() {
    final entry = _selectedCandidate;
    if (entry == null || _busy || _isApplied(entry)) return;
    final index = _candidates.indexOf(entry);
    setState(() {
      _candidates.removeAt(index);
      _selectedCandidateId = _candidates.isEmpty
          ? null
          : _candidates[index.clamp(0, _candidates.length - 1)].candidate.id;
      if (_candidates.isEmpty) _reviewOpen = false;
    });
    unawaited(_persistDraftNow());
  }

  Future<void> _saveCompositeToGallery() async {
    final sourcePng = _sourcePngBytes;
    if (sourcePng == null || _addingLayer) return;
    final guard = sl.isRegistered<AppUpdateInstallGuard>()
        ? sl<AppUpdateInstallGuard>()
        : null;
    if (guard?.isInstalling ?? false) {
      showFloatingToast(context, '正在安装更新，请稍后保存');
      return;
    }
    // Keep exports protected even if this workspace is unmounted while saving.
    final finish = guard?.beginActivity('合成图片仍在保存到相册');
    try {
      final visibleLayers = _resultLayers.where((layer) => layer.visible);
      final input = _CompositeWorkspaceInput(
        sourcePng,
        List.of(_strokes),
        [
          for (final layer in visibleLayers)
            _CompositeLayerInput(
              await File(layer.imagePath).readAsBytes(),
              layer.worldRect,
            ),
        ],
      );
      final composite = await compute<_CompositeWorkspaceInput, Uint8List>(
        _composeWorkspaceIsolate,
        input,
      );
      // Export-only bytes must not accumulate in the persistent image directory.
      // This helper owns a unique temporary file and removes it in finally.
      final saved = await _saveImage.savePngBytesToGallery(composite);
      if (mounted) {
        showFloatingToast(
          context,
          saved ? '合成图片已保存到相册' : '保存失败，请检查相册权限',
        );
      }
    } catch (error) {
      if (mounted) showFloatingToast(context, '合成保存失败：$error');
    } finally {
      finish?.call();
    }
  }

  void _toggleResultLayer(InpaintResultLayer layer) {
    setState(() {
      final index = _resultLayers.indexWhere((entry) => entry.id == layer.id);
      if (index >= 0) {
        _resultLayers[index] = layer.copyWith(visible: !layer.visible);
      }
    });
    unawaited(_persistDraftNow());
  }

  void _removeResultLayer(InpaintResultLayer layer) {
    setState(() => _resultLayers.removeWhere((entry) => entry.id == layer.id));
    unawaited(_persistDraftNow());
  }

  (int, int) get _resolution {
    final parts = _generation.selectedResolution.split('x');
    if (parts.length == 2) {
      return (int.tryParse(parts[0]) ?? 832, int.tryParse(parts[1]) ?? 1216);
    }
    return (832, 1216);
  }

  Future<void> _chooseResolution() async {
    final resolutions = _generation.availableResolutions;
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final value in resolutions)
              ListTile(
                title: Text(_generation.resolutionLabel(value)),
                trailing: value == _generation.selectedResolution
                    ? const Icon(CupertinoIcons.checkmark)
                    : null,
                onTap: () => Navigator.pop(context, value),
              ),
          ],
        ),
      ),
    );
    if (selected == null || selected == _generation.selectedResolution) return;
    await _generation.updateSelectedResolution(selected);
    if (mounted) _syncBoxToResolution();
  }

  double _fitScale(Size size, int width, int height) {
    if (size.width <= 0 || size.height <= 0) return 1;
    return (size.width * 0.9 / width)
        .clamp(0.05, size.height * 0.9 / height)
        .toDouble();
  }

  // ---- UI ----

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = Theme.of(context).colorScheme;
    // 遮罩预览开启时调度后台生成（签名防抖）。
    if (_showMask) _scheduleMaskPreview();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FrostedSurface(
          radius: 18,
          child: Column(children: [
            _buildHeader(colors),
            SizedBox(height: widget.workspaceHeight, child: _buildStage()),
            if (_candidates.isNotEmpty) _buildCandidatePanel(colors),
            _buildToolbar(colors),
          ]),
        ),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: _generation,
          builder: (context, _) => _buildPromptPanel(colors),
        ),
        const SizedBox(height: 12),
        _buildCharacterPrompts(colors),
      ],
    );
  }

  /// Resolution and source replacement stay together at the top left.
  Widget _buildHeader(ColorScheme colors) {
    return Padding(
      key: const ValueKey('inpaint-workspace-header'),
      padding: const EdgeInsets.fromLTRB(10, 2, 8, 4),
      child: Row(
        children: [
          Flexible(child: _resolutionButton(colors)),
          const SizedBox(width: 4),
          IconButton(
            tooltip: '更换图片',
            onPressed: _busy ? null : _pickSource,
            icon: const Icon(CupertinoIcons.photo_on_rectangle, size: 19),
          ),
        ],
      ),
    );
  }

  Widget _buildPromptPanel(ColorScheme colors) {
    Widget editor({required bool negative}) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(negative ? '负向提示词' : '正向提示词',
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 12),
              PromptEditorField(
                fieldKey: ValueKey(negative
                    ? 'inpaint-negative-prompt'
                    : 'inpaint-positive-prompt'),
                controller: negative ? _negativeController : _promptController,
                numericEmphasisEnabled: EmphasisController.modelSupportsNumeric(
                  _generation.currentModelOption?.actualModel ??
                      _generation.selectedModel,
                ),
                protectionScopeKey:
                    negative ? 'inpaint_negative' : 'inpaint_positive',
                enabled: !_busy,
                hintText: negative ? '不希望出现的内容' : '描述画面、风格与构图',
                onChanged: negative
                    ? _generation.updateInpaintNegativePrompt
                    : _generation.updateInpaintPrompt,
                textColor: colors.onSurface,
                editorTitle: negative ? '负向提示词' : '正向提示词',
                onExpandedSubmit: negative
                    ? _generation.updateInpaintNegativePrompt
                    : _generation.updateInpaintPrompt,
              ),
            ],
          ),
        );
    return FrostedSurface(
      key: const ValueKey('inpaint-prompt-panel'),
      radius: 18,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          editor(negative: false),
          const Divider(height: 1, indent: 16, endIndent: 16),
          editor(negative: true),
        ],
      ),
    );
  }

  Widget _buildCharacterPrompts(ColorScheme colors) {
    final characters = _generation.characters;
    final enabledCount =
        characters.where((character) => character.enabled).length;
    return Container(
      key: const ValueKey('inpaint-character-prompts'),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.24),
        borderRadius: BorderRadius.circular(12),
        border:
            Border.all(color: colors.outlineVariant.withValues(alpha: 0.65)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                Icon(CupertinoIcons.person_3, size: 16, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    onTap: () => setState(
                        () => _charactersExpanded = !_charactersExpanded),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Row(children: [
                        const Text(
                          '角色提示词',
                          style: TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        if (characters.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            '$enabledCount/${characters.length}',
                            style: TextStyle(
                                fontSize: 10, color: colors.onSurfaceVariant),
                          ),
                        ],
                      ]),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('inpaint-add-character'),
                  tooltip: '添加角色',
                  visualDensity: VisualDensity.compact,
                  onPressed: _busy || characters.length >= 6
                      ? null
                      : _addInpaintCharacter,
                  icon: const Icon(CupertinoIcons.add, size: 18),
                ),
                IconButton(
                  tooltip: _charactersExpanded ? '收起角色' : '展开角色',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(
                      () => _charactersExpanded = !_charactersExpanded),
                  icon: Icon(
                    _charactersExpanded
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 14,
                  ),
                ),
              ],
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 180),
            crossFadeState: _charactersExpanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: characters.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                      child: Text(
                        '为每个角色分别填写正向与负向提示词。新角色默认由 V5 自动安排位置。',
                        style: TextStyle(
                            fontSize: 11, color: colors.onSurfaceVariant),
                      ),
                    )
                  : Column(
                      children: [
                        for (final entry in characters.asMap().entries)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: _InpaintCharacterPromptCard(
                              key: ValueKey('inpaint-character-${entry.key}'),
                              character: entry.value,
                              roleNumber: entry.key + 1,
                              expanded: _expandedInpaintCharacters
                                  .contains(entry.key),
                              enabled: !_busy,
                              continuous: _generation.isV5Model,
                              aspectRatio: _resolution.$1 / _resolution.$2,
                              onToggleExpanded: () => setState(() {
                                if (_expandedInpaintCharacters
                                    .contains(entry.key)) {
                                  _expandedInpaintCharacters.remove(entry.key);
                                } else {
                                  _expandedInpaintCharacters.add(entry.key);
                                }
                              }),
                              onMoveUp: entry.key == 0 || _busy
                                  ? null
                                  : () => _moveInpaintCharacter(entry.key, -1),
                              onMoveDown: entry.key == characters.length - 1 ||
                                      _busy
                                  ? null
                                  : () => _moveInpaintCharacter(entry.key, 1),
                              onDelete: _busy
                                  ? null
                                  : () => _removeInpaintCharacter(entry.key),
                              onChanged: (character) => _generation
                                  .updateCharacter(entry.key, character),
                              onAutoPosition: () => _generation
                                  .setCharacterPositionAuto(entry.key),
                              onPositionGestureChanged: (active) =>
                                  InpaintWorkspaceCard.gestureActive.value =
                                      active,
                            ),
                          ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  void _addInpaintCharacter() {
    if (_busy || _generation.characters.length >= 6) return;
    _generation.addCharacter();
    final index = _generation.characters.length - 1;
    setState(() {
      _charactersExpanded = true;
      _expandedInpaintCharacters.add(index);
    });
  }

  void _removeInpaintCharacter(int index) {
    final oldLength = _generation.characters.length;
    _generation.removeCharacter(index);
    setState(() {
      final updated = <int>{};
      for (final expanded in _expandedInpaintCharacters) {
        if (expanded < index) updated.add(expanded);
        if (expanded > index) updated.add(expanded - 1);
      }
      _expandedInpaintCharacters
        ..clear()
        ..addAll(updated);
      if (oldLength <= 1) _charactersExpanded = false;
    });
  }

  void _moveInpaintCharacter(int index, int delta) {
    final target = index + delta;
    if (index < 0 || target < 0 || target >= _generation.characters.length) {
      return;
    }
    final expandedIndex = _expandedInpaintCharacters.contains(index);
    final expandedTarget = _expandedInpaintCharacters.contains(target);
    if (delta < 0) {
      _generation.moveCharacterUp(index);
    } else {
      _generation.moveCharacterDown(index);
    }
    setState(() {
      _expandedInpaintCharacters.remove(index);
      _expandedInpaintCharacters.remove(target);
      if (expandedIndex) _expandedInpaintCharacters.add(target);
      if (expandedTarget) _expandedInpaintCharacters.add(index);
    });
  }

  Widget _resolutionButton(ColorScheme colors) {
    return TextButton.icon(
      key: const ValueKey('inpaint-resolution'),
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      onPressed: _busy ? null : _chooseResolution,
      icon: Icon(CupertinoIcons.crop, size: 14, color: colors.primary),
      label: Text(
        _generation.selectedResolution,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: colors.primary,
        ),
      ),
    );
  }

  Widget _buildStage() {
    final colors = Theme.of(context).colorScheme;
    final sourcePath = _sourcePath;
    final sourceWidth = _sourceWidth;
    final review = _reviewOpen ? _selectedCandidate : null;
    final streamMaskBytes = _streamMaskBytes;
    final previewCurrent = !_busy &&
        _pointers.isEmpty &&
        _draft == null &&
        _maskPreviewSignature == _maskPreviewCurrentSignature &&
        _maskPreviewBytes != null;
    if (sourcePath == null || sourceWidth <= 0) {
      return AspectRatio(
        key: const ValueKey('inpaint-workspace-stage'),
        aspectRatio: 0.86,
        child: GestureDetector(
          onTap: _pickSource,
          child: Container(
            margin: const EdgeInsets.fromLTRB(6, 0, 6, 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
              ),
              color: colors.surfaceContainerHighest.withValues(alpha: 0.2),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  CupertinoIcons.photo,
                  size: 44,
                  color: colors.outline,
                ),
                const SizedBox(height: 10),
                Text(
                  '点击选择图片',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return AspectRatio(
      key: const ValueKey('inpaint-workspace-stage'),
      aspectRatio: 0.86,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 0, 6, 4),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: LayoutBuilder(builder: (context, constraints) {
            final stageSize = constraints.biggest;
            _stageSize = stageSize;
            final needsInit = _box == null &&
                _transform.scale == 1 &&
                _transform.offsetX == 0 &&
                _transform.offsetY == 0;
            if (needsInit) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _fitStageToContent();
              });
            }
            return GestureDetector(
              // 吞掉拖动/捏合手势，避免外泄给外层 ListView 导致页面滚动。
              // dragStartBehavior 设为 down：手指按下即参与竞技并优先接管，
              // 确保涂抹遮罩/拖动方框时页面不跟着滚动。
              dragStartBehavior: DragStartBehavior.down,
              onPanStart: (_) {},
              onPanUpdate: (_) {},
              onPanEnd: (_) {},
              onPanCancel: () {},
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: review == null ? _onPointerDown : null,
                onPointerMove: review == null ? _onPointerMove : null,
                onPointerUp: review == null ? _onPointerUp : null,
                onPointerCancel: review == null ? _onPointerCancel : null,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Positioned(
                      left: _transform.offsetX,
                      top: _transform.offsetY,
                      width: _sourceWidth * _transform.scale,
                      height: _sourceHeight * _transform.scale,
                      child: Image.file(File(sourcePath), fit: BoxFit.fill),
                    ),
                    CustomPaint(
                      painter: InpaintCanvasPainter(
                        transform: _transform,
                        strokes: const [],
                        showMask: false,
                        maskController: _strokeCache,
                      ),
                    ),
                    for (final layer
                        in _resultLayers.where((item) => item.visible))
                      Positioned(
                        left: _transform.offsetX +
                            layer.worldRect.x * _transform.scale,
                        top: _transform.offsetY +
                            layer.worldRect.y * _transform.scale,
                        width: layer.worldRect.width * _transform.scale,
                        height: layer.worldRect.height * _transform.scale,
                        child: IgnorePointer(
                          child: Image.file(File(layer.imagePath),
                              fit: BoxFit.fill),
                        ),
                      ),
                    if (_displayBox != null) _buildBoxDimmer(),
                    RepaintBoundary(
                      key: const ValueKey('inpaint-mask-repaint-boundary'),
                      child: CustomPaint(
                        key: const ValueKey('inpaint-live-mask'),
                        painter: InpaintCanvasPainter(
                          transform: _transform,
                          strokes: const [],
                          showMask: _showMask &&
                              review == null &&
                              !previewCurrent &&
                              !_busy,
                          showImageStrokes: false,
                          maskController: _strokeCache,
                        ),
                      ),
                    ),
                    if (_showMask &&
                        _box != null &&
                        review == null &&
                        previewCurrent)
                      _FinalMaskOverlay(
                        transform: _transform,
                        box: _box!,
                        bytes: _maskPreviewBytes!,
                      ),
                    if (_busy && _displayBox != null && streamMaskBytes != null)
                      Positioned.fromRect(
                        rect: _displayBox!.rect,
                        child: IgnorePointer(
                          child: RepaintBoundary(
                            child: ValueListenableBuilder<GenerationFrame?>(
                              valueListenable: _streamFrame,
                              builder: (context, frame, _) => frame == null
                                  ? const SizedBox.shrink()
                                  : InpaintStreamPreview(
                                      bytes: frame.bytes,
                                      maskBytes: streamMaskBytes,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    if (review != null)
                      Positioned.fromRect(
                        rect: _displayBox!.rect,
                        child: InpaintComparison(
                          key: ValueKey('inpaint-compare-$_activeRevision'),
                          beforePath: review.beforePath,
                          afterPath: review.comparisonPath,
                          onGestureActive: (active) =>
                              InpaintWorkspaceCard.gestureActive.value = active,
                        ),
                      ),
                    if (_displayBox != null) _buildBoxFrame(),
                    if (_busy) _buildBusyOverlay(),
                    if (_officialUpscaling)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ColoredBox(
                            color: Colors.black38,
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const CircularProgressIndicator(),
                                  const SizedBox(height: 8),
                                  Text(
                                    _generation.officialUpscaleStatus ??
                                        '官方超分中…',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  InpaintBox? get _displayBox {
    final review = _reviewOpen ? _selectedCandidate : null;
    if (review == null) return _box;
    final rect = review.candidate.worldRect;
    return InpaintBox(
      x: _transform.offsetX + rect.x * _transform.scale,
      y: _transform.offsetY + rect.y * _transform.scale,
      width: rect.width * _transform.scale,
      height: rect.height * _transform.scale,
    );
  }

  /// 框外暗幕。
  Widget _buildBoxDimmer() {
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(painter: _FrameDimmerPainter(_displayBox!.rect)),
      ),
    );
  }

  /// 选择框边框与分辨率标签。
  Widget _buildBoxFrame() {
    final box = _displayBox!;
    final review = _reviewOpen ? _selectedCandidate : null;
    final colors = Theme.of(context).colorScheme;
    const borderColor = Color(0xffffd27b);
    return Positioned.fromRect(
      rect: box.rect,
      child: IgnorePointer(
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: borderColor, width: 2),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Stack(children: [
            if (review == null)
              Positioned(
                left: 6,
                top: 6,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: colors.surface.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '${_resolution.$1} × ${_resolution.$2}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface,
                    ),
                  ),
                ),
              ),
            if (review != null)
              Positioned(
                left: 8,
                bottom: 8,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    child: Text(
                      '${review.width} × ${review.height}'
                      '${review.candidate.seed == null ? '' : ' · Seed ${review.candidate.seed}'}',
                      style: const TextStyle(fontSize: 10),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _buildBusyOverlay() {
    final colors = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder<GenerationFrame?>(
          valueListenable: _streamFrame,
          builder: (context, frame, _) {
            final step = frame?.step;
            final status = frame?.isFinal == true || _addingLayer
                ? '准备候选…'
                : _streamMaskBytes == null
                    ? '准备重绘…'
                    : '生成中 $_batchCompleted/$_batchTotal';
            return Align(
              alignment: frame == null ? Alignment.center : Alignment.topRight,
              child: Container(
                margin: const EdgeInsets.all(8),
                padding: EdgeInsets.symmetric(
                  horizontal: frame == null ? 20 : 10,
                  vertical: frame == null ? 14 : 6,
                ),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: frame == null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(),
                          const SizedBox(height: 10),
                          Text(status, style: const TextStyle(fontSize: 13)),
                        ],
                      )
                    : Text(
                        step == null ? status : '$status · 第 ${step + 1} 步',
                        style: const TextStyle(fontSize: 12),
                      ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 工作区下边工具栏：五种操作模式、笔刷参数、历史与图层管理。
  Widget _buildToolbar(ColorScheme colors) {
    if (_reviewOpen) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Column(children: [
          if (_resultLayers.isNotEmpty) _buildResultLayers(colors),
          _buildBatchControl(),
        ]),
      );
    }
    return Padding(
      key: const ValueKey('inpaint-workspace-toolbar'),
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildToolstrip(colors),
          _buildToolContext(colors),
          _buildBatchControl(),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 4,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: '撤销笔迹',
                  visualDensity: VisualDensity.compact,
                  onPressed: _undo.isEmpty || _busy ? null : _undoStroke,
                  icon: const Icon(CupertinoIcons.arrow_uturn_left, size: 18),
                ),
                IconButton(
                  tooltip: '重做笔迹',
                  visualDensity: VisualDensity.compact,
                  onPressed: _redo.isEmpty || _busy ? null : _redoStroke,
                  icon: const Icon(CupertinoIcons.arrow_uturn_right, size: 18),
                ),
              ]),
              _cornerMenuButton(colors),
              TextButton.icon(
                onPressed: _sourcePath == null || _busy || _addingLayer
                    ? null
                    : _saveCompositeToGallery,
                icon: const Icon(CupertinoIcons.photo_on_rectangle, size: 16),
                label: const Text('保存合成', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          _buildWorkspaceMenu(colors),
          if (_resultLayers.isNotEmpty) _buildResultLayers(colors),
        ],
      ),
    );
  }

  Widget _buildBatchControl() => AnimatedBuilder(
        animation: _generation,
        builder: (context, _) => BatchGenerationControl(
          key: const ValueKey('inpaint-batch-control'),
          sliderKey: const ValueKey('inpaint-batch-slider'),
          value: _generation.batchCount,
          onChanged: _busy ||
                  _addingLayer ||
                  _officialUpscaling ||
                  _generation.isGenerating ||
                  _generation.isProcessingImage
              ? null
              : _generation.updateBatchCount,
        ),
      );

  Widget _buildToolContext(ColorScheme colors) {
    final hint = switch (_uiMode) {
      InpaintUiMode.view => '整体平移 · 双指缩放',
      InpaintUiMode.image => '移动图像 · 靠近输出框边缘时吸附',
      InpaintUiMode.frame => '移动输出框 · 可移出原图 · 双指缩放',
      InpaintUiMode.brush => '绘制笔迹 · 双指移动与缩放原图',
      InpaintUiMode.erase => '擦除当前绘制图层',
    };
    return Row(
      children: [
        Expanded(
          child: Text(
            hint,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant),
          ),
        ),
        IconButton(
          tooltip: '缩小',
          visualDensity: VisualDensity.compact,
          onPressed: _sourcePath == null || _busy
              ? null
              : () => _zoomWorkspace(1 / 1.2),
          icon: const Icon(Icons.remove, size: 18),
        ),
        Text(
          (_transform.scale * 100).round().toString() + '%',
          style: const TextStyle(fontSize: 10),
        ),
        IconButton(
          tooltip: '放大',
          visualDensity: VisualDensity.compact,
          onPressed:
              _sourcePath == null || _busy ? null : () => _zoomWorkspace(1.2),
          icon: const Icon(Icons.add, size: 18),
        ),
        if (_uiMode == InpaintUiMode.frame)
          TextButton(
            onPressed: _busy ? null : _resetFrame,
            child: const Text('重置框', style: TextStyle(fontSize: 10)),
          ),
      ],
    );
  }

  Widget _buildToolstrip(ColorScheme colors) {
    const modes = [
      (InpaintUiMode.view, '整体', Icons.open_with),
      (InpaintUiMode.image, '图像', Icons.image_outlined),
      (InpaintUiMode.frame, '输出框', Icons.crop_free),
      (InpaintUiMode.brush, '画笔', Icons.brush_outlined),
      (InpaintUiMode.erase, '橡皮', Icons.auto_fix_off),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          for (final mode in modes)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: _busy
                    ? null
                    : () {
                        setState(() {
                          _uiMode = mode.$1;
                          if (mode.$1 == InpaintUiMode.brush ||
                              mode.$1 == InpaintUiMode.erase) {
                            _showMask = true;
                          }
                        });
                      },
                onLongPress: !_busy &&
                        (mode.$1 == InpaintUiMode.brush ||
                            mode.$1 == InpaintUiMode.erase)
                    ? () {
                        setState(() {
                          _uiMode = mode.$1;
                          _showMask = true;
                        });
                        _showBrushSettings();
                      }
                    : null,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding:
                      const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
                  decoration: BoxDecoration(
                    color: _uiMode == mode.$1
                        ? (mode.$1 == InpaintUiMode.erase
                            ? colors.error.withValues(alpha: 0.16)
                            : colors.primary.withValues(alpha: 0.16))
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        mode.$3,
                        size: 18,
                        color: _uiMode == mode.$1
                            ? (mode.$1 == InpaintUiMode.erase
                                ? colors.error
                                : colors.primary)
                            : colors.onSurfaceVariant,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        mode.$2,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: _uiMode == mode.$1
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: _uiMode == mode.$1
                              ? (mode.$1 == InpaintUiMode.erase
                                  ? colors.error
                                  : colors.primary)
                              : colors.onSurfaceVariant,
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
  }

  Widget _buildCandidatePanel(ColorScheme colors) {
    final selected = _selectedCandidate;
    if (selected == null) return const SizedBox.shrink();
    final applied = _isApplied(selected);
    return Padding(
      key: const ValueKey('inpaint-candidate-panel'),
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '候选结果 ${_candidates.indexOf(selected) + 1} / ${_candidates.length}',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () {
                        setState(() => _reviewOpen = !_reviewOpen);
                        unawaited(_persistDraftNow());
                      },
                icon: Icon(
                  _reviewOpen ? Icons.edit_outlined : Icons.compare,
                  size: 16,
                ),
                label: Text(_reviewOpen ? '回到编辑' : '滑动对比'),
              ),
            ],
          ),
          SizedBox(
            height: 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _candidates.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final entry = _candidates[index];
                final active = entry.candidate.id == _selectedCandidateId;
                return Semantics(
                  button: true,
                  selected: active,
                  label: '候选 ${index + 1}${_isApplied(entry) ? '，已应用' : ''}',
                  child: InkWell(
                    key: ValueKey('inpaint-candidate-$index'),
                    onTap: _busy
                        ? null
                        : () {
                            setState(() {
                              _selectedCandidateId = entry.candidate.id;
                              _reviewOpen = true;
                            });
                            unawaited(_persistDraftNow());
                          },
                    borderRadius: BorderRadius.circular(9),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 60,
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color:
                              active ? colors.primary : colors.outlineVariant,
                          width: 2,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.file(File(entry.comparisonPath),
                                fit: BoxFit.cover),
                            if (_isApplied(entry))
                              Align(
                                alignment: Alignment.bottomRight,
                                child: ColoredBox(
                                  color: colors.primary,
                                  child: Icon(Icons.check,
                                      size: 16, color: colors.onPrimary),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton(
                key: const ValueKey('inpaint-discard-candidate'),
                onPressed: _busy || applied ? null : _discardSelectedCandidate,
                child: const Text('丢弃'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('inpaint-apply-candidate'),
                  onPressed: _busy || applied ? null : _applySelectedCandidate,
                  icon: const Icon(Icons.check, size: 17),
                  label: Text(applied ? '已应用此结果' : '应用此结果'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showBrushSettings() async {
    if (_busy || _brushSheetOpen) return;
    _brushSheetOpen = true;
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: Theme.of(context).colorScheme.surface,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 560),
        clipBehavior: Clip.antiAlias,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : const AnimationStyle(
                duration: Duration(milliseconds: 280),
                reverseDuration: Duration(milliseconds: 220),
              ),
        builder: (context) => InpaintBrushSheet(
          square: _squareBrush,
          sizeLevel: _brushSizeLevel,
          erase: _uiMode == InpaintUiMode.erase,
          onChanged: (square, sizeLevel) {
            if (!mounted || _busy) return;
            setState(() {
              _squareBrush = square;
              _brushSizeLevel = sizeLevel;
            });
            _scheduleDraftSave();
          },
        ),
      );
    } finally {
      _brushSheetOpen = false;
      unawaited(_persistDraftNow());
    }
  }

  Widget _buildResultLayers(ColorScheme colors) {
    return Container(
      margin: const EdgeInsets.only(top: 5),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(10),
        border:
            Border.all(color: colors.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.layers_outlined, size: 16),
              const SizedBox(width: 6),
              Text(
                '结果图层 ' + _resultLayers.length.toString(),
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          for (final layer in _resultLayers.reversed)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: SizedBox(
                      width: 34,
                      height: 34,
                      child:
                          Image.file(File(layer.imagePath), fit: BoxFit.cover),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(layer.name,
                            style: const TextStyle(fontSize: 11),
                            overflow: TextOverflow.ellipsis),
                        Text(
                          layer.width.toString() +
                              ' × ' +
                              layer.height.toString(),
                          style: TextStyle(
                              fontSize: 9, color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip:
                        layer.visible ? '隐藏' + layer.name : '显示' + layer.name,
                    visualDensity: VisualDensity.compact,
                    onPressed: _busy ? null : () => _toggleResultLayer(layer),
                    icon: Icon(
                      layer.visible
                          ? CupertinoIcons.eye_fill
                          : CupertinoIcons.eye_slash,
                      size: 17,
                    ),
                  ),
                  IconButton(
                    tooltip: '移除' + layer.name,
                    visualDensity: VisualDensity.compact,
                    onPressed: _busy ? null : () => _removeResultLayer(layer),
                    icon: const Icon(CupertinoIcons.trash, size: 17),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Duration get _menuDuration => MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 280);

  Widget _cornerMenuButton(ColorScheme colors) {
    return Semantics(
      expanded: _workspaceMenuExpanded,
      child: TextButton.icon(
        key: const ValueKey('inpaint-workspace-menu-toggle'),
        onPressed: () => setState(() {
          _workspaceMenuExpanded = !_workspaceMenuExpanded;
          if (MediaQuery.disableAnimationsOf(context)) {
            _menuController.value = _workspaceMenuExpanded ? 1 : 0;
          } else if (_workspaceMenuExpanded) {
            _menuController.forward();
          } else {
            _menuController.reverse();
          }
        }),
        icon: AnimatedRotation(
          turns: _workspaceMenuExpanded ? 0.5 : 0,
          duration: _menuDuration,
          curve: Curves.easeInOutCubic,
          child: const Icon(CupertinoIcons.chevron_down, size: 14),
        ),
        label: const Text('工作区', style: TextStyle(fontSize: 12)),
      ),
    );
  }

  Widget _buildWorkspaceMenu(ColorScheme colors) {
    return AnimatedBuilder(
      animation: _menuAnimation,
      builder: (context, child) => Offstage(
        offstage: _menuController.isDismissed,
        child: SizeTransition(
          key: const ValueKey('inpaint-workspace-menu-animation'),
          sizeFactor: _menuAnimation,
          axisAlignment: -1,
          child: FadeTransition(
            opacity: _menuAnimation,
            child: IgnorePointer(
              ignoring: !_workspaceMenuExpanded,
              child: ExcludeFocus(
                excluding: !_workspaceMenuExpanded,
                child: child!,
              ),
            ),
          ),
        ),
      ),
      child: Container(
        key: const ValueKey('inpaint-workspace-menu'),
        margin: const EdgeInsets.only(top: 8, bottom: 4),
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Material(
          color: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                children: [
                  TextButton.icon(
                    onPressed: _sourcePath == null || _busy
                        ? null
                        : _fitStageToContent,
                    icon: const Icon(CupertinoIcons.fullscreen, size: 17),
                    label: const Text('重置视图'),
                  ),
                  TextButton.icon(
                    onPressed: _busy ? null : _pickSource,
                    icon: const Icon(CupertinoIcons.photo, size: 17),
                    label: const Text('导入图片'),
                  ),
                ],
              ),
              ListTile(
                key: const ValueKey('inpaint-clear-strokes'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                minLeadingWidth: 20,
                enabled: _strokes.isNotEmpty && !_busy,
                onTap: _strokes.isNotEmpty && !_busy ? _clearAllStrokes : null,
                leading: Icon(CupertinoIcons.trash,
                    size: 18,
                    color: _strokes.isNotEmpty && !_busy
                        ? colors.error
                        : colors.onSurface.withValues(alpha: 0.38)),
                title: const Text('清空笔迹与遮罩', style: TextStyle(fontSize: 13)),
              ),
              const Divider(height: 20),
              _buildParams(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildParams() {
    return Column(children: [
      _paramSlider('方形遮罩扩展', _expandPixels.toDouble(), 0, 32, (v) {
        _expandPixels = v.round();
        _scheduleDraftSave();
      }, divisions: 32, unit: 'px'),
      _paramSlider('羽化', _featherPixels.toDouble(), 0, 32, (v) {
        _featherPixels = v.round();
        _scheduleDraftSave();
      }, divisions: 32, unit: 'px'),
      _paramSlider(
        '重绘强度',
        _inpaintStrength,
        0.01,
        1,
        (v) {
          _inpaintStrength = v;
          _generation.updateInpaintStrength(v);
          _scheduleDraftSave();
        },
        divisions: 99,
        fractional: true,
      ),
      SwitchListTile.adaptive(
        key: const ValueKey('inpaint-color-correct'),
        contentPadding: EdgeInsets.zero,
        title: const Text('色彩校正', style: TextStyle(fontSize: 13)),
        value: _colorCorrect,
        onChanged: _busy
            ? null
            : (value) {
                setState(() {
                  _colorCorrect = value;
                  _generation.updateInpaintOptions(colorCorrect: value);
                });
                unawaited(_persistDraftNow());
              },
      ),
      SwitchListTile.adaptive(
        key: const ValueKey('inpaint-ignore-original'),
        contentPadding: EdgeInsets.zero,
        title: const Text('忽略原图', style: TextStyle(fontSize: 13)),
        value: _disabledOriginalImage,
        onChanged: _busy
            ? null
            : (value) {
                setState(() {
                  _disabledOriginalImage = value;
                  _generation.updateInpaintOptions(
                      disabledOriginalImage: value);
                });
                unawaited(_persistDraftNow());
              },
      ),
      SwitchListTile.adaptive(
        key: const ValueKey('inpaint-transparent-background'),
        contentPadding: EdgeInsets.zero,
        title: const Text('透明背景', style: TextStyle(fontSize: 13)),
        value: _generation.inpaintTransparentBackground,
        onChanged: _busy
            ? null
            : (value) {
                setState(() {
                  _generation.updateTransparentBackground(value, inpaint: true);
                });
              },
      ),
    ]);
  }

  Widget _paramSlider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged, {
    int? divisions,
    String unit = '',
    bool fractional = false,
  }) {
    final display =
        fractional ? value.toStringAsFixed(2) : '${value.round()} $unit';
    return Column(
      // Flutter 3.47 can retain stale Slider semantics parents when disabled
      // offstage (flutter/flutter#193706). Remount only the hidden row; values
      // live in the workspace state, and visible/menu animations stay intact.
      key: ValueKey(
          'inpaint-parameter-$label-${_busy && !_workspaceMenuExpanded}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 13))),
          Text(display,
              style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ]),
        Slider(
          key: ValueKey('inpaint-setting-$label'),
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          label: display,
          onChanged: _busy ? null : (v) => setState(() => onChanged(v)),
        ),
      ],
    );
  }

  /// 遮罩预览签名：框位置/尺寸/笔迹/参数任一变化即重新生成（防抖 250ms）。
  String get _maskPreviewCurrentSignature {
    final box = _box;
    final sourcePng = _sourcePngBytes;
    if (box == null || sourcePng == null) return '';
    return [
      _sourceLoadRevision,
      box.x,
      box.y,
      box.width,
      box.height,
      _transform.offsetX,
      _transform.offsetY,
      _transform.scale,
      _expandPixels,
      _strokesRevision,
      _generation.selectedResolution,
    ].join('|');
  }

  void _scheduleMaskPreview() {
    if (!_showMask ||
        _reviewOpen ||
        _busy ||
        _draft != null ||
        _pointers.isNotEmpty ||
        _sourceTransparency == null ||
        (_loadingSourcePath != null && _loadingSourcePath != _sourcePath)) {
      if (!_maskPreviewScheduler.isSuspended) _maskPreviewScheduler.suspend();
      return;
    }
    _maskPreviewScheduler.resume();
    final pendingSignature = _maskPreviewCurrentSignature;
    if (pendingSignature.isEmpty || pendingSignature == _maskPreviewSignature) {
      return;
    }
    _maskPreviewScheduler.schedule(pendingSignature, () {
      final box = _box!;
      // Snapshot only after the debounce and the single-worker gate. Pointer
      // moves never copy all stroke points or queue obsolete snapshots.
      final strokes = List<InpaintStroke>.of(_strokes, growable: false);
      final hasImageEdits = strokes.any(
        (stroke) => stroke.target == InpaintPaintTarget.image,
      );
      final worldRect = InpaintViewport(
        x: (box.x - _transform.offsetX) / _transform.scale,
        y: (box.y - _transform.offsetY) / _transform.scale,
        width: box.width / _transform.scale,
        height: box.height / _transform.scale,
      );
      return compute<_MaskPreviewInput, Uint8List>(
        _maskPreviewIsolate,
        _MaskPreviewInput(
          sourcePng: hasImageEdits ? _sourcePngBytes : null,
          transparency: _sourceTransparency!,
          strokes: strokes,
          worldRect: worldRect,
          outputWidth: _resolution.$1,
          outputHeight: _resolution.$2,
          expandPixels: _expandPixels,
          borderPixels: (2 * _resolution.$1 / box.width).ceil().clamp(1, 8),
        ),
        debugLabel: 'inpaint-mask-preview',
      );
    }, (signature, bytes) async {
      if (!mounted ||
          _maskPreviewCurrentSignature != signature ||
          _pointers.isNotEmpty ||
          _draft != null ||
          _busy) {
        return;
      }
      // Keep the live contour visible until the replacement image is decoded.
      var decoded = true;
      await precacheImage(MemoryImage(bytes), context,
          onError: (_, __) => decoded = false);
      if (!mounted ||
          !decoded ||
          _maskPreviewCurrentSignature != signature ||
          _pointers.isNotEmpty ||
          _draft != null ||
          _busy ||
          _reviewOpen) return;
      setState(() {
        _maskPreviewSignature = signature;
        _maskPreviewBytes = bytes;
      });
    });
  }
}

/// 局部重绘中的单个角色提示词编辑卡片。
class _InpaintCharacterPromptCard extends StatefulWidget {
  final CharacterSpec character;
  final int roleNumber;
  final bool expanded;
  final bool enabled;
  final bool continuous;
  final double aspectRatio;
  final VoidCallback onToggleExpanded;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onDelete;
  final ValueChanged<CharacterSpec> onChanged;
  final VoidCallback onAutoPosition;
  final ValueChanged<bool> onPositionGestureChanged;

  const _InpaintCharacterPromptCard({
    super.key,
    required this.character,
    required this.roleNumber,
    required this.expanded,
    required this.enabled,
    required this.continuous,
    required this.aspectRatio,
    required this.onToggleExpanded,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
    required this.onChanged,
    required this.onAutoPosition,
    required this.onPositionGestureChanged,
  });

  @override
  State<_InpaintCharacterPromptCard> createState() =>
      _InpaintCharacterPromptCardState();
}

class _InpaintCharacterPromptCardState
    extends State<_InpaintCharacterPromptCard> {
  late final TextEditingController _promptController;
  late final TextEditingController _negativeController;

  @override
  void initState() {
    super.initState();
    _promptController = TextEditingController(text: widget.character.prompt);
    _negativeController =
        TextEditingController(text: widget.character.uc ?? '');
  }

  @override
  void didUpdateWidget(covariant _InpaintCharacterPromptCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncController(_promptController, widget.character.prompt);
    _syncController(_negativeController, widget.character.uc ?? '');
  }

  void _syncController(TextEditingController controller, String value) {
    if (controller.text == value) return;
    controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
  }

  @override
  void dispose() {
    _promptController.dispose();
    _negativeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final character = widget.character;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
        border:
            Border.all(color: colors.outlineVariant.withValues(alpha: 0.55)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 2, 2, 2),
            child: Row(
              children: [
                Icon(CupertinoIcons.person_crop_circle,
                    size: 17, color: colors.onSurfaceVariant),
                const SizedBox(width: 6),
                Expanded(
                  child: InkWell(
                    key: ValueKey(
                        'inpaint-character-header-${widget.roleNumber}'),
                    onTap: widget.onToggleExpanded,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        '角色 ${widget.roleNumber}',
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
                if (!character.enabled)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Text('已停用',
                        style: TextStyle(
                            fontSize: 10, color: colors.onSurfaceVariant)),
                  ),
                Transform.scale(
                  scale: 0.8,
                  child: Switch.adaptive(
                    key: ValueKey(
                        'inpaint-character-enabled-${widget.roleNumber}'),
                    value: character.enabled,
                    onChanged: widget.enabled
                        ? (value) =>
                            widget.onChanged(character.copyWith(enabled: value))
                        : null,
                  ),
                ),
                IconButton(
                  tooltip: '角色上移',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onMoveUp,
                  icon: const Icon(CupertinoIcons.arrow_up, size: 15),
                ),
                IconButton(
                  tooltip: '角色下移',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onMoveDown,
                  icon: const Icon(CupertinoIcons.arrow_down, size: 15),
                ),
                IconButton(
                  key:
                      ValueKey('inpaint-remove-character-${widget.roleNumber}'),
                  tooltip: '删除角色',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.onDelete,
                  icon: Icon(CupertinoIcons.delete,
                      size: 15, color: colors.error),
                ),
                Icon(
                  widget.expanded
                      ? CupertinoIcons.chevron_up
                      : CupertinoIcons.chevron_down,
                  size: 13,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
              ],
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 160),
            crossFadeState: widget.expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: IgnorePointer(
              ignoring: !widget.enabled,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    PromptTagField(
                      fieldKey: ValueKey(
                          'inpaint-character-prompt-${widget.roleNumber}'),
                      controller: _promptController,
                      enabled: widget.enabled,
                      minLines: 3,
                      maxLines: 6,
                      textInputAction: TextInputAction.newline,
                      style: const TextStyle(fontSize: 12),
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: '角色 ${widget.roleNumber} 正向提示词',
                        hintText: '描述该角色的特征',
                        alignLabelWithHint: true,
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (value) =>
                          widget.onChanged(character.copyWith(prompt: value)),
                    ),
                    const SizedBox(height: 8),
                    PromptTagField(
                      fieldKey: ValueKey(
                          'inpaint-character-negative-${widget.roleNumber}'),
                      controller: _negativeController,
                      enabled: widget.enabled,
                      minLines: 2,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      style: const TextStyle(fontSize: 12),
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: '角色 ${widget.roleNumber} 负向提示词',
                        hintText: '描述该角色要排除的特征',
                        alignLabelWithHint: true,
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (value) => widget.onChanged(
                        character.copyWith(
                          uc: value.isEmpty ? null : value,
                          clearUc: value.isEmpty,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    CharacterPositionEditor(
                      aspectRatio: widget.aspectRatio,
                      continuous: widget.continuous,
                      roleNumber: widget.roleNumber,
                      x: character.centerX,
                      y: character.centerY,
                      onAuto: widget.onAutoPosition,
                      onGestureActive: widget.onPositionGestureChanged,
                      onChanged: (point) => widget.onChanged(
                        character.copyWith(
                          centerX: point.dx,
                          centerY: point.dy,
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
  }
}

/// 与请求一致的最终遮罩预览。
class _FinalMaskOverlay extends StatelessWidget {
  final InpaintTransform transform;
  final InpaintBox box;
  final Uint8List bytes;

  const _FinalMaskOverlay({
    required this.transform,
    required this.box,
    required this.bytes,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: box.x,
      top: box.y,
      width: box.width,
      height: box.height,
      child: IgnorePointer(child: Image.memory(bytes, fit: BoxFit.fill)),
    );
  }
}

class _FrameDimmerPainter extends CustomPainter {
  final Rect frame;
  const _FrameDimmerPainter(this.frame);

  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    final inside = frame.intersect(Offset.zero & size);
    if (!inside.isEmpty) outside.addRect(inside);
    canvas.drawPath(outside, Paint()..color = const Color(0x73000000));
  }

  @override
  bool shouldRepaint(_FrameDimmerPainter oldDelegate) =>
      oldDelegate.frame != frame;
}
