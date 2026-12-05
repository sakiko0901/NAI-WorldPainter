import 'package:equatable/equatable.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';

/// 标签 / 元数据来源
enum TagSource { naiMetadata, wdTagger, sdMetadata, comfyuiMetadata }

/// 单个标签条目
class TagEntry extends Equatable {
  final String tag;
  final double confidence; // 0~1，wd-tagger 有值；原图元数据默认 1.0
  final bool selected;

  const TagEntry({
    required this.tag,
    this.confidence = 1.0,
    this.selected = true,
  });

  TagEntry copyWith({bool? selected}) => TagEntry(
        tag: tag,
        confidence: confidence,
        selected: selected ?? this.selected,
      );

  @override
  List<Object?> get props => [tag, confidence, selected];
}

/// 解析出的 LoRA 条目（SD WebUI / ComfyUI）
class ParsedLora extends Equatable {
  final String name;
  final double weight;
  final double? clipWeight;
  final String? hash;

  const ParsedLora({
    required this.name,
    required this.weight,
    this.clipWeight,
    this.hash,
  });

  ParsedLora copyWith({String? hash}) => ParsedLora(
        name: name,
        weight: weight,
        clipWeight: clipWeight,
        hash: hash ?? this.hash,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'weight': weight,
        if (clipWeight != null) 'clipWeight': clipWeight,
        if (hash != null) 'hash': hash,
      };

  factory ParsedLora.fromJson(Map<String, dynamic> json) => ParsedLora(
        name: json['name'] as String? ?? '',
        weight: (json['weight'] as num?)?.toDouble() ?? 1.0,
        clipWeight: (json['clipWeight'] as num?)?.toDouble(),
        hash: json['hash'] as String?,
      );

  @override
  List<Object?> get props => [name, weight, clipWeight, hash];
}

/// 解析出的 Vibe Transfer 元数据（NovelAI）
class ParsedVibe extends Equatable {
  final String? encoding;
  final double strength;
  final double? informationExtracted;
  final bool needsLocalMatch;

  const ParsedVibe({
    this.encoding,
    required this.strength,
    this.informationExtracted,
    this.needsLocalMatch = false,
  });

  Map<String, dynamic> toJson() => {
        if (encoding != null) 'encoding': encoding,
        'strength': strength,
        if (informationExtracted != null)
          'informationExtracted': informationExtracted,
        if (needsLocalMatch) 'needsLocalMatch': needsLocalMatch,
      };

  factory ParsedVibe.fromJson(Map<String, dynamic> json) => ParsedVibe(
        encoding: json['encoding'] as String?,
        strength: (json['strength'] as num?)?.toDouble() ?? 0.6,
        informationExtracted: (json['informationExtracted'] as num?)?.toDouble(),
        needsLocalMatch: json['needsLocalMatch'] as bool? ?? false,
      );

  @override
  List<Object?> get props => [
        encoding,
        strength,
        informationExtracted,
        needsLocalMatch,
      ];
}

/// 图片解析结果
class ImageTagResult extends Equatable {
  final TagSource source;
  final List<TagEntry> general;
  final List<TagEntry> character;
  final String? rawPrompt;
  final String? negativePrompt;
  final List<TagEntry> negativeEntries;
  final List<CharacterSpec>? characters;
  final List<String> vibeEncodings;
  final List<ParsedVibe> vibes;
  final List<ParsedLora> loras;
  final String? modelName;
  final bool? useCoords;
  final bool? varietyPlus;
  final bool? transparentBackground;
  final bool? straightAlpha;
  final String? rawMetadata;
  final Map<String, dynamic>? metadata;

  const ImageTagResult({
    required this.source,
    this.general = const [],
    this.character = const [],
    this.rawPrompt,
    this.negativePrompt,
    this.negativeEntries = const [],
    this.characters,
    this.vibeEncodings = const [],
    this.vibes = const [],
    this.loras = const [],
    this.modelName,
    this.useCoords,
    this.varietyPlus,
    this.transparentBackground,
    this.straightAlpha,
    this.rawMetadata,
    this.metadata,
  });

  /// 用于直接展示 / 复制 / 导入的完整正向提示词。
  String get displayPrompt {
    final direct = rawPrompt?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    return general.map((e) => e.tag).join(', ');
  }

  /// 用于直接展示 / 复制 / 导入的完整负向提示词。
  String get displayNegativePrompt {
    final direct = negativePrompt?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    return negativeEntries.map((e) => e.tag).join(', ');
  }

  /// 将选中标签拼接为逗号分隔字符串（兼容既有调用方）
  String get selectedGeneralTags =>
      general.where((e) => e.selected).map((e) => e.tag).join(', ');

  String get selectedCharacterTags =>
      character.where((e) => e.selected).map((e) => e.tag).join(', ');

  String get selectedNegativeTags =>
      negativeEntries.where((e) => e.selected).map((e) => e.tag).join(', ');

  ImageTagResult copyWithTagSelections({
    List<TagEntry>? general,
    List<TagEntry>? character,
    List<TagEntry>? negativeEntries,
  }) =>
      ImageTagResult(
        source: source,
        general: general ?? this.general,
        character: character ?? this.character,
        rawPrompt: rawPrompt,
        negativePrompt: negativePrompt,
        negativeEntries: negativeEntries ?? this.negativeEntries,
        characters: characters,
        vibeEncodings: vibeEncodings,
        vibes: vibes,
        loras: loras,
        modelName: modelName,
        useCoords: useCoords,
        varietyPlus: varietyPlus,
        transparentBackground: transparentBackground,
        straightAlpha: straightAlpha,
        rawMetadata: rawMetadata,
        metadata: metadata,
      );

  /// JSON 序列化（用于缓存）
  Map<String, dynamic> toJson() => {
        'source': source.index,
        'general': general.map((e) => e.toJson()).toList(),
        'character': character.map((e) => e.toJson()).toList(),
        if (rawPrompt != null) 'rawPrompt': rawPrompt,
        'negativePrompt': negativePrompt,
        'negativeEntries': negativeEntries.map((e) => e.toJson()).toList(),
        'characters': characters?.map((e) => e.toJson()).toList(),
        'vibeEncodings': vibeEncodings,
        if (vibes.isNotEmpty) 'vibes': vibes.map((e) => e.toJson()).toList(),
        if (loras.isNotEmpty) 'loras': loras.map((e) => e.toJson()).toList(),
        if (modelName != null) 'modelName': modelName,
        if (useCoords != null) 'useCoords': useCoords,
        if (varietyPlus != null) 'varietyPlus': varietyPlus,
        if (transparentBackground != null)
          'transparentBackground': transparentBackground,
        if (straightAlpha != null) 'straightAlpha': straightAlpha,
        if (rawMetadata != null) 'rawMetadata': rawMetadata,
        'metadata': metadata,
      };

  factory ImageTagResult.fromJson(Map<String, dynamic> json) {
    List<TagEntry> parseList(List<dynamic>? list) =>
        list
            ?.map((e) => TagEntryJson.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    final rawSourceIndex = json['source'] as int? ?? 0;
    final source =
        rawSourceIndex >= 0 && rawSourceIndex < TagSource.values.length
            ? TagSource.values[rawSourceIndex]
            : TagSource.naiMetadata;

    return ImageTagResult(
      source: source,
      general: parseList(json['general'] as List<dynamic>?),
      character: parseList(json['character'] as List<dynamic>?),
      rawPrompt: json['rawPrompt'] as String?,
      negativePrompt: json['negativePrompt'] as String?,
      negativeEntries: parseList(json['negativeEntries'] as List<dynamic>?),
      characters: (json['characters'] as List<dynamic>?)
          ?.map((e) => CharacterSpec.fromJson(e as Map<String, dynamic>))
          .toList(),
      vibeEncodings: (json['vibeEncodings'] as List<dynamic>?)
              ?.whereType<String>()
              .toList() ??
          const [],
      vibes: (json['vibes'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(ParsedVibe.fromJson)
              .toList() ??
          const [],
      loras: (json['loras'] as List<dynamic>?)
              ?.whereType<Map<String, dynamic>>()
              .map(ParsedLora.fromJson)
              .toList() ??
          const [],
      modelName: json['modelName'] as String?,
      useCoords: json['useCoords'] as bool?,
      varietyPlus: json['varietyPlus'] as bool?,
      transparentBackground: json['transparentBackground'] as bool?,
      straightAlpha: json['straightAlpha'] as bool?,
      rawMetadata: json['rawMetadata'] as String?,
      metadata: json['metadata'] as Map<String, dynamic>?,
    );
  }

  @override
  List<Object?> get props => [
        source,
        general,
        character,
        rawPrompt,
        negativePrompt,
        negativeEntries,
        characters,
        vibeEncodings,
        vibes,
        loras,
        modelName,
        useCoords,
        varietyPlus,
        transparentBackground,
        straightAlpha,
        rawMetadata,
        metadata,
      ];
}

extension TagEntryJson on TagEntry {
  Map<String, dynamic> toJson() => {
        'tag': tag,
        'confidence': confidence,
        'selected': selected,
      };

  static TagEntry fromJson(Map<String, dynamic> json) => TagEntry(
        tag: json['tag'] as String,
        confidence: (json['confidence'] as num?)?.toDouble() ?? 1.0,
        selected: json['selected'] as bool? ?? true,
      );
}
