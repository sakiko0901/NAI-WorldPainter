import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:image/image.dart' as img;
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/domain/entities/image_tag_result.dart';

/// 统一图片元数据解析器（移植并加固自 Plana-App v1.2.5）。
///
/// 支持容器与通道：
/// 1. PNG `tEXt` / `iTXt`（含压缩）/ `zTXt` / `eXIf` 块（宽容扫描，忽略 IEND 后尾随字节）
/// 2. WebP RIFF `EXIF` / `PLTX` 块
/// 3. JPEG `APP1` (`Exif\0\0`) 与 `COM` (`0xFFFE`) 段
/// 4. NovelAI / WebUI Stealth LSB 隐写（alpha 与 RGB 列优先，gzip 与 raw zlib）
///
/// 支持元数据格式（自动识别）：
/// - ComfyUI API 节点图（支持 `parameters` 双写时的 LoRA 真名与哈希合并）
/// - NovelAI V3 / V4 / V4.5 / V5（含模型指纹表、多角色坐标匹配负向、Vibe 强度/提取度、Variety+、透明背景）
/// - Stable Diffusion WebUI / Forge / A1111（含多行/单行 `Steps:`、LoRA 与 `Lora hashes`）
/// - SwarmUI (`sui_image_params`) JSON
class ImageMetadataParser {
  ImageMetadataParser._();

  static const int _maxStealthPixels = 16 * 1024 * 1024;
  static const int _maxDecompressedBytes = 16 * 1024 * 1024;

  static const List<int> _pngSignature = [
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ];

  static const List<String> _v5FullHashes = ['657484a5', '0adf9ab7'];
  static const List<String> _v5MediumHashes = ['93f4bd30', '70ab5786'];

  /// NAI 模型指纹 → 可读模型名（移植自 Plana-App v1.2.5 / NAI 官方前端）。
  static const Map<String, String> _naiModelNameMap = {
    'NovelAI Diffusion V4.5 4BDE2A90': 'NovelAI V4.5 Full',
    'NovelAI Diffusion V4.5 1229B44F': 'NovelAI V4.5 Full Inpaint',
    'NovelAI Diffusion V4.5 B9F340FD': 'NovelAI V4.5 Full',
    'NovelAI Diffusion V4.5 F3D95188': 'NovelAI V4.5 Full',
    'NovelAI Diffusion V4.5 C02D4F98': 'NovelAI V4.5 Curated',
    'NovelAI Diffusion V4.5 5BB76870': 'NovelAI V4.5 Curated Inpaint',
    'NovelAI Diffusion V4.5 5AB81C7C': 'NovelAI V4.5 Curated',
    'NovelAI Diffusion V4.5 B5A2A797': 'NovelAI V4.5 Curated',
    'NovelAI Diffusion V4 44FD40FE': 'NovelAI V4 Full',
    'NovelAI Diffusion V4 37442FCA': 'NovelAI V4 Full',
    'NovelAI Diffusion V4 4F49EC75': 'NovelAI V4 Full',
    'NovelAI Diffusion V4 CA4B7203': 'NovelAI V4 Full',
    'NovelAI Diffusion V4 79F47848': 'NovelAI V4 Full',
    'NovelAI Diffusion V4 F6302A9D': 'NovelAI V4 Full',
    'NovelAI Diffusion V4 C5E578FD': 'NovelAI V4 Curated',
    'NovelAI Diffusion V4 7ABFFA2A': 'NovelAI V4 Curated',
    'NovelAI Diffusion V4 C1CCBA86': 'NovelAI V4 Curated',
    'NovelAI Diffusion V4 770A9E12': 'NovelAI V4 Curated',
    'NovelAI Diffusion V4 5AB81C7C': 'NovelAI V4.5 Curated',
    'NovelAI Diffusion V4 B5A2A797': 'NovelAI V4.5 Curated',
    'NovelAI Diffusion V3 F4D50568': 'NovelAI V3',
    'Stable Diffusion XL 4BE8C60C': 'NovelAI V3 Furry',
    'Stable Diffusion XL C8704949': 'NovelAI V3 Furry',
    'Stable Diffusion XL 37C2B166': 'NovelAI V3 Furry',
    'Stable Diffusion XL F306816B': 'NovelAI V3 Furry',
    'Stable Diffusion XL 9CC2F394': 'NovelAI V3 Furry',
  };

  static const Set<String> _naiCommentMarkers = {
    'prompt',
    'uc',
    'v4_prompt',
    'v4_negative_prompt',
    'noise_schedule',
    'cfg_rescale',
    'sm',
    'sm_dyn',
    'reference_image_multiple',
    'skip_cfg_above_sigma',
    'request_type',
  };

  static final RegExp _infraLoraRe = RegExp(
    r'^(krea2_style_reference|krea2_turbo_lora|anima-turbo-lora)',
    caseSensitive: false,
  );

  /// 后台 isolate 读取文件并自动识别任意支持的原图元数据。
  static Future<ImageTagResult?> parse(
    String imagePath, {
    bool allowStealth = true,
  }) =>
      compute(_parseFileInIsolate, (path: imagePath, allowStealth: allowStealth));

  /// 后台 isolate 读取文件并仅解析 NovelAI 元数据。
  static Future<ImageTagResult?> parseNai(
    String imagePath, {
    bool allowStealth = true,
  }) =>
      compute(
        _parseNaiFileInIsolate,
        (path: imagePath, allowStealth: allowStealth),
      );

  /// 后台 isolate 读取文件并解析非 NAI（SD WebUI / ComfyUI / SwarmUI）元数据。
  static Future<ImageTagResult?> parseSd(String imagePath) =>
      compute(_parseSdFileInIsolate, imagePath);

  /// 从字节自动识别并解析元数据（ComfyUI / NovelAI / SD WebUI / SwarmUI）。
  static ImageTagResult? parseBytes(
    Uint8List bytes, {
    bool allowStealth = true,
  }) {
    if (bytes.length < 8) return null;
    try {
      final chunks = _extractContainerText(bytes);

      // 1. ComfyUI（优先检查 prompt JSON 图，与 Plana-App 顺序一致）
      if (chunks.prompt != null) {
        final comfy = _parseComfy(chunks.prompt!, chunks.workflow);
        if (comfy != null) {
          return _mergeComfyWithParameters(comfy, chunks.parameters);
        }
      }

      // 2. NovelAI（文本块 / WebP EXIF JSON）
      final naiFromChunks = _tryParseNaiFromChunks(chunks);
      if (naiFromChunks != null) return naiFromChunks;

      // 3. SD WebUI / SwarmUI（PNG/WebP `parameters` 块）
      if (chunks.parameters != null) {
        final fromParams = _parseFreeTextPayload(chunks.parameters!);
        if (fromParams != null) return fromParams;
      }

      // 4. EXIF UserComment / ImageDescription / XPComment / JPEG COM
      final exifPayloads = _extractExifAndCommentPayloads(bytes, chunks.exifBytes);
      for (final payload in exifPayloads) {
        final parsed = _parseFreeTextPayload(payload);
        if (parsed != null) return parsed;
      }

      // 5. Fallback：Stealth LSB（alpha / RGB）
      if (allowStealth) {
        final stealth = _extractStealthPayload(bytes);
        if (stealth != null) {
          final parsed = _parseStealthJson(stealth);
          if (parsed != null) return parsed;
        }
      }
    } catch (_) {}
    return null;
  }

  /// 仅解析 NovelAI 元数据（严格校验，不把 ComfyUI/SD 或普通图片误判为乱码 NAI）。
  static ImageTagResult? parseNaiBytes(
    Uint8List bytes, {
    bool allowStealth = true,
  }) {
    if (bytes.length < 8) return null;
    try {
      final chunks = _extractContainerText(bytes);
      final naiFromChunks = _tryParseNaiFromChunks(chunks);
      if (naiFromChunks != null) return naiFromChunks;

      final exifPayloads = _extractExifAndCommentPayloads(bytes, chunks.exifBytes);
      for (final payload in exifPayloads) {
        final parsed = _tryParseNaiJsonText(payload);
        if (parsed != null) return parsed;
      }

      if (allowStealth) {
        final stealth = _extractStealthPayload(bytes);
        if (stealth != null) {
          final parsed = _parseNaiData(stealth);
          if (parsed != null) return parsed;
        }
      }
    } catch (_) {}
    return null;
  }

  /// 解析 SD WebUI / ComfyUI / SwarmUI 元数据（供 `SdMetadataParser` 兼容调用）。
  static ImageTagResult? parseSdBytes(Uint8List bytes) {
    if (bytes.length < 8) return null;
    try {
      final chunks = _extractContainerText(bytes);
      if (chunks.prompt != null) {
        final comfy = _parseComfy(chunks.prompt!, chunks.workflow);
        if (comfy != null) {
          return _mergeComfyWithParameters(comfy, chunks.parameters);
        }
      }
      if (chunks.parameters != null) {
        final fromParams = _parseFreeTextPayload(
          chunks.parameters!,
          allowNai: false,
        );
        if (fromParams != null) return fromParams;
      }
      final exifPayloads = _extractExifAndCommentPayloads(bytes, chunks.exifBytes);
      for (final payload in exifPayloads) {
        final parsed = _parseFreeTextPayload(payload, allowNai: false);
        if (parsed != null) return parsed;
      }
    } catch (_) {}
    return null;
  }

  /// 判断 NAI Source 是否属于 V5 Full。
  static bool naiSourceIsV5Full(String source) {
    final s = source.toLowerCase();
    if (s.contains('curated')) return false;
    if (s.contains('full')) return true;
    return _v5FullHashes.any(s.contains) || naiSourceIsV5Medium(source);
  }

  /// 判断 NAI Source 是否属于 V5 Full Medium。
  static bool naiSourceIsV5Medium(String source) {
    final s = source.toLowerCase();
    return s.contains('medium') || _v5MediumHashes.any(s.contains);
  }

  // ============ 文本块与容器扫描 ============

  static bool _isPng(Uint8List b) {
    if (b.length < 8) return false;
    for (var i = 0; i < 8; i++) {
      if (b[i] != _pngSignature[i]) return false;
    }
    return true;
  }

  static bool _isJpeg(Uint8List b) =>
      b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;

  static bool _isWebp(Uint8List b) =>
      b.length >= 12 &&
      b[0] == 0x52 &&
      b[1] == 0x49 &&
      b[2] == 0x46 &&
      b[3] == 0x46 &&
      b[8] == 0x57 &&
      b[9] == 0x45 &&
      b[10] == 0x42 &&
      b[11] == 0x50;

  static _ExtractedTextChunks _extractContainerText(Uint8List bytes) {
    if (_isPng(bytes)) return _extractPngTextChunks(bytes);
    if (_isWebp(bytes)) return _extractWebpTextChunks(bytes);
    return _ExtractedTextChunks();
  }

  /// 宽容扫描 PNG 的 `tEXt` / `iTXt` / `zTXt` / `eXIf` 块。
  /// 优先按严格 UTF-8 解码，非法 UTF-8 再回退 Latin-1，避免第三方工具把中文 UTF-8
  /// 写进 `tEXt` 块时出现乱码。
  static _ExtractedTextChunks _extractPngTextChunks(Uint8List bytes) {
    final result = _ExtractedTextChunks();
    final bd = ByteData.sublistView(bytes);
    var offset = 8;
    while (offset + 8 <= bytes.length) {
      final length = bd.getUint32(offset, Endian.big);
      final type = String.fromCharCodes(bytes, offset + 4, offset + 8);
      final dataStart = offset + 8;
      final dataEnd = dataStart + length;
      if (length > 0x7fffffff || dataEnd > bytes.length) break;

      if (type == 'tEXt') {
        final data = Uint8List.sublistView(bytes, dataStart, dataEnd);
        final nullIdx = data.indexOf(0);
        if (nullIdx > 0 && nullIdx < data.length) {
          final key = latin1.decode(Uint8List.sublistView(data, 0, nullIdx));
          final val = _decodeTextBytes(Uint8List.sublistView(data, nullIdx + 1));
          result.put(key, val);
        }
      } else if (type == 'zTXt') {
        final data = Uint8List.sublistView(bytes, dataStart, dataEnd);
        final nullIdx = data.indexOf(0);
        if (nullIdx > 0 && nullIdx + 2 <= data.length && data[nullIdx + 1] == 0) {
          final key = latin1.decode(Uint8List.sublistView(data, 0, nullIdx));
          final inflated = _inflateSafe(
            Uint8List.sublistView(data, nullIdx + 2),
            gzipEncoded: false,
          );
          if (inflated != null) {
            result.put(key, _decodeTextBytes(inflated));
          }
        }
      } else if (type == 'iTXt') {
        final data = Uint8List.sublistView(bytes, dataStart, dataEnd);
        final parsed = _parseITxtChunk(data);
        if (parsed != null) {
          result.put(parsed.$1, parsed.$2);
        }
      } else if (type == 'eXIf') {
        result.exifBytes ??= Uint8List.sublistView(bytes, dataStart, dataEnd);
      } else if (type == 'IEND') {
        break;
      }

      offset = dataEnd + 4; // 跳过 4 字节 CRC
    }
    return result;
  }

  static (String, String)? _parseITxtChunk(Uint8List data) {
    final keyEnd = data.indexOf(0);
    if (keyEnd <= 0 || keyEnd + 2 >= data.length) return null;
    final key = latin1.decode(Uint8List.sublistView(data, 0, keyEnd));
    final compressed = data[keyEnd + 1] != 0;
    final method = data[keyEnd + 2];
    if (compressed && method != 0) return null;
    final langEnd = data.indexOf(0, keyEnd + 3);
    if (langEnd < 0) return null;
    final translatedEnd = data.indexOf(0, langEnd + 1);
    if (translatedEnd < 0) return null;
    final payload = Uint8List.sublistView(data, translatedEnd + 1);
    final raw =
        compressed ? _inflateSafe(payload, gzipEncoded: false) : payload;
    if (raw == null) return null;
    return (key, _decodeTextBytes(raw));
  }

  /// 扫描 WebP RIFF 块：读取 `PLTX` 自定义文本块与 `EXIF` 块（如含 NAI 6 块 JSON）。
  static _ExtractedTextChunks _extractWebpTextChunks(Uint8List bytes) {
    final result = _ExtractedTextChunks();
    final bd = ByteData.sublistView(bytes);
    var pos = 12;
    while (pos + 8 <= bytes.length) {
      final id = String.fromCharCodes(bytes, pos, pos + 4);
      final size = bd.getUint32(pos + 4, Endian.little);
      final start = pos + 8;
      final avail = bytes.length - start;
      final len = size < avail ? size : avail;
      if (len < 0) break;

      if (id == 'PLTX' && len > 0) {
        final body = Uint8List.sublistView(bytes, start, start + len);
        final z = body.indexOf(0);
        if (z > 0) {
          final key = latin1.decode(Uint8List.sublistView(body, 0, z));
          final val = _decodeTextBytes(Uint8List.sublistView(body, z + 1));
          result.put(key, val);
        }
      } else if (id == 'EXIF' && len > 0) {
        result.exifBytes ??= Uint8List.sublistView(bytes, start, start + len);
      }
      pos = start + size + (size.isOdd ? 1 : 0);
    }

    // 若 WebP EXIF UserComment 内嵌了 NAI 的 6 块 JSON（或键值表），展开到 chunks
    if (result.exifBytes != null) {
      final payloads = _readTiffMetadataTexts(result.exifBytes!);
      for (final text in payloads) {
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              final k = entry.key.toString();
              final v = entry.value is String
                  ? entry.value as String
                  : jsonEncode(entry.value);
              result.putIfAbsent(k, v);
            }
          }
        } catch (_) {}
      }
    }
    return result;
  }

  // ============ EXIF (JPEG / WebP / PNG eXIf) 与 JPEG COM ============

  static List<String> _extractExifAndCommentPayloads(
    Uint8List bytes,
    Uint8List? pngOrWebpExif,
  ) {
    final payloads = <String>[];
    if (pngOrWebpExif != null) {
      payloads.addAll(_readTiffMetadataTexts(pngOrWebpExif));
    }
    if (_isJpeg(bytes)) {
      var offset = 2;
      while (offset + 4 <= bytes.length) {
        if (bytes[offset] != 0xFF) break;
        while (offset < bytes.length && bytes[offset] == 0xFF) {
          offset++;
        }
        if (offset >= bytes.length) break;
        final marker = bytes[offset];
        offset++;
        // SOS (0xDA) / EOI (0xD9) 后是压缩图像流，不再包含头部段
        if (marker == 0xDA || marker == 0xD9) break;
        // RST0..RST7 / TEM 无长度字段
        if ((marker >= 0xD0 && marker <= 0xD7) || marker == 0x01) continue;
        if (offset + 2 > bytes.length) break;
        final segLen = (bytes[offset] << 8) | bytes[offset + 1];
        if (segLen < 2 || offset + segLen > bytes.length) break;
        final dataStart = offset + 2;
        final dataEnd = offset + segLen;

        if (marker == 0xE1 && dataEnd - dataStart >= 6) {
          // 遍历全部 APP1 段，跳过 XMP 等非 Exif 段，避免提前 break 漏读 Exif
          if (bytes[dataStart] == 0x45 &&
              bytes[dataStart + 1] == 0x78 &&
              bytes[dataStart + 2] == 0x69 &&
              bytes[dataStart + 3] == 0x66 &&
              bytes[dataStart + 4] == 0x00 &&
              bytes[dataStart + 5] == 0x00) {
            final tiffBytes = Uint8List.sublistView(bytes, dataStart + 6, dataEnd);
            payloads.addAll(_readTiffMetadataTexts(tiffBytes));
          }
        } else if (marker == 0xFE && dataEnd > dataStart) {
          // JPEG COM 注释段
          final comment =
              _decodeTextBytes(Uint8List.sublistView(bytes, dataStart, dataEnd))
                  .trim();
          if (comment.isNotEmpty) payloads.add(comment);
        }

        offset = dataEnd;
      }
    }
    return payloads;
  }

  /// 从 TIFF/EXIF 字节流读取 `UserComment(0x9286)`、`ImageDescription(0x010E)` 与 `XPComment(0x9C9C)`。
  static List<String> _readTiffMetadataTexts(Uint8List raw) {
    final results = <String>[];
    var tiffStart = 0;
    if (raw.length >= 6 &&
        raw[0] == 0x45 &&
        raw[1] == 0x78 &&
        raw[2] == 0x69 &&
        raw[3] == 0x66 &&
        raw[4] == 0x00 &&
        raw[5] == 0x00) {
      tiffStart = 6;
    }
    final tiff = Uint8List.sublistView(raw, tiffStart);
    if (tiff.length < 8) return results;

    final bool little;
    if (tiff[0] == 0x49 && tiff[1] == 0x49) {
      little = true;
    } else if (tiff[0] == 0x4D && tiff[1] == 0x4D) {
      little = false;
    } else {
      return results;
    }

    int u16(int off) {
      if (off < 0 || off + 2 > tiff.length) return -1;
      return little
          ? tiff[off] | (tiff[off + 1] << 8)
          : (tiff[off] << 8) | tiff[off + 1];
    }

    int u32(int off) {
      if (off < 0 || off + 4 > tiff.length) return -1;
      return little
          ? tiff[off] |
              (tiff[off + 1] << 8) |
              (tiff[off + 2] << 16) |
              (tiff[off + 3] << 24)
          : (tiff[off] << 24) |
              (tiff[off + 1] << 16) |
              (tiff[off + 2] << 8) |
              tiff[off + 3];
    }

    Uint8List? readEntryBytes(int entryOffset) {
      final type = u16(entryOffset + 2);
      final count = u32(entryOffset + 4);
      if (type < 0 || count <= 0) return null;
      final unitSize = switch (type) {
        1 || 2 || 6 || 7 => 1,
        3 || 8 => 2,
        4 || 9 || 11 => 4,
        5 || 10 || 12 => 8,
        _ => 1,
      };
      final byteLen = count * unitSize;
      if (byteLen <= 0 || byteLen > tiff.length) return null;
      final dataOffset = byteLen <= 4 ? entryOffset + 8 : u32(entryOffset + 8);
      if (dataOffset < 0 || dataOffset + byteLen > tiff.length) return null;
      return Uint8List.sublistView(tiff, dataOffset, dataOffset + byteLen);
    }

    void scanIfd(int ifdOffset, {bool followExifPointer = false}) {
      if (ifdOffset < 0 || ifdOffset + 2 > tiff.length) return;
      final count = u16(ifdOffset);
      if (count <= 0 || count > 512) return;
      var exifIfdOffset = -1;
      for (var i = 0; i < count; i++) {
        final entry = ifdOffset + 2 + i * 12;
        if (entry + 12 > tiff.length) break;
        final tag = u16(entry);
        if (tag == 0x8769 && followExifPointer) {
          exifIfdOffset = u32(entry + 8);
        } else if (tag == 0x9286) {
          final data = readEntryBytes(entry);
          if (data != null) {
            final text = decodeExifUserComment(data, tiffLittleEndian: little);
            if (text.isNotEmpty) results.add(text);
          }
        } else if (tag == 0x010E) {
          final data = readEntryBytes(entry);
          if (data != null) {
            final text = _decodeTextBytes(data)
                .replaceAll('\x00', '')
                .trim();
            if (text.isNotEmpty) results.add(text);
          }
        } else if (tag == 0x9C9C) {
          // Windows XPComment：始终为 UTF-16LE
          final data = readEntryBytes(entry);
          if (data != null && data.length >= 2) {
            final text = _decodeUtf16(data, littleEndian: true)
                .replaceAll('\x00', '')
                .trim();
            if (text.isNotEmpty) results.add(text);
          }
        }
      }
      if (followExifPointer && exifIfdOffset > 0 && exifIfdOffset != ifdOffset) {
        scanIfd(exifIfdOffset);
      }
    }

    final ifd0 = u32(4);
    scanIfd(ifd0, followExifPointer: true);
    return results;
  }

  /// 智能解码 EXIF `UserComment`（tag `0x9286`），彻底解决非 NAI 图片中
  /// UTF-16BE / UTF-16LE 无 BOM、中文开头或错误编码头导致的乱码问题。
  static String decodeExifUserComment(
    Uint8List bytes, {
    bool tiffLittleEndian = false,
  }) {
    if (bytes.isEmpty) return '';

    Uint8List payload = bytes;
    var isUnicodeHeader = false;
    var isUndefinedHeader = false;
    if (bytes.length >= 8) {
      final header = latin1.decode(Uint8List.sublistView(bytes, 0, 8));
      if (header == 'UNICODE\x00') {
        isUnicodeHeader = true;
        payload = Uint8List.sublistView(bytes, 8);
      } else if (header == 'ASCII\x00\x00\x00' ||
          header == 'JIS\x00\x00\x00\x00\x00') {
        payload = Uint8List.sublistView(bytes, 8);
      } else if (bytes.sublist(0, 8).every((b) => b == 0)) {
        isUndefinedHeader = true;
        payload = Uint8List.sublistView(bytes, 8);
      }
    }

    if (payload.isEmpty) return '';

    // 显式 BOM 检查
    if (payload.length >= 2) {
      if (payload[0] == 0xFE && payload[1] == 0xFF) {
        return _cleanText(
          _decodeUtf16(Uint8List.sublistView(payload, 2), littleEndian: false),
        );
      }
      if (payload[0] == 0xFF && payload[1] == 0xFE) {
        return _cleanText(
          _decodeUtf16(Uint8List.sublistView(payload, 2), littleEndian: true),
        );
      }
      if (payload.length >= 3 &&
          payload[0] == 0xEF &&
          payload[1] == 0xBB &&
          payload[2] == 0xBF) {
        return _cleanText(
          utf8.decode(Uint8List.sublistView(payload, 3), allowMalformed: true),
        );
      }
    }

    final looksUtf16 = _looksLikeUtf16(payload);
    if (isUnicodeHeader || (isUndefinedHeader && looksUtf16) || looksUtf16) {
      final be = _cleanText(_decodeUtf16(payload, littleEndian: false));
      final le = _cleanText(_decodeUtf16(payload, littleEndian: true));
      final beScore = _textPlausibilityScore(be);
      final leScore = _textPlausibilityScore(le);

      // 少数第三方工具会在 UNICODE\0 后直接写 UTF-8 字节
      String? utf8Candidate;
      var utf8Score = -1e9;
      if (!looksUtf16) {
        try {
          utf8Candidate = _cleanText(utf8.decode(payload, allowMalformed: false));
          utf8Score = _textPlausibilityScore(utf8Candidate);
        } catch (_) {}
      }

      if (utf8Candidate != null &&
          utf8Score > beScore &&
          utf8Score > leScore) {
        return utf8Candidate;
      }
      if (beScore > leScore) return be;
      if (leScore > beScore) return le;
      return tiffLittleEndian ? le : be;
    }

    return _cleanText(_decodeTextBytes(payload));
  }

  static bool _looksLikeUtf16(Uint8List bytes) {
    if (bytes.length < 4 || bytes.length.isOdd) return false;
    var evenZeros = 0;
    var oddZeros = 0;
    final sample = bytes.length > 512 ? 512 : bytes.length;
    for (var i = 0; i + 1 < sample; i += 2) {
      if (bytes[i] == 0 && bytes[i + 1] != 0) evenZeros++;
      if (bytes[i + 1] == 0 && bytes[i] != 0) oddZeros++;
    }
    final pairs = sample ~/ 2;
    return pairs > 0 && (evenZeros / pairs > 0.25 || oddZeros / pairs > 0.25);
  }

  static String _decodeUtf16(Uint8List bytes, {required bool littleEndian}) {
    final count = bytes.length ~/ 2;
    final units = Uint16List(count);
    for (var i = 0; i < count; i++) {
      final b0 = bytes[i * 2];
      final b1 = bytes[i * 2 + 1];
      units[i] = littleEndian ? (b0 | (b1 << 8)) : ((b0 << 8) | b1);
    }
    return String.fromCharCodes(units);
  }

  /// 对 UTF-16BE / UTF-16LE / UTF-8 候选解码结果打分：
  /// 元数据关键字命中 > 可打印 ASCII / 常见 CJK / 常见标点 > 惩罚控制字符、私用区、罕见字节交换码位。
  static double _textPlausibilityScore(String s) {
    if (s.isEmpty) return -1e6;
    var score = 0.0;
    if (s.contains('Steps:')) score += 500;
    if (s.contains('Negative prompt:')) score += 400;
    if (s.contains('Sampler:')) score += 300;
    if (s.contains('CFG scale:')) score += 300;
    if (s.contains('"prompt"') || s.contains('"Comment"')) score += 400;
    if (s.contains('sui_image_params')) score += 400;
    if (s.contains(', ')) score += 80;

    final sampleLen = s.length > 400 ? 400 : s.length;
    for (var i = 0; i < sampleLen; i++) {
      final c = s.codeUnitAt(i);
      if (c == 0x0A || c == 0x0D || c == 0x09 || (c >= 0x20 && c <= 0x7E)) {
        score += 3.0;
      } else if ((c >= 0x4E00 && c <= 0x9FFF) || // CJK 常用汉字
          (c >= 0x3000 && c <= 0x30FF) || // CJK 标点与假名
          (c >= 0xFF00 && c <= 0xFFEF)) {
        score += 1.5;
      } else if (c == 0xFFFD || c < 0x20 || (c >= 0x7F && c <= 0x9F)) {
        score -= 12.0;
      } else if (c >= 0xD800 && c <= 0xDFFF) {
        // 未配对代理或随机代理
        score -= 8.0;
      } else if (c >= 0xE000 && c <= 0xF8FF) {
        // Private Use Area（UTF-16 字节序反了极常落入此区间）
        score -= 10.0;
      } else if ((c & 0x00FF) == 0 && (c >> 8) >= 0x20 && (c >> 8) <= 0x7E) {
        // 典型 ASCII 字节序翻转特征：如 'S'(0x0053) 被误读为 0x5300
        score -= 15.0;
      } else {
        score -= 1.5;
      }
    }
    return score;
  }

  static String _decodeTextBytes(Uint8List bytes) {
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }

  static String _cleanText(String text) =>
      text.replaceAll('\x00', '').replaceAll('\r\n', '\n').trim();

  static Uint8List? _inflateSafe(
    Uint8List compressed, {
    required bool gzipEncoded,
  }) {
    try {
      final sink = _CappedSink(_maxDecompressedBytes);
      final decoder = (gzipEncoded ? gzip.decoder : zlib.decoder)
          .startChunkedConversion(sink);
      decoder.add(compressed);
      decoder.close();
      return sink.takeBytes();
    } catch (_) {
      if (gzipEncoded) {
        try {
          final decoded = const ZLibDecoder().decodeBytes(compressed, raw: true);
          if (decoded.length <= _maxDecompressedBytes) {
            return Uint8List.fromList(decoded);
          }
        } catch (_) {}
      }
      return null;
    }
  }

  // ============ 文本载荷分发 ============

  static ImageTagResult? _parseFreeTextPayload(
    String raw, {
    bool allowNai = true,
  }) {
    final text = _cleanText(raw);
    if (text.isEmpty) return null;

    if (text.startsWith('{')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) {
          // 1. SwarmUI (`sui_image_params`)
          final swarm = _tryParseSwarmUi(decoded, rawText: text);
          if (swarm != null) return swarm;

          // 2. ComfyUI API graph
          if (_looksLikeComfyGraph(decoded)) {
            final comfy = _parseComfyGraph(decoded);
            if (comfy != null) return comfy;
          }

          // 3. NovelAI JSON
          if (allowNai) {
            final nai = _parseNaiData(decoded);
            if (nai != null) return nai;
          }
        }
      } catch (_) {}
    }

    // 4. SD WebUI / Forge / A1111 parameters
    return parseSdParameters(text);
  }

  static ImageTagResult? _tryParseNaiJsonText(String raw) {
    final text = _cleanText(raw);
    if (!text.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        return _parseNaiData(decoded);
      }
    } catch (_) {}
    return null;
  }

  // ============ NovelAI 解析（移植自 Plana-App v1.2.5） ============

  static ImageTagResult? _tryParseNaiFromChunks(_ExtractedTextChunks chunks) {
    final commentStr = chunks.comment;
    final sourceStr = chunks.source;
    final softwareStr = chunks.software;
    final descStr = chunks.description;

    if (commentStr != null) {
      try {
        final decoded = jsonDecode(commentStr);
        if (decoded is Map<String, dynamic>) {
          return _parseNaiData({
            if (sourceStr != null) 'Source': sourceStr,
            if (softwareStr != null) 'Software': softwareStr,
            if (descStr != null) 'Description': descStr,
            if (chunks.title != null) 'Title': chunks.title,
            if (chunks.generationTime != null)
              'Generation time': chunks.generationTime,
            'Comment': decoded,
          });
        }
      } catch (_) {}
    }

    // 兼容仅含 Software=NovelAI + Description 的极简 NAI 图片
    final isNaiSoftware =
        softwareStr != null && softwareStr.toLowerCase().contains('novelai');
    final isNaiSource =
        sourceStr != null && sourceStr.toLowerCase().contains('novelai');
    if ((isNaiSoftware || isNaiSource) &&
        descStr != null &&
        descStr.trim().isNotEmpty) {
      return _parseNaiData({
        if (sourceStr != null) 'Source': sourceStr,
        if (softwareStr != null) 'Software': softwareStr,
        'Description': descStr,
      });
    }
    return null;
  }

  static ImageTagResult? _parseNaiData(Map<String, dynamic> data) {
    try {
      final rawComment = data['Comment'];
      Map<String, dynamic> comment = const {};
      if (rawComment is String && rawComment.trim().startsWith('{')) {
        final decoded = jsonDecode(rawComment);
        if (decoded is Map<String, dynamic>) {
          comment = decoded;
        }
      } else if (rawComment is Map) {
        comment = rawComment.cast<String, dynamic>();
      }

      // 严格校验：防止 ComfyUI 图、普通图片或任意 JSON 被误判为 NovelAI
      final software = (data['Software'] ?? '').toString();
      final rawSource = (data['Source'] ?? '').toString();
      final hasNaiBrand = software.toLowerCase().contains('novelai') ||
          rawSource.toLowerCase().contains('novelai') ||
          _naiModelNameMap.containsKey(rawSource);
      final hasNaiCommentKeys = comment.keys.any(_naiCommentMarkers.contains);
      final hasTopLevelNaiKeys =
          data['v4_prompt'] is Map ||
              (data['prompt'] is String &&
                  (data['uc'] is String ||
                      data['steps'] != null ||
                      data['sampler'] != null));
      if (!hasNaiBrand && !hasNaiCommentKeys && !hasTopLevelNaiKeys) {
        return null;
      }

      final effectiveComment =
          comment.isNotEmpty ? comment : (hasTopLevelNaiKeys ? data : const <String, dynamic>{});

      final prompt = (effectiveComment['prompt'] as String?) ??
          (data['Description'] as String?) ??
          (data['prompt'] as String?) ??
          '';

      // 负向：优先 v4_negative_prompt.caption.base_caption，其次 uc / negative_prompt
      var negative = '';
      final v4Neg = effectiveComment['v4_negative_prompt'];
      if (v4Neg is Map && v4Neg['caption'] is Map) {
        negative = ((v4Neg['caption'] as Map)['base_caption'] ?? '').toString();
      }
      if (negative.isEmpty) {
        negative = (effectiveComment['uc'] as String?) ??
            (effectiveComment['negative_prompt'] as String?) ??
            (data['uc'] as String?) ??
            (data['negative_prompt'] as String?) ??
            '';
      }

      // 角色负向按坐标 + 下标双重索引（Plana-App v1.2.5 逻辑）
      final negByCenter = <String, String>{};
      List<dynamic>? negCharList;
      if (v4Neg is Map && v4Neg['caption'] is Map) {
        final nl = (v4Neg['caption'] as Map)['char_captions'];
        if (nl is List) {
          negCharList = nl;
          for (final c in nl) {
            if (c is! Map) continue;
            final t = (c['char_caption'] ?? '').toString();
            final ctr = c['centers'];
            if (t.isEmpty ||
                ctr is! List ||
                ctr.isEmpty ||
                ctr.first is! Map) {
              continue;
            }
            final x = (ctr.first['x'] as num?)?.toDouble();
            final y = (ctr.first['y'] as num?)?.toDouble();
            if (x != null && y != null) negByCenter['$x,$y'] = t;
          }
        }
      }

      // 角色提示词（V4/V4.5/V5）
      final cps = effectiveComment['characterPrompts'];
      final characters = <CharacterSpec>[];
      final v4Prompt = effectiveComment['v4_prompt'];
      final useCoords = v4Prompt is Map ? v4Prompt['use_coords'] as bool? : null;
      if (v4Prompt is Map && v4Prompt['caption'] is Map) {
        final capt = v4Prompt['caption'] as Map;
        final list = capt['char_captions'];
        if (list is List) {
          for (var i = 0; i < list.length; i++) {
            final c = list[i];
            if (c is! Map) continue;
            double? cx, cy;
            final centers = c['centers'];
            if (centers is List &&
                centers.isNotEmpty &&
                centers.first is Map) {
              cx = (centers.first['x'] as num?)?.toDouble();
              cy = (centers.first['y'] as num?)?.toDouble();
            }
            var uc = (c['char_uc'] ?? '').toString();
            if (uc.isEmpty && cps is List && i < cps.length && cps[i] is Map) {
              uc = ((cps[i] as Map)['uc'] ?? '').toString();
            }
            if (uc.isEmpty && cx != null && cy != null) {
              uc = negByCenter['$cx,$cy'] ?? '';
            }
            if (uc.isEmpty &&
                negCharList != null &&
                negCharList.length == list.length &&
                i < negCharList.length &&
                negCharList[i] is Map) {
              uc = ((negCharList[i] as Map)['char_caption'] ?? '').toString();
            }
            characters.add(CharacterSpec(
              prompt: (c['char_caption'] ?? '').toString(),
              uc: uc.isNotEmpty ? uc : null,
              centerX: cx,
              centerY: cy,
            ));
          }
        }
      }

      // 兼容 V3 messages 角色格式
      if (characters.isEmpty) {
        final messages = (effectiveComment['messages'] ?? data['messages']) as List?;
        if (messages != null) {
          for (final msg in messages) {
            if (msg is! Map<String, dynamic>) continue;
            final role = msg['role'] as String?;
            final content = msg['content'] as String?;
            if (role == 'system' &&
                content != null &&
                content.startsWith('Characters:')) {
              try {
                final charsJson = content.substring('Characters:'.length).trim();
                final charsList = jsonDecode(charsJson) as List<dynamic>;
                for (final c in charsList) {
                  if (c is! Map<String, dynamic>) continue;
                  characters.add(CharacterSpec(
                    prompt: c['prompt'] as String? ?? '',
                    uc: c['uc'] as String?,
                    centerX: c['center'] is Map
                        ? (c['center']['x'] as num?)?.toDouble()
                        : null,
                    centerY: c['center'] is Map
                        ? (c['center']['y'] as num?)?.toDouble()
                        : null,
                  ));
                }
              } catch (_) {}
            }
          }
        }
      }

      // Vibe 编码与强度信息
      final rawVibeData = effectiveComment['reference_image_multiple'] ??
          data['reference_image_multiple'];
      final rawStrengths = effectiveComment['reference_strength_multiple'] ??
          data['reference_strength_multiple'];
      final rawInfoEx =
          effectiveComment['reference_information_extracted_multiple'] ??
              data['reference_information_extracted_multiple'];
      final dataList = rawVibeData is List ? rawVibeData : const <dynamic>[];
      final strList = rawStrengths is List ? rawStrengths : const <dynamic>[];
      final ieList = rawInfoEx is List ? rawInfoEx : const <dynamic>[];
      final vibeCount =
          dataList.length > strList.length ? dataList.length : strList.length;
      final vibes = <ParsedVibe>[];
      final vibeEncodings = <String>[];
      for (var i = 0; i < vibeCount; i++) {
        final d = i < dataList.length ? dataList[i] : null;
        final strength =
            i < strList.length && strList[i] is num ? (strList[i] as num).toDouble() : 0.6;
        final info =
            i < ieList.length && ieList[i] is num ? (ieList[i] as num).toDouble() : 1.0;
        if (d is String && d.trim().isNotEmpty) {
          vibeEncodings.add(d);
          vibes.add(ParsedVibe(
            encoding: d,
            strength: strength,
            informationExtracted: info,
          ));
        } else {
          vibes.add(ParsedVibe(
            strength: strength,
            informationExtracted: info,
            needsLocalMatch: true,
          ));
        }
      }

      // 模型名称解析（含 V5 Full / Medium / Curated 指纹白名单）
      final modelName = _resolveNaiModelName(rawSource, effectiveComment);

      final metadata = <String, dynamic>{};
      for (final key in const [
        'seed',
        'steps',
        'sampler',
        'scale',
        'cfg_rescale',
        'noise_schedule',
        'width',
        'height',
      ]) {
        final v = effectiveComment[key] ?? data[key];
        if (v != null) metadata[key] = v;
      }
      if (rawSource.isNotEmpty) metadata['Source'] = rawSource;
      if (software.isNotEmpty) metadata['Software'] = software;

      final varietyPlus = effectiveComment.containsKey('skip_cfg_above_sigma')
          ? effectiveComment['skip_cfg_above_sigma'] != null
          : null;
      final transparentBackground =
          effectiveComment['tag_hint_transparent_background'] is bool
              ? effectiveComment['tag_hint_transparent_background'] as bool
              : (effectiveComment['transparent_background'] is bool
                  ? effectiveComment['transparent_background'] as bool
                  : null);
      final straightAlpha = effectiveComment['straight_alpha'] is bool
          ? effectiveComment['straight_alpha'] as bool
          : null;

      final rawJsonObj = <String, dynamic>{
        ...data,
        if (comment.isNotEmpty) 'Comment': comment,
      };
      String? prettyRaw;
      try {
        prettyRaw = const JsonEncoder.withIndent('  ').convert(rawJsonObj);
      } catch (_) {}

      final generalTags = _splitPromptTags(prompt);
      final negativeTags = _splitPromptTags(negative);

      return ImageTagResult(
        source: TagSource.naiMetadata,
        general: generalTags,
        rawPrompt: prompt.isNotEmpty ? prompt : null,
        negativePrompt: negative.isNotEmpty ? negative : null,
        negativeEntries: negativeTags,
        characters: characters.isNotEmpty ? characters : null,
        vibeEncodings: vibeEncodings,
        vibes: vibes,
        modelName: modelName,
        useCoords: useCoords,
        varietyPlus: varietyPlus,
        transparentBackground: transparentBackground,
        straightAlpha: straightAlpha,
        rawMetadata: prettyRaw,
        metadata: metadata.isNotEmpty ? metadata : null,
      );
    } catch (_) {
      return null;
    }
  }

  static String _resolveNaiModelName(
    String rawSource,
    Map<String, dynamic> comment,
  ) {
    if (_naiModelNameMap.containsKey(rawSource)) {
      return _naiModelNameMap[rawSource]!;
    }
    if (rawSource.isNotEmpty &&
        rawSource != 'NovelAI' &&
        rawSource != 'Stable Diffusion XL') {
      final m = RegExp(
        r'V(\d+(?:\.\d+)?)',
        caseSensitive: false,
      ).firstMatch(rawSource);
      if (m != null) {
        final ver = m.group(1);
        if (ver != null && ver.startsWith('5')) {
          final tier = naiSourceIsV5Medium(rawSource)
              ? 'Full Medium'
              : naiSourceIsV5Full(rawSource)
                  ? 'Full'
                  : 'Curated';
          return 'NovelAI V$ver $tier';
        }
        final curated = RegExp('curated', caseSensitive: false).hasMatch(rawSource);
        return 'NovelAI V$ver${curated ? ' Curated' : ''}';
      }
      return rawSource;
    }
    if (comment['v4_prompt'] != null) return 'NovelAI V4+';
    if (comment['sm'] != null || comment['sm_dyn'] != null) return 'NovelAI V3';
    return rawSource.isEmpty ? 'NovelAI' : rawSource;
  }

  // ============ Stable Diffusion WebUI / Forge / A1111 ============

  static List<ParsedLora> _extractLoras(String prompt) {
    final loras = <ParsedLora>[];
    for (final m in RegExp(
      r'<lora:([^:>]+):([^>]+)>',
      caseSensitive: false,
    ).allMatches(prompt)) {
      final parts =
          m.group(2)!.split(':').map((s) => double.tryParse(s.trim())).toList();
      final w = parts.isNotEmpty ? parts.first : null;
      final c = parts.length > 1 ? parts[1] : null;
      loras.add(ParsedLora(name: m.group(1)!.trim(), weight: w ?? 1.0, clipWeight: c));
    }
    for (final m in RegExp(
      r'<lyco:([^:>]+):([^>]+)>',
      caseSensitive: false,
    ).allMatches(prompt)) {
      loras.add(ParsedLora(
        name: '${m.group(1)!.trim()} (LyCORIS)',
        weight: double.tryParse(m.group(2)!.trim()) ?? 1.0,
      ));
    }
    return loras;
  }

  static String _stripInlineTags(String input) {
    return input
        .replaceAll(RegExp(r'<lora:[^>]+>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<lyco:[^>]+>', caseSensitive: false), '')
        .replaceAll(RegExp(r'<hypernet:[^>]+>', caseSensitive: false), '')
        .replaceAll(RegExp(r',\s*,'), ',')
        .replaceAll(RegExp(r'^\s*,|,\s*$'), '')
        .trim();
  }

  /// 解析 SD WebUI / Forge / A1111 的 `parameters` 文本。
  static ImageTagResult? parseSdParameters(String raw) {
    final text = raw.replaceAll('\r\n', '\n').trim();
    // 兼容多行 `^Steps:` 与单行内联 `Steps:`
    final lineBlocks =
        RegExp(r'^Steps:\s*\d+\b', multiLine: true).allMatches(text);
    final anyBlocks = lineBlocks.isNotEmpty
        ? lineBlocks
        : RegExp(r'(?:^|\n|\s)Steps:\s*\d+\b').allMatches(text);
    if (anyBlocks.isEmpty) return null;

    final lastMatch = anyBlocks.last;
    final split = text.indexOf('Steps:', lastMatch.start);
    if (split < 0) return null;

    final prompts = text.substring(0, split).trimRight();
    final divider =
        RegExp(r'(?:^|\n)Negative prompt:[ \t]*', caseSensitive: false)
            .firstMatch(prompts);
    final rawPositive = divider == null
        ? prompts.trim()
        : prompts.substring(0, divider.start).trim();
    final rawNegative =
        divider == null ? '' : prompts.substring(divider.end).trim();

    var loras = _extractLoras(rawPositive);
    final positive = loras.isNotEmpty ? _stripInlineTags(rawPositive) : rawPositive;
    final negative = rawNegative.contains('<')
        ? _stripInlineTags(rawNegative)
        : rawNegative;

    final settingsPart = text.substring(split);
    final params = <String, dynamic>{};
    final fields = RegExp(
      r'(?:^|,\s*)([\w][\w .+/-]*?):\s*("(?:\\.|[^"\\])*"|.*?)(?=,\s*[\w][\w .+/-]*?:|$)',
      dotAll: true,
    );
    for (final field in fields.allMatches(settingsPart)) {
      final k = field[1]!.trim();
      final v = field[2]!.trim();
      if (k.isNotEmpty) params[k] = v;
    }

    // 匹配 Lora hashes: "name: hash, name2: hash2"
    final loraHashesRaw = params['Lora hashes']?.toString();
    if (loraHashesRaw != null && loras.isNotEmpty) {
      final unquoted = loraHashesRaw.startsWith('"') && loraHashesRaw.endsWith('"')
          ? loraHashesRaw.substring(1, loraHashesRaw.length - 1)
          : loraHashesRaw;
      final byName = <String, String>{};
      for (final pair in unquoted.split(',')) {
        final i = pair.lastIndexOf(':');
        if (i <= 0) continue;
        final n = pair.substring(0, i).trim().toLowerCase();
        final h = pair.substring(i + 1).trim();
        if (n.isNotEmpty && h.isNotEmpty) byName[n] = h;
      }
      loras = [
        for (final l in loras)
          byName[l.name.trim().toLowerCase()] == null
              ? l
              : l.copyWith(hash: byName[l.name.trim().toLowerCase()]),
      ];
    }

    // 规范尺寸宽/高供概览卡片与导入复用
    final sizeStr = params['Size']?.toString();
    if (sizeStr != null) {
      final sm = RegExp(r'(\d+)\s*x\s*(\d+)', caseSensitive: false)
          .firstMatch(sizeStr);
      if (sm != null) {
        params.putIfAbsent('width', () => int.parse(sm.group(1)!));
        params.putIfAbsent('height', () => int.parse(sm.group(2)!));
      }
    }

    final model = params['Model']?.toString();
    final modelHash = params['Model hash']?.toString();
    final modelName = (model != null && model.isNotEmpty)
        ? model
        : (modelHash != null && modelHash.isNotEmpty
            ? 'Stable Diffusion ($modelHash)'
            : 'Stable Diffusion');

    return ImageTagResult(
      source: TagSource.sdMetadata,
      general: _splitPromptTags(positive),
      rawPrompt: positive.isNotEmpty ? positive : null,
      negativePrompt: negative,
      negativeEntries: _splitPromptTags(negative),
      loras: loras,
      modelName: modelName,
      rawMetadata: raw,
      metadata: {...params, '完整生成信息': raw},
    );
  }

  // ============ SwarmUI JSON (`sui_image_params`) ============

  static ImageTagResult? _tryParseSwarmUi(
    Map<String, dynamic> decoded, {
    required String rawText,
  }) {
    final params = decoded['sui_image_params'];
    if (params is! Map) return null;
    final p = params.cast<String, dynamic>();
    final rawPositive = (p['prompt'] ?? '').toString().trim();
    final rawNegative = (p['negativeprompt'] ?? p['negative_prompt'] ?? '')
        .toString()
        .trim();
    final loras = _extractLoras(rawPositive);
    final positive =
        loras.isNotEmpty ? _stripInlineTags(rawPositive) : rawPositive;
    final negative =
        rawNegative.contains('<') ? _stripInlineTags(rawNegative) : rawNegative;

    final meta = <String, dynamic>{};
    void put(String k, Object? v) {
      if (v != null && v.toString().trim().isNotEmpty) meta[k] = v;
    }

    put('seed', p['seed']);
    put('steps', p['steps']);
    put('scale', p['cfgscale'] ?? p['cfg_scale']);
    put('sampler', p['sampler']);
    put('noise_schedule', p['scheduler']);
    put('width', p['width']);
    put('height', p['height']);
    final model = p['model']?.toString();
    if (model != null && model.isNotEmpty) meta['Model'] = model;

    String prettyRaw = rawText;
    try {
      prettyRaw = const JsonEncoder.withIndent('  ').convert(decoded);
    } catch (_) {}

    return ImageTagResult(
      source: TagSource.sdMetadata,
      general: _splitPromptTags(positive),
      rawPrompt: positive.isNotEmpty ? positive : null,
      negativePrompt: negative.isNotEmpty ? negative : null,
      negativeEntries: _splitPromptTags(negative),
      loras: loras,
      modelName: model != null && model.isNotEmpty ? _stripModelExt(model) : 'SwarmUI',
      rawMetadata: prettyRaw,
      metadata: meta.isNotEmpty ? meta : null,
    );
  }

  // ============ ComfyUI 节点图解析（移植自 Plana-App v1.2.5） ============

  static bool _looksLikeComfyGraph(Map<dynamic, dynamic> decoded) {
    if (decoded.isEmpty) return false;
    var validNodes = 0;
    for (final v in decoded.values) {
      if (v is Map && v['class_type'] is String && v['inputs'] is Map) {
        validNodes++;
        if (validNodes >= 2) return true;
      }
    }
    return validNodes == 1 && decoded.length == 1;
  }

  static bool _isNodeRef(Object? v) =>
      v is List &&
      v.length == 2 &&
      (v[0] is String || v[0] is num) &&
      v[1] is num;

  static String _refId(Object? ref) => (ref as List)[0].toString();

  static String _comfyClass(Map? node) => (node?['class_type'] ?? '').toString();

  static String _stripModelExt(String name) => name.replaceAll(
        RegExp(r'\.(safetensors|ckpt|pt|pth|bin)$', caseSensitive: false),
        '',
      );

  static double? _asNum(Object? v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }

  static String? _numText(double? v) {
    if (v == null) return null;
    return v == v.roundToDouble() ? v.toInt().toString() : v.toString();
  }

  static Object? _resolveScalar(Map graph, Object? value, [int depth = 0]) {
    if (!_isNodeRef(value)) return value;
    if (depth > 8) return null;
    final node = graph[_refId(value)];
    final inputs = node is Map ? node['inputs'] : null;
    if (inputs is! Map) return null;
    for (final key in const [
      'value',
      'number',
      'int',
      'float',
      'seed',
      'noise_seed',
      'Value',
      'text',
      'string',
    ]) {
      if (inputs.containsKey(key)) {
        return _resolveScalar(graph, inputs[key], depth + 1);
      }
    }
    return null;
  }

  static MapEntry<String, Map>? _findUpstream(
    Map graph,
    Object? start,
    bool Function(Map node) match,
  ) {
    final queue = <Object?>[start];
    final seen = <String>{};
    while (queue.isNotEmpty && seen.length < 300) {
      final ref = queue.removeAt(0);
      if (!_isNodeRef(ref)) continue;
      final id = _refId(ref);
      if (!seen.add(id)) continue;
      final node = graph[id];
      if (node is! Map) continue;
      if (match(node)) return MapEntry(id, node);
      final inputs = node['inputs'];
      if (inputs is Map) {
        for (final v in inputs.values) {
          if (_isNodeRef(v)) queue.add(v);
        }
      }
    }
    return null;
  }

  static Set<String> _collectUpstreamIds(Map graph, String startId) {
    final seen = <String>{};
    final queue = <String>[startId];
    while (queue.isNotEmpty && seen.length < 300) {
      final id = queue.removeAt(0);
      if (!seen.add(id)) continue;
      final node = graph[id];
      final inputs = node is Map ? node['inputs'] : null;
      if (inputs is Map) {
        for (final v in inputs.values) {
          if (_isNodeRef(v)) queue.add(_refId(v));
        }
      }
    }
    return seen;
  }

  static bool _isComfySampler(Object? node) {
    if (node is! Map) return false;
    final i = node['inputs'];
    if (i is! Map) return false;
    return (i.containsKey('positive') && i.containsKey('negative')) ||
        (i.containsKey('steps') && i.containsKey('cfg'));
  }

  static MapEntry<String, Map>? _findMainSampler(Map graph) {
    final outRe = RegExp(
      r'SaveImage|PreviewImage|SaveAnimated|SaveImageWebsocket',
      caseSensitive: false,
    );
    String? outputId;
    for (final id in graph.keys) {
      if (outRe.hasMatch(_comfyClass(graph[id] as Map?))) {
        outputId = id.toString();
        break;
      }
    }
    if (outputId != null) {
      final found = _findUpstream(graph, [outputId, 0], _isComfySampler);
      if (found != null) return found;
    }

    final samplerIds = [
      for (final id in graph.keys)
        if (_isComfySampler(graph[id])) id.toString(),
    ];
    if (samplerIds.isEmpty) return null;
    if (samplerIds.length == 1) {
      return MapEntry(samplerIds.first, graph[samplerIds.first] as Map);
    }
    final upstreams = {
      for (final id in samplerIds) id: _collectUpstreamIds(graph, id),
    };
    final tail = samplerIds.where(
      (a) => !samplerIds.any((b) => b != a && upstreams[b]!.contains(a)),
    );
    final pick = tail.isNotEmpty ? tail.first : samplerIds.last;
    return MapEntry(pick, graph[pick] as Map);
  }

  static String? _resolveConditioningText(
    Map graph,
    Object? ref, [
    int depth = 0,
  ]) {
    if (!_isNodeRef(ref) || depth > 12) return null;
    final node = graph[_refId(ref)];
    if (node is! Map) return null;
    final inputs = node['inputs'];
    if (inputs is! Map) return null;

    for (final key in const ['text', 'text_g', 'text_l', 'prompt', 'string']) {
      final v = inputs[key];
      if (v is String) return v;
      if (_isNodeRef(v)) {
        final resolved = _resolveScalar(graph, v);
        if (resolved is String) return resolved;
      }
    }

    final condRe = RegExp('cond', caseSensitive: false);
    for (final entry in inputs.entries) {
      if (!_isNodeRef(entry.value)) continue;
      if (!condRe.hasMatch(entry.key.toString())) continue;
      final text = _resolveConditioningText(graph, entry.value, depth + 1);
      if (text != null) return text;
    }
    return null;
  }

  static List<ParsedLora> _collectComfyLoras(Map graph, Object? modelRef) {
    final loras = <ParsedLora>[];
    final seen = <String>{};
    Object? ref = modelRef;
    final loraRe = RegExp('LoraLoader', caseSensitive: false);
    while (_isNodeRef(ref) && seen.length < 60) {
      final id = _refId(ref);
      if (!seen.add(id)) break;
      final node = graph[id];
      if (node is! Map) break;
      final inputs = node['inputs'];
      if (inputs is! Map) break;
      final name = inputs['lora_name'];
      if (loraRe.hasMatch(_comfyClass(node)) && name is String) {
        final weight = _asNum(
              _resolveScalar(
                graph,
                inputs['strength_model'] ?? inputs['strength'],
              ),
            ) ??
            1.0;
        final clipWeight = _asNum(
          _resolveScalar(graph, inputs['strength_clip']),
        );
        final bare = _stripModelExt(name).split(RegExp(r'[\\/]')).last;
        if (weight != 0 && !_infraLoraRe.hasMatch(bare)) {
          loras.add(ParsedLora(
            name: bare,
            weight: weight,
            clipWeight: clipWeight != null && clipWeight != weight
                ? clipWeight
                : null,
          ));
        }
      }
      ref = inputs['model'] ?? inputs['MODEL'];
    }
    return loras.reversed.toList();
  }

  static ImageTagResult? _parseComfy(String promptJson, String? workflowJson) {
    try {
      final decoded = jsonDecode(promptJson);
      if (decoded is! Map || !_looksLikeComfyGraph(decoded)) return null;
      return _parseComfyGraph(decoded);
    } catch (_) {
      return null;
    }
  }

  static ImageTagResult? _parseComfyGraph(Map<dynamic, dynamic> graph) {
    final main = _findMainSampler(graph);
    final inputs = main?.value['inputs'];
    final si = inputs is Map ? inputs : const <dynamic, dynamic>{};

    final positive = (_resolveConditioningText(graph, si['positive']) ?? '').trim();
    final negative = (_resolveConditioningText(graph, si['negative']) ?? '').trim();

    final seed = _asNum(_resolveScalar(graph, si['seed'] ?? si['noise_seed']));
    final steps = _asNum(_resolveScalar(graph, si['steps']));
    final cfg = _asNum(_resolveScalar(graph, si['cfg']));
    final samplerName = _resolveScalar(graph, si['sampler_name']);
    final scheduler = _resolveScalar(graph, si['scheduler']);

    final latent = _findUpstream(graph, si['latent_image'] ?? si['latent'], (n) {
      final i = n['inputs'];
      return i is Map &&
          _asNum(i['width']) != null &&
          _asNum(i['height']) != null;
    });
    final latentInputs = latent?.value['inputs'];
    final li = latentInputs is Map ? latentInputs : const <dynamic, dynamic>{};
    final width = _asNum(_resolveScalar(graph, li['width']))?.toInt() ?? 0;
    final height = _asNum(_resolveScalar(graph, li['height']))?.toInt() ?? 0;

    final loader = _findUpstream(graph, si['model'], (n) {
      final i = n['inputs'];
      return i is Map && (i['ckpt_name'] is String || i['unet_name'] is String);
    });
    final loaderInputs = loader?.value['inputs'];
    final di = loaderInputs is Map ? loaderInputs : const <dynamic, dynamic>{};
    final modelFile = di['ckpt_name'] ?? di['unet_name'];
    final modelName = modelFile is String
        ? _stripModelExt(modelFile).split(RegExp(r'[\\/]')).last
        : 'ComfyUI';

    final loras = _collectComfyLoras(graph, si['model']);

    final meta = <String, dynamic>{};
    final seedText = _numText(seed);
    final stepsText = _numText(steps);
    final cfgText = _numText(cfg);
    if (seedText != null) meta['seed'] = seedText;
    if (stepsText != null) meta['steps'] = stepsText;
    if (cfgText != null) meta['scale'] = cfgText;
    if (samplerName is String && samplerName.isNotEmpty) {
      meta['sampler'] = samplerName;
    }
    if (scheduler is String && scheduler.isNotEmpty) {
      meta['noise_schedule'] = scheduler;
    }
    if (width > 0) meta['width'] = width;
    if (height > 0) meta['height'] = height;
    if (modelName.isNotEmpty) meta['Model'] = modelName;

    // 如果整个 ComfyUI 节点图没提炼出任何有效信息（既无提示词也无参数），返回 null
    if (positive.isEmpty && negative.isEmpty && meta.isEmpty && loras.isEmpty) {
      return null;
    }

    String? prettyRaw;
    try {
      prettyRaw = const JsonEncoder.withIndent('  ')
          .convert({'type': 'comfyui', 'prompt': graph});
    } catch (_) {}

    return ImageTagResult(
      source: TagSource.comfyuiMetadata,
      general: _splitPromptTags(positive),
      rawPrompt: positive.isNotEmpty ? positive : null,
      negativePrompt: negative.isNotEmpty ? negative : null,
      negativeEntries: _splitPromptTags(negative),
      loras: loras,
      modelName: modelName,
      rawMetadata: prettyRaw,
      metadata: meta.isNotEmpty ? meta : null,
    );
  }

  static ImageTagResult _mergeComfyWithParameters(
    ImageTagResult comfy,
    String? parameters,
  ) {
    if (parameters == null || parameters.trim().isEmpty) return comfy;
    final sd = parseSdParameters(parameters);
    if (sd == null) return comfy;
    if (sd.loras.isNotEmpty) {
      return _withLoras(comfy, sd.loras);
    }
    final loraHashesRaw = sd.metadata?['Lora hashes']?.toString();
    if (loraHashesRaw == null || loraHashesRaw.isEmpty || comfy.loras.isEmpty) {
      return comfy;
    }
    final cleaned = loraHashesRaw.replaceAll(RegExp(r'^"|"$'), '');
    final byName = <String, String>{};
    for (final pair in cleaned.split(',')) {
      final i = pair.indexOf(':');
      if (i <= 0) continue;
      final n = pair.substring(0, i).trim().toLowerCase();
      final h = pair.substring(i + 1).trim();
      if (n.isNotEmpty && h.isNotEmpty) byName[n] = h;
    }
    if (byName.isEmpty) return comfy;
    final merged = [
      for (final l in comfy.loras)
        byName[l.name.trim().toLowerCase()] == null
            ? l
            : l.copyWith(hash: byName[l.name.trim().toLowerCase()]),
    ];
    return _withLoras(comfy, merged);
  }

  static ImageTagResult _withLoras(ImageTagResult base, List<ParsedLora> loras) =>
      ImageTagResult(
        source: base.source,
        general: base.general,
        character: base.character,
        rawPrompt: base.rawPrompt,
        negativePrompt: base.negativePrompt,
        negativeEntries: base.negativeEntries,
        characters: base.characters,
        vibeEncodings: base.vibeEncodings,
        vibes: base.vibes,
        loras: loras,
        modelName: base.modelName,
        useCoords: base.useCoords,
        varietyPlus: base.varietyPlus,
        transparentBackground: base.transparentBackground,
        straightAlpha: base.straightAlpha,
        rawMetadata: base.rawMetadata,
        metadata: base.metadata,
      );

  // ============ Stealth LSB 隐写提取（后台 Isolate 安全） ============

  static Map<String, dynamic>? _extractStealthPayload(Uint8List bytes) {
    // 只有无损容器（PNG / WebP）才能携带有效 LSB 隐写
    if (!_isPng(bytes) && !_isWebp(bytes)) return null;
    try {
      img.Image? image;
      if (_isPng(bytes)) {
        final info = img.PngDecoder().startDecode(bytes);
        if (info == null || info.width * info.height > _maxStealthPixels) {
          return null;
        }
        image = img.PngDecoder().decode(bytes);
      } else {
        final info = img.WebPDecoder().startDecode(bytes);
        if (info == null || info.width * info.height > _maxStealthPixels) {
          return null;
        }
        image = img.WebPDecoder().decode(bytes);
      }
      if (image == null || image.width <= 0 || image.height <= 0) return null;

      if (image.numChannels >= 4) {
        final alpha = _readStealthChannel(image, isRgb: false);
        if (alpha != null) return alpha;
      }
      if (image.numChannels >= 3) {
        final rgb = _readStealthChannel(image, isRgb: true);
        if (rgb != null) return rgb;
      }
    } catch (_) {}
    return null;
  }

  static Map<String, dynamic>? _readStealthChannel(
    img.Image image, {
    required bool isRgb,
  }) {
    final samplesPerPixel = isRgb ? 3 : 1;
    final capacity = image.width * image.height * samplesPerPixel;
    if (capacity < 152) return null;

    final header = _readLsbBytes(image, isRgb: isRgb, startBit: 0, byteCount: 19);
    final magic = latin1.decode(Uint8List.sublistView(header, 0, 15));
    final bool compressed;
    if (!isRgb && magic == 'stealth_pngcomp') {
      compressed = true;
    } else if (!isRgb && magic == 'stealth_pnginfo') {
      compressed = false;
    } else if (isRgb && magic == 'stealth_rgbcomp') {
      compressed = true;
    } else if (isRgb && magic == 'stealth_rgbinfo') {
      compressed = false;
    } else {
      return null;
    }

    final payloadBits = (header[15] << 24) |
        (header[16] << 16) |
        (header[17] << 8) |
        header[18];
    final payloadBytes = (payloadBits + 7) ~/ 8;
    if (payloadBits <= 0 ||
        payloadBytes <= 0 ||
        payloadBytes > _maxDecompressedBytes ||
        152 + payloadBits > capacity) {
      return null;
    }

    final raw = _readLsbBytes(
      image,
      isRgb: isRgb,
      startBit: 152,
      byteCount: payloadBytes,
    );
    final payload = compressed ? _inflateSafe(raw, gzipEncoded: true) : raw;
    if (payload == null) return null;
    final text = utf8.decode(payload, allowMalformed: true).trim();
    if (text.isEmpty) return null;

    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } catch (_) {
      // 少数 WebUI stealth 写入的是纯文本 parameters
      if (text.contains('Steps:')) {
        return {'_rawParameters': text};
      }
    }
    return null;
  }

  static Uint8List _readLsbBytes(
    img.Image image, {
    required bool isRgb,
    required int startBit,
    required int byteCount,
  }) {
    final out = Uint8List(byteCount);
    final samplesPerPixel = isRgb ? 3 : 1;
    final h = image.height;
    final totalBits = byteCount * 8;
    for (var i = 0; i < totalBits; i++) {
      final bitIndex = startBit + i;
      final pixelIndex = bitIndex ~/ samplesPerPixel;
      final x = pixelIndex ~/ h;
      final y = pixelIndex % h;
      final pixel = image.getPixel(x, y);
      final int bit;
      if (!isRgb) {
        bit = pixel.a.toInt() & 1;
      } else {
        bit = switch (bitIndex % 3) {
          0 => pixel.r.toInt() & 1,
          1 => pixel.g.toInt() & 1,
          _ => pixel.b.toInt() & 1,
        };
      }
      out[i >> 3] = (out[i >> 3] << 1) | bit;
    }
    return out;
  }

  static ImageTagResult? _parseStealthJson(Map<String, dynamic> payload) {
    final rawParams = payload['_rawParameters'];
    if (rawParams is String) {
      return parseSdParameters(rawParams);
    }
    if (_looksLikeComfyGraph(payload)) {
      final comfy = _parseComfyGraph(payload);
      if (comfy != null) return comfy;
    }
    return _parseNaiData(payload);
  }

  // ============ 标签切分（保留括号权重/转义/多行） ============

  static List<TagEntry> _splitPromptTags(String prompt) {
    final trimmed = prompt.trim();
    if (trimmed.isEmpty) return const [];
    final result = <TagEntry>[];
    var start = 0;
    var depth = 0;
    for (var i = 0; i <= trimmed.length; i++) {
      final c = i == trimmed.length ? '' : trimmed[i];
      if (c == r'\' && i + 1 < trimmed.length) {
        i++;
        continue;
      }
      if (c.isEmpty || (c == ',' && depth == 0)) {
        final tag = trimmed.substring(start, i).trim();
        if (tag.isNotEmpty) {
          result.add(TagEntry(tag: tag, confidence: 1.0, selected: true));
        }
        start = i + 1;
      } else if ('([<'.contains(c)) {
        depth++;
      } else if (')]>'.contains(c) && depth > 0) {
        depth--;
      }
    }
    return result;
  }
}

Future<ImageTagResult?> _parseFileInIsolate(
  ({String path, bool allowStealth}) args,
) async {
  final bytes = await File(args.path).readAsBytes();
  return ImageMetadataParser.parseBytes(bytes, allowStealth: args.allowStealth);
}

Future<ImageTagResult?> _parseNaiFileInIsolate(
  ({String path, bool allowStealth}) args,
) async {
  final bytes = await File(args.path).readAsBytes();
  return ImageMetadataParser.parseNaiBytes(
    bytes,
    allowStealth: args.allowStealth,
  );
}

Future<ImageTagResult?> _parseSdFileInIsolate(String path) async {
  final bytes = await File(path).readAsBytes();
  return ImageMetadataParser.parseSdBytes(bytes);
}

class _ExtractedTextChunks {
  String? parameters;
  String? comment;
  String? source;
  String? software;
  String? description;
  String? title;
  String? generationTime;
  String? prompt;
  String? workflow;
  Uint8List? exifBytes;

  void put(String key, String value) {
    switch (key.toLowerCase()) {
      case 'parameters':
        parameters = value;
      case 'comment':
        comment = value;
      case 'source':
        source = value;
      case 'software':
        software = value;
      case 'description':
        description = value;
      case 'title':
        title = value;
      case 'generation time':
        generationTime = value;
      case 'prompt':
        prompt = value;
      case 'workflow':
        workflow = value;
    }
  }

  void putIfAbsent(String key, String value) {
    switch (key.toLowerCase()) {
      case 'parameters':
        parameters ??= value;
      case 'comment':
        comment ??= value;
      case 'source':
        source ??= value;
      case 'software':
        software ??= value;
      case 'description':
        description ??= value;
      case 'title':
        title ??= value;
      case 'generation time':
        generationTime ??= value;
      case 'prompt':
        prompt ??= value;
      case 'workflow':
        workflow ??= value;
    }
  }
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this.maxBytes);

  final int maxBytes;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  int _total = 0;

  @override
  void add(List<int> chunk) {
    _total += chunk.length;
    if (_total > maxBytes) {
      throw const FormatException('Decompressed payload exceeds safety limit');
    }
    _builder.add(chunk);
  }

  @override
  void close() {}

  Uint8List takeBytes() => _builder.takeBytes();
}
