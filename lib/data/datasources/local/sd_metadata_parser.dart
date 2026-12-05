import 'dart:typed_data';

import 'package:nai_huishi/data/datasources/local/image_metadata_parser.dart';
import 'package:nai_huishi/domain/entities/image_tag_result.dart';

/// 从 SD WebUI / Forge / ComfyUI / SwarmUI 图片中提取生成参数（PNG / JPEG / WebP）。
///
/// 内部委托给 [ImageMetadataParser]，支持智能 UTF-8 / UTF-16BE / UTF-16LE 解码与
/// ComfyUI 节点图遍历，避免非 NAI 图片解析出现乱码。
class SdMetadataParser {
  static Future<ImageTagResult?> parse(String path) =>
      ImageMetadataParser.parseSd(path);

  static ImageTagResult? parseBytes(Uint8List bytes) =>
      ImageMetadataParser.parseSdBytes(bytes);

  static ImageTagResult? parseParameters(String raw) =>
      ImageMetadataParser.parseSdParameters(raw);
}
