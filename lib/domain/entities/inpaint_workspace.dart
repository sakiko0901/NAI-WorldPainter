import 'dart:math' as math;
import 'dart:ui';

import 'package:equatable/equatable.dart';

/// 局部重绘工作区内的绘制目标。
enum InpaintPaintTarget { mask, image }

enum InpaintStrokeMode { paint, erase }

enum InpaintStrokeType { path, rectangle }

enum InpaintCandidateStatus { pending, kept, primary }

/// Square brush grid size in source-image pixels.
const double inpaintBrushGridCellSize = 8;

/// Returns the grid cells covered by a square brush stroke, joined with a
/// Bresenham line so quick pointer movements do not leave gaps.
Set<(int, int)> inpaintSquareBrushCells(InpaintStroke stroke) {
  if (!stroke.square || stroke.points.isEmpty) return {};
  final diameter =
      math.max(1, (stroke.size / inpaintBrushGridCellSize).round());
  final half = diameter ~/ 2;
  final shift = diameter.isEven ? 0.5 : 0.0;
  final points = stroke.points
      .map((point) => (
            (point.x / inpaintBrushGridCellSize + shift).floor(),
            (point.y / inpaintBrushGridCellSize + shift).floor(),
          ))
      .toList(growable: false);
  final cells = <(int, int)>{};

  for (var index = 0; index < points.length; index++) {
    final from = index == 0 ? points[index] : points[index - 1];
    final to = points[index];
    var x = from.$1;
    var y = from.$2;
    final dx = (to.$1 - x).abs();
    final dy = (to.$2 - y).abs();
    final sx = x < to.$1 ? 1 : -1;
    final sy = y < to.$2 ? 1 : -1;
    var error = dx - dy;
    while (true) {
      for (var oy = -half; oy < diameter - half; oy++) {
        for (var ox = -half; ox < diameter - half; ox++) {
          cells.add((x + ox, y + oy));
        }
      }
      if (x == to.$1 && y == to.$2) break;
      final twice = error * 2;
      if (twice > -dy) {
        error -= dy;
        x += sx;
      }
      if (twice < dx) {
        error += dx;
        y += sy;
      }
    }
  }
  return cells;
}

class InpaintPoint extends Equatable {
  final double x;
  final double y;

  const InpaintPoint(this.x, this.y);

  Offset get offset => Offset(x, y);

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  factory InpaintPoint.fromJson(Map<String, dynamic> json) => InpaintPoint(
        _asDouble(json['x']) ?? 0,
        _asDouble(json['y']) ?? 0,
      );

  static InpaintPoint? tryFromDynamic(Object? raw) {
    if (raw is List && raw.length >= 2) {
      final x = _asDouble(raw[0]);
      final y = _asDouble(raw[1]);
      if (x != null && y != null) return InpaintPoint(x, y);
      return null;
    }
    if (raw is Map) {
      final x = _asDouble(raw['x']);
      final y = _asDouble(raw['y']);
      if (x != null && y != null) return InpaintPoint(x, y);
    }
    return null;
  }

  @override
  List<Object?> get props => [x, y];
}

class InpaintStroke extends Equatable {
  final InpaintPaintTarget target;
  final InpaintStrokeMode mode;
  final InpaintStrokeType type;
  final double size;
  final int color;
  final double opacity;
  final List<InpaintPoint> points;
  final InpaintPoint? start;
  final Rect? rectangle;

  /// 笔刷形状：true = 方形，false = 圆形（默认）。
  final bool square;

  const InpaintStroke({
    required this.target,
    required this.mode,
    required this.type,
    required this.size,
    this.color = 0xffff4d4f,
    this.opacity = 0.35,
    this.points = const [],
    this.start,
    this.rectangle,
    this.square = false,
  });

  Map<String, dynamic> toJson() => {
        'target': target.name,
        'mode': mode.name,
        'type': type.name,
        'size': size,
        'color': color,
        'opacity': opacity,
        'square': square,
        'points': [
          for (final point in points) [point.x, point.y],
        ],
        if (start != null) 'start': start!.toJson(),
        if (rectangle != null)
          'rectangle': {
            'left': rectangle!.left,
            'top': rectangle!.top,
            'width': rectangle!.width,
            'height': rectangle!.height,
          },
      };

  factory InpaintStroke.fromJson(Map<String, dynamic> json) =>
      tryFromJson(json) ??
      const InpaintStroke(
        target: InpaintPaintTarget.mask,
        mode: InpaintStrokeMode.paint,
        type: InpaintStrokeType.path,
        size: 16,
      );

  static InpaintStroke? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = Map<String, dynamic>.from(raw);
    final rawPoints = json['points'];
    final points = <InpaintPoint>[];
    if (rawPoints is List) {
      for (final item in rawPoints) {
        final parsed = InpaintPoint.tryFromDynamic(item);
        if (parsed != null) points.add(parsed);
      }
    }
    Rect? rect;
    final rawRect = json['rectangle'];
    if (rawRect is Map) {
      final left = _asDouble(rawRect['left']);
      final top = _asDouble(rawRect['top']);
      final width = _asDouble(rawRect['width']);
      final height = _asDouble(rawRect['height']);
      if (left != null && top != null && width != null && height != null) {
        rect = Rect.fromLTWH(left, top, width, height);
      }
    }
    final size = (_asDouble(json['size']) ?? 16.0).clamp(1.0, 4096.0).toDouble();
    final opacity =
        (_asDouble(json['opacity']) ?? 0.35).clamp(0.0, 1.0).toDouble();
    return InpaintStroke(
      target: _enumByName(
        InpaintPaintTarget.values,
        json['target'],
        InpaintPaintTarget.mask,
      ),
      mode: _enumByName(
        InpaintStrokeMode.values,
        json['mode'],
        InpaintStrokeMode.paint,
      ),
      type: _enumByName(
        InpaintStrokeType.values,
        json['type'],
        InpaintStrokeType.path,
      ),
      size: size,
      color: _asInt(json['color']) ?? 0xffff4d4f,
      opacity: opacity,
      square: _asBool(json['square']) ?? false,
      points: points,
      start: InpaintPoint.tryFromDynamic(json['start']),
      rectangle: rect,
    );
  }

  @override
  List<Object?> get props => [
        target,
        mode,
        type,
        size,
        color,
        opacity,
        points,
        start,
        rectangle,
        square,
      ];
}

class InpaintTransform extends Equatable {
  final double scale;
  final double offsetX;
  final double offsetY;

  const InpaintTransform({
    this.scale = 1,
    this.offsetX = 0,
    this.offsetY = 0,
  });

  InpaintTransform copyWith(
          {double? scale, double? offsetX, double? offsetY}) =>
      InpaintTransform(
        scale: scale ?? this.scale,
        offsetX: offsetX ?? this.offsetX,
        offsetY: offsetY ?? this.offsetY,
      );

  InpaintPoint screenToWorld(InpaintPoint point) => InpaintPoint(
        (point.x - offsetX) / scale,
        (point.y - offsetY) / scale,
      );

  @override
  List<Object?> get props => [scale, offsetX, offsetY];
}

class InpaintViewport extends Equatable {
  final double x;
  final double y;
  final double width;
  final double height;

  const InpaintViewport({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  Map<String, dynamic> toJson() => {
        'x': x,
        'y': y,
        'width': width,
        'height': height,
      };

  factory InpaintViewport.fromJson(Map<String, dynamic> json) =>
      tryFromJson(json) ??
      const InpaintViewport(x: 0, y: 0, width: 1, height: 1);

  static InpaintViewport? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final x = _asDouble(raw['x']);
    final y = _asDouble(raw['y']);
    final width = _asDouble(raw['width']);
    final height = _asDouble(raw['height']);
    if (x == null ||
        y == null ||
        width == null ||
        height == null ||
        width <= 0 ||
        height <= 0) {
      return null;
    }
    return InpaintViewport(x: x, y: y, width: width, height: height);
  }

  InpaintViewport move(double dx, double dy) => InpaintViewport(
        x: x + dx,
        y: y + dy,
        width: width,
        height: height,
      );

  InpaintViewport resize(double factor, double aspectRatio) {
    final nextWidth = (width * factor).clamp(96.0, 3200.0).toDouble();
    final nextHeight = nextWidth / aspectRatio;
    return InpaintViewport(
      x: x + (width - nextWidth) / 2,
      y: y + (height - nextHeight) / 2,
      width: nextWidth,
      height: nextHeight,
    );
  }

  @override
  List<Object?> get props => [x, y, width, height];
}

/// 屏幕坐标系下的选择框（宽高比固定为输出分辨率）。
class InpaintBox extends Equatable {
  final double x;
  final double y;
  final double width;
  final double height;

  const InpaintBox({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  Rect get rect => Rect.fromLTWH(x, y, width, height);

  InpaintBox translate(double dx, double dy) => InpaintBox(
        x: x + dx,
        y: y + dy,
        width: width,
        height: height,
      );

  @override
  List<Object?> get props => [x, y, width, height];
}

class InpaintFeather extends Equatable {
  final int top;
  final int right;
  final int bottom;
  final int left;

  const InpaintFeather(
      {this.top = 0, this.right = 0, this.bottom = 0, this.left = 0});

  bool get isZero => top == 0 && right == 0 && bottom == 0 && left == 0;

  @override
  List<Object?> get props => [top, right, bottom, left];
}

class InpaintCandidate extends Equatable {
  final String id;
  final String imagePath;

  /// 重绘前的基础图（截取自选框范围，输出分辨率大小）。
  final String baseImagePath;

  /// 本轮工作区会话的完整底图，用于应用候选时合并。
  final String workspaceImagePath;
  final String maskImagePath;

  /// 生成时选框对应的图像世界坐标范围。
  final InpaintViewport worldRect;
  final InpaintCandidateStatus status;
  final int? seed;

  const InpaintCandidate({
    required this.id,
    required this.imagePath,
    required this.baseImagePath,
    required this.workspaceImagePath,
    required this.maskImagePath,
    required this.worldRect,
    this.status = InpaintCandidateStatus.pending,
    this.seed,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'imagePath': imagePath,
        'baseImagePath': baseImagePath,
        'workspaceImagePath': workspaceImagePath,
        'maskImagePath': maskImagePath,
        'worldRect': worldRect.toJson(),
        'status': status.name,
        if (seed != null) 'seed': seed,
      };

  factory InpaintCandidate.fromJson(Map<String, dynamic> json) =>
      tryFromJson(json) ??
      const InpaintCandidate(
        id: '',
        imagePath: '',
        baseImagePath: '',
        workspaceImagePath: '',
        maskImagePath: '',
        worldRect: InpaintViewport(x: 0, y: 0, width: 1, height: 1),
      );

  static InpaintCandidate? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _asNonEmptyString(raw['id']);
    final imagePath = _asNonEmptyString(raw['imagePath']);
    final baseImagePath = _asNonEmptyString(raw['baseImagePath']);
    final workspaceImagePath = _asNonEmptyString(raw['workspaceImagePath']);
    final maskImagePath = _asNonEmptyString(raw['maskImagePath']);
    final worldRect = InpaintViewport.tryFromJson(raw['worldRect']);
    if (id == null ||
        imagePath == null ||
        baseImagePath == null ||
        workspaceImagePath == null ||
        maskImagePath == null ||
        worldRect == null) {
      return null;
    }
    return InpaintCandidate(
      id: id,
      imagePath: imagePath,
      baseImagePath: baseImagePath,
      workspaceImagePath: workspaceImagePath,
      maskImagePath: maskImagePath,
      worldRect: worldRect,
      status: _enumByName(
        InpaintCandidateStatus.values,
        raw['status'],
        InpaintCandidateStatus.pending,
      ),
      seed: _asInt(raw['seed']),
    );
  }

  InpaintCandidate copyWith({
    String? baseImagePath,
    String? workspaceImagePath,
    String? maskImagePath,
    InpaintCandidateStatus? status,
  }) =>
      InpaintCandidate(
        id: id,
        imagePath: imagePath,
        baseImagePath: baseImagePath ?? this.baseImagePath,
        workspaceImagePath: workspaceImagePath ?? this.workspaceImagePath,
        maskImagePath: maskImagePath ?? this.maskImagePath,
        worldRect: worldRect,
        status: status ?? this.status,
        seed: seed,
      );

  @override
  List<Object?> get props => [
        id,
        imagePath,
        baseImagePath,
        workspaceImagePath,
        maskImagePath,
        worldRect,
        status,
        seed,
      ];
}

/// A generated inpaint patch displayed above the immutable source image.
class InpaintResultLayer extends Equatable {
  final String id;
  final String name;
  final String imagePath;
  final int width;
  final int height;
  final InpaintViewport worldRect;
  final bool visible;

  const InpaintResultLayer({
    required this.id,
    required this.name,
    required this.imagePath,
    required this.width,
    required this.height,
    required this.worldRect,
    this.visible = true,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'imagePath': imagePath,
        'width': width,
        'height': height,
        'worldRect': worldRect.toJson(),
        'visible': visible,
      };

  factory InpaintResultLayer.fromJson(Map<String, dynamic> json) =>
      tryFromJson(json) ??
      const InpaintResultLayer(
        id: '',
        name: '',
        imagePath: '',
        width: 1,
        height: 1,
        worldRect: InpaintViewport(x: 0, y: 0, width: 1, height: 1),
      );

  static InpaintResultLayer? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = _asNonEmptyString(raw['id']);
    final name = _asNonEmptyString(raw['name']);
    final imagePath = _asNonEmptyString(raw['imagePath']);
    final width = _asInt(raw['width']);
    final height = _asInt(raw['height']);
    final worldRect = InpaintViewport.tryFromJson(raw['worldRect']);
    if (id == null ||
        name == null ||
        imagePath == null ||
        width == null ||
        height == null ||
        width <= 0 ||
        height <= 0 ||
        worldRect == null) {
      return null;
    }
    return InpaintResultLayer(
      id: id,
      name: name,
      imagePath: imagePath,
      width: width,
      height: height,
      worldRect: worldRect,
      visible: _asBool(raw['visible']) ?? true,
    );
  }

  InpaintResultLayer copyWith({bool? visible}) => InpaintResultLayer(
        id: id,
        name: name,
        imagePath: imagePath,
        width: width,
        height: height,
        worldRect: worldRect,
        visible: visible ?? this.visible,
      );

  @override
  List<Object?> get props => [
        id,
        name,
        imagePath,
        width,
        height,
        worldRect,
        visible,
      ];
}

class InpaintReviewCandidate extends Equatable {
  final InpaintCandidate candidate;
  final String layerPath;
  final String comparisonPath;
  final String beforePath;
  final int width;
  final int height;

  const InpaintReviewCandidate(
    this.candidate,
    this.layerPath,
    this.comparisonPath,
    this.beforePath,
    this.width,
    this.height,
  );

  Map<String, dynamic> toJson() => {
        'candidate': candidate.toJson(),
        'layerPath': layerPath,
        'comparisonPath': comparisonPath,
        'beforePath': beforePath,
        'width': width,
        'height': height,
      };

  factory InpaintReviewCandidate.fromJson(Map<String, dynamic> json) =>
      tryFromJson(json) ??
      InpaintReviewCandidate(
        InpaintCandidate.fromJson(const {}),
        '',
        '',
        '',
        1,
        1,
      );

  static InpaintReviewCandidate? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final candidate = InpaintCandidate.tryFromJson(raw['candidate']);
    final layerPath = _asNonEmptyString(raw['layerPath']);
    final comparisonPath = _asNonEmptyString(raw['comparisonPath']);
    final beforePath = _asNonEmptyString(raw['beforePath']);
    final width = _asInt(raw['width']);
    final height = _asInt(raw['height']);
    if (candidate == null ||
        layerPath == null ||
        comparisonPath == null ||
        beforePath == null ||
        width == null ||
        height == null ||
        width <= 0 ||
        height <= 0) {
      return null;
    }
    return InpaintReviewCandidate(
      candidate,
      layerPath,
      comparisonPath,
      beforePath,
      width,
      height,
    );
  }

  @override
  List<Object?> get props => [
        candidate,
        layerPath,
        comparisonPath,
        beforePath,
        width,
        height,
      ];
}

class InpaintWorkspaceDraft extends Equatable {
  static const int currentVersion = 1;

  final int version;
  final String sourcePath;
  final InpaintViewport? worldBox;
  final List<InpaintStroke> strokes;
  final List<InpaintResultLayer> resultLayers;
  final List<InpaintReviewCandidate> candidates;
  final String? selectedCandidateId;
  final bool reviewOpen;
  final int layerSequence;
  final int expandPixels;
  final int featherPixels;
  final double inpaintStrength;
  final bool disabledOriginalImage;
  final bool colorCorrect;
  final bool squareBrush;
  final int brushSizeLevel;
  final bool showMask;

  const InpaintWorkspaceDraft({
    this.version = currentVersion,
    required this.sourcePath,
    this.worldBox,
    this.strokes = const [],
    this.resultLayers = const [],
    this.candidates = const [],
    this.selectedCandidateId,
    this.reviewOpen = false,
    this.layerSequence = 0,
    this.expandPixels = 8,
    this.featherPixels = 8,
    this.inpaintStrength = 0.96,
    this.disabledOriginalImage = false,
    this.colorCorrect = true,
    this.squareBrush = false,
    this.brushSizeLevel = 3,
    this.showMask = true,
  });

  InpaintWorkspaceDraft copyWith({
    int? version,
    String? sourcePath,
    InpaintViewport? worldBox,
    bool clearWorldBox = false,
    List<InpaintStroke>? strokes,
    List<InpaintResultLayer>? resultLayers,
    List<InpaintReviewCandidate>? candidates,
    String? selectedCandidateId,
    bool clearSelectedCandidateId = false,
    bool? reviewOpen,
    int? layerSequence,
    int? expandPixels,
    int? featherPixels,
    double? inpaintStrength,
    bool? disabledOriginalImage,
    bool? colorCorrect,
    bool? squareBrush,
    int? brushSizeLevel,
    bool? showMask,
  }) =>
      InpaintWorkspaceDraft(
        version: version ?? this.version,
        sourcePath: sourcePath ?? this.sourcePath,
        worldBox: clearWorldBox ? null : (worldBox ?? this.worldBox),
        strokes: strokes ?? this.strokes,
        resultLayers: resultLayers ?? this.resultLayers,
        candidates: candidates ?? this.candidates,
        selectedCandidateId: clearSelectedCandidateId
            ? null
            : (selectedCandidateId ?? this.selectedCandidateId),
        reviewOpen: reviewOpen ?? this.reviewOpen,
        layerSequence: layerSequence ?? this.layerSequence,
        expandPixels: expandPixels ?? this.expandPixels,
        featherPixels: featherPixels ?? this.featherPixels,
        inpaintStrength: inpaintStrength ?? this.inpaintStrength,
        disabledOriginalImage:
            disabledOriginalImage ?? this.disabledOriginalImage,
        colorCorrect: colorCorrect ?? this.colorCorrect,
        squareBrush: squareBrush ?? this.squareBrush,
        brushSizeLevel: brushSizeLevel ?? this.brushSizeLevel,
        showMask: showMask ?? this.showMask,
      );

  Map<String, dynamic> toJson() => {
        'version': version,
        'sourcePath': sourcePath,
        if (worldBox != null) 'worldBox': worldBox!.toJson(),
        'strokes': [for (final stroke in strokes) stroke.toJson()],
        'resultLayers': [for (final layer in resultLayers) layer.toJson()],
        'candidates': [for (final candidate in candidates) candidate.toJson()],
        if (selectedCandidateId != null)
          'selectedCandidateId': selectedCandidateId,
        'reviewOpen': reviewOpen,
        'layerSequence': layerSequence,
        'expandPixels': expandPixels,
        'featherPixels': featherPixels,
        'inpaintStrength': inpaintStrength,
        'disabledOriginalImage': disabledOriginalImage,
        'colorCorrect': colorCorrect,
        'squareBrush': squareBrush,
        'brushSizeLevel': brushSizeLevel,
        'showMask': showMask,
      };

  static InpaintWorkspaceDraft? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final sourcePath = _asNonEmptyString(raw['sourcePath']);
    if (sourcePath == null) return null;

    final strokes = <InpaintStroke>[];
    final rawStrokes = raw['strokes'];
    if (rawStrokes is List) {
      for (final item in rawStrokes) {
        final parsed = InpaintStroke.tryFromJson(item);
        if (parsed != null) strokes.add(parsed);
      }
    }

    final resultLayers = <InpaintResultLayer>[];
    final rawLayers = raw['resultLayers'];
    if (rawLayers is List) {
      for (final item in rawLayers) {
        final parsed = InpaintResultLayer.tryFromJson(item);
        if (parsed != null) resultLayers.add(parsed);
      }
    }

    final candidates = <InpaintReviewCandidate>[];
    final rawCandidates = raw['candidates'];
    if (rawCandidates is List) {
      for (final item in rawCandidates) {
        final parsed = InpaintReviewCandidate.tryFromJson(item);
        if (parsed != null) candidates.add(parsed);
      }
    }

    return InpaintWorkspaceDraft(
      version: _asInt(raw['version']) ?? currentVersion,
      sourcePath: sourcePath,
      worldBox: InpaintViewport.tryFromJson(raw['worldBox']),
      strokes: strokes,
      resultLayers: resultLayers,
      candidates: candidates,
      selectedCandidateId: _asNonEmptyString(raw['selectedCandidateId']),
      reviewOpen: _asBool(raw['reviewOpen']) ?? false,
      layerSequence: math.max(0, _asInt(raw['layerSequence']) ?? 0),
      expandPixels: (_asInt(raw['expandPixels']) ?? 8).clamp(0, 32).toInt(),
      featherPixels: (_asInt(raw['featherPixels']) ?? 8).clamp(0, 32).toInt(),
      inpaintStrength:
          (_asDouble(raw['inpaintStrength']) ?? 0.96).clamp(0.01, 1.0).toDouble(),
      disabledOriginalImage: _asBool(raw['disabledOriginalImage']) ?? false,
      colorCorrect: _asBool(raw['colorCorrect']) ?? true,
      squareBrush: _asBool(raw['squareBrush']) ?? false,
      brushSizeLevel:
          (_asInt(raw['brushSizeLevel']) ?? 3).clamp(1, 10).toInt(),
      showMask: _asBool(raw['showMask']) ?? true,
    );
  }

  @override
  List<Object?> get props => [
        version,
        sourcePath,
        worldBox,
        strokes,
        resultLayers,
        candidates,
        selectedCandidateId,
        reviewOpen,
        layerSequence,
        expandPixels,
        featherPixels,
        inpaintStrength,
        disabledOriginalImage,
        colorCorrect,
        squareBrush,
        brushSizeLevel,
        showMask,
      ];
}

class InpaintWorkspaceResult extends Equatable {
  final String? sourceImagePath;
  final String? maskImagePath;
  final String prompt;
  final String negativePrompt;
  final double inpaintStrength;
  final bool disabledOriginalImage;
  final bool colorCorrect;

  const InpaintWorkspaceResult({
    required this.sourceImagePath,
    required this.maskImagePath,
    required this.prompt,
    required this.negativePrompt,
    required this.inpaintStrength,
    required this.disabledOriginalImage,
    required this.colorCorrect,
  });

  @override
  List<Object?> get props => [
        sourceImagePath,
        maskImagePath,
        prompt,
        negativePrompt,
        inpaintStrength,
        disabledOriginalImage,
        colorCorrect,
      ];
}

class InpaintWorkspaceSnapshot extends Equatable {
  final InpaintTransform transform;
  final InpaintViewport viewport;
  final List<InpaintStroke> strokes;

  const InpaintWorkspaceSnapshot({
    required this.transform,
    required this.viewport,
    required this.strokes,
  });

  @override
  List<Object?> get props => [transform, viewport, strokes];
}

double? _asDouble(Object? value) {
  if (value is num) {
    final result = value.toDouble();
    return result.isFinite ? result : null;
  }
  if (value is String) {
    final result = double.tryParse(value);
    if (result != null && result.isFinite) return result;
  }
  return null;
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

bool? _asBool(Object? value) => value is bool ? value : null;

String? _asNonEmptyString(Object? value) {
  if (value is String && value.isNotEmpty) return value;
  return null;
}

T _enumByName<T extends Enum>(List<T> values, Object? raw, T fallback) {
  if (raw is String) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
  }
  return fallback;
}
