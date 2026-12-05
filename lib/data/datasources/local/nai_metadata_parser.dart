import 'dart:typed_data';

import 'package:nai_huishi/data/datasources/local/image_metadata_parser.dart';
import 'package:nai_huishi/domain/entities/image_tag_result.dart';

/// 从 NovelAI 生成的图片中提取元数据（PNG `tEXt`/`iTXt`/`zTXt`、WebP/JPEG EXIF 与 Stealth LSB）。
///
/// 内部委托给 [ImageMetadataParser]，并在后台 Isolate 执行文件读取与隐写解码，
/// 严格校验 NAI 字段，避免把非 NAI（如 ComfyUI / SD / 普通图片）误解析为乱码。
class NaiMetadataParser {
  /// 解析图片文件，提取 NAI 元数据。返回 null 表示该图片不含 NovelAI 元数据。
  static Future<ImageTagResult?> parse(String imagePath) =>
      ImageMetadataParser.parseNai(imagePath);

  /// 从图片字节中提取 NAI 元数据。
  static ImageTagResult? parseBytes(
    Uint8List bytes, {
    bool allowStealth = true,
  }) =>
      ImageMetadataParser.parseNaiBytes(bytes, allowStealth: allowStealth);
}
