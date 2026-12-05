import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nai_huishi/data/datasources/local/image_metadata_parser.dart';
import 'package:nai_huishi/data/datasources/local/nai_metadata_parser.dart';
import 'package:nai_huishi/domain/entities/image_tag_result.dart';

void main() {
  group('ImageMetadataParser - NovelAI', () {
    test('parses V4.5 Full PNG with multi-character coord UC, vibes, and flags',
        () {
      final comment = jsonEncode({
        'prompt': '1girl, blue hair, starlit sky, masterpiece',
        'uc': 'lowres, bad anatomy',
        'steps': 28,
        'scale': 5.5,
        'sampler': 'k_euler_ancestral',
        'noise_schedule': 'karras',
        'cfg_rescale': 0.25,
        'seed': 123456789,
        'width': 832,
        'height': 1216,
        'skip_cfg_above_sigma': 19.0,
        'tag_hint_transparent_background': true,
        'straight_alpha': true,
        'reference_image_multiple': ['VIBE_ENCODING_AAA', 'VIBE_ENCODING_BBB'],
        'reference_strength_multiple': [0.65, 0.4],
        'reference_information_extracted_multiple': [1.0, 0.85],
        'v4_prompt': {
          'use_coords': true,
          'caption': {
            'base_caption': '1girl, blue hair, starlit sky, masterpiece',
            'char_captions': [
              {
                'char_caption': 'girl, white dress, smiling',
                'centers': [
                  {'x': 0.3, 'y': 0.5}
                ],
              },
              {
                'char_caption': 'boy, dark coat, waving',
                'centers': [
                  {'x': 0.7, 'y': 0.5}
                ],
              },
            ],
          },
        },
        'v4_negative_prompt': {
          'caption': {
            'base_caption': 'lowres, bad anatomy',
            'char_captions': [
              {
                'char_caption': 'hat, glasses',
                'centers': [
                  {'x': 0.7, 'y': 0.5}
                ],
              },
              {
                'char_caption': 'blurry face',
                'centers': [
                  {'x': 0.3, 'y': 0.5}
                ],
              },
            ],
          },
        },
      });

      final pngBytes = _buildPng(textChunks: {
        'Software': 'NovelAI',
        'Source': 'NovelAI Diffusion V4.5 4BDE2A90',
        'Comment': comment,
      });

      final result = ImageMetadataParser.parseBytes(pngBytes);
      expect(result, isNotNull);
      expect(result!.source, TagSource.naiMetadata);
      expect(result.modelName, 'NovelAI V4.5 Full');
      expect(result.displayPrompt, '1girl, blue hair, starlit sky, masterpiece');
      expect(result.displayNegativePrompt, 'lowres, bad anatomy');
      expect(result.useCoords, isTrue);
      expect(result.varietyPlus, isTrue);
      expect(result.transparentBackground, isTrue);
      expect(result.straightAlpha, isTrue);
      expect(result.metadata?['seed'], 123456789);
      expect(result.metadata?['steps'], 28);
      expect(result.metadata?['width'], 832);
      expect(result.metadata?['height'], 1216);

      // Character UCs matched by coordinates even though reversed in v4_negative_prompt
      expect(result.characters, hasLength(2));
      expect(result.characters![0].prompt, 'girl, white dress, smiling');
      expect(result.characters![0].centerX, closeTo(0.3, 1e-6));
      expect(result.characters![0].uc, 'blurry face');
      expect(result.characters![1].prompt, 'boy, dark coat, waving');
      expect(result.characters![1].centerX, closeTo(0.7, 1e-6));
      expect(result.characters![1].uc, 'hat, glasses');

      // Vibes
      expect(result.vibeEncodings, ['VIBE_ENCODING_AAA', 'VIBE_ENCODING_BBB']);
      expect(result.vibes, hasLength(2));
      expect(result.vibes[0].strength, closeTo(0.65, 1e-6));
      expect(result.vibes[0].informationExtracted, closeTo(1.0, 1e-6));
      expect(result.vibes[1].strength, closeTo(0.4, 1e-6));
      expect(result.vibes[1].informationExtracted, closeTo(0.85, 1e-6));
    });

    test('identifies NAI V5 Full / Full Medium / Curated fingerprints', () {
      for (final entry in const {
        'NovelAI Diffusion V5 657484A5': 'NovelAI V5 Full',
        'NovelAI Diffusion V5 93F4BD30': 'NovelAI V5 Full Medium',
        'NovelAI Diffusion V5 21E43678': 'NovelAI V5 Curated',
      }.entries) {
        final pngBytes = _buildPng(textChunks: {
          'Software': 'NovelAI',
          'Source': entry.key,
          'Comment': jsonEncode({
            'prompt': '1girl, solo',
            'uc': 'lowres',
            'steps': 23,
            'scale': 5.0,
            'seed': 7,
          }),
        });
        final result = ImageMetadataParser.parseBytes(pngBytes);
        expect(result, isNotNull);
        expect(result!.modelName, entry.value);
      }
    });

    test('parses NovelAI alpha stealth LSB when PNG text chunks are stripped',
        () {
      final outerPayload = jsonEncode({
        'Software': 'NovelAI',
        'Source': 'NovelAI Diffusion V4 37442FCA',
        'Comment': jsonEncode({
          'prompt': '1girl, stealth test, moonlight',
          'uc': 'worst quality',
          'steps': 28,
          'scale': 6.0,
          'seed': 998877,
        }),
      });
      final stealthPng = _buildStealthAlphaPng(outerPayload);
      final result = ImageMetadataParser.parseBytes(stealthPng);
      expect(result, isNotNull);
      expect(result!.source, TagSource.naiMetadata);
      expect(result.modelName, 'NovelAI V4 Full');
      expect(result.displayPrompt, '1girl, stealth test, moonlight');
      expect(result.displayNegativePrompt, 'worst quality');
      expect(result.metadata?['seed'], 998877);
    });

    test('parses NovelAI metadata stored in WebP EXIF UserComment', () {
      final naiJson = jsonEncode({
        'Software': 'NovelAI',
        'Source': 'NovelAI Diffusion V4.5 C02D4F98',
        'Comment': jsonEncode({
          'prompt': '1girl, webp exif nai',
          'uc': 'lowres',
          'steps': 25,
          'scale': 5.0,
          'seed': 1024,
        }),
      });
      final webp = _buildWebpWithExif(
        _buildTiffWithUserComment(
          Uint8List.fromList([
            ...ascii.encode('ASCII\x00\x00\x00'),
            ...utf8.encode(naiJson),
          ]),
        ),
      );

      final result = ImageMetadataParser.parseBytes(webp);
      expect(result, isNotNull);
      expect(result!.source, TagSource.naiMetadata);
      expect(result.modelName, 'NovelAI V4.5 Curated');
      expect(result.displayPrompt, '1girl, webp exif nai');
    });
  });

  group('ImageMetadataParser - ComfyUI (non-NAI garble regression)', () {
    test('rejects ComfyUI PNG in NaiMetadataParser and parses cleanly in unified parser',
        () {
      final comfyGraph = jsonEncode({
        '1': {
          'class_type': 'CheckpointLoaderSimple',
          'inputs': {'ckpt_name': 'models/illustriousXL_v2.safetensors'},
        },
        '2': {
          'class_type': 'LoraLoader',
          'inputs': {
            'model': ['1', 0],
            'clip': ['1', 1],
            'lora_name': 'styles/watercolor_dream.safetensors',
            'strength_model': 0.85,
            'strength_clip': 0.7,
          },
        },
        '3': {
          'class_type': 'LoraLoader',
          'inputs': {
            'model': ['2', 0],
            'clip': ['2', 1],
            'lora_name': 'krea2_turbo_lora.safetensors',
            'strength_model': 1.0,
            'strength_clip': 1.0,
          },
        },
        '4': {
          'class_type': 'CLIPTextEncode',
          'inputs': {
            'clip': ['3', 1],
            'text': '1girl, 蓝发少女, starlight, watercolor',
          },
        },
        '5': {
          'class_type': 'CLIPTextEncode',
          'inputs': {
            'clip': ['3', 1],
            'text': 'bad hands, blurry',
          },
        },
        '6': {
          'class_type': 'EmptyLatentImage',
          'inputs': {'width': 1024, 'height': 1536, 'batch_size': 1},
        },
        '7': {
          'class_type': 'KSampler',
          'inputs': {
            'model': ['3', 0],
            'positive': ['4', 0],
            'negative': ['5', 0],
            'latent_image': ['6', 0],
            'seed': 424242,
            'steps': 30,
            'cfg': 6.5,
            'sampler_name': 'dpmpp_2m_sde',
            'scheduler': 'karras',
          },
        },
        '8': {
          'class_type': 'SaveImage',
          'inputs': {
            'images': ['7', 0],
          },
        },
      });

      final pngBytes = _buildPng(
        itxtChunks: {'prompt': comfyGraph},
        rawUtf8TextChunks: {
          'parameters':
              '1girl, 蓝发少女\nSteps: 30, Lora hashes: "watercolor_dream: 9f8e7d6c"',
        },
        trailingBytes: const [0xDE, 0xAD, 0xBE, 0xEF],
      );

      // Old bug: NaiMetadataParser treated ComfyUI `prompt` JSON as raw NAI tags!
      expect(NaiMetadataParser.parseBytes(pngBytes), isNull);

      final result = ImageMetadataParser.parseBytes(pngBytes);
      expect(result, isNotNull);
      expect(result!.source, TagSource.comfyuiMetadata);
      expect(result.modelName, 'illustriousXL_v2');
      expect(result.displayPrompt, '1girl, 蓝发少女, starlight, watercolor');
      expect(result.displayNegativePrompt, 'bad hands, blurry');
      expect(result.metadata?['seed']?.toString(), '424242');
      expect(result.metadata?['steps']?.toString(), '30');
      expect(result.metadata?['scale']?.toString(), '6.5');
      expect(result.metadata?['sampler'], 'dpmpp_2m_sde');
      expect(result.metadata?['noise_schedule'], 'karras');
      expect(result.metadata?['width']?.toString(), '1024');
      expect(result.metadata?['height']?.toString(), '1536');

      // Infra LCM LoRA filtered out; real LoRA gets hash merged from parameters
      expect(result.loras, hasLength(1));
      expect(result.loras.first.name, 'watercolor_dream');
      expect(result.loras.first.weight, closeTo(0.85, 1e-6));
      expect(result.loras.first.clipWeight, closeTo(0.7, 1e-6));
      expect(result.loras.first.hash, '9f8e7d6c');
    });
  });

  group('ImageMetadataParser - SD WebUI, UTF-8/UTF-16 EXIF, zTXt, SwarmUI', () {
    test('decodes UTF-8 Chinese inside PNG tEXt without Latin-1 Mojibake', () {
      const sdParams =
          '1girl, 蓝发, 星空之下, <lora:anime_style:0.8:0.6>, masterpiece\n'
          'Negative prompt: 模糊, lowres\n'
          'Steps: 28, Sampler: Euler a, CFG scale: 7, Seed: 42, '
          'Size: 832x1216, Model: illustrious_v1, '
          'Lora hashes: "anime_style: 1234abcd"';
      final pngBytes = _buildPng(rawUtf8TextChunks: {'parameters': sdParams});

      final result = ImageMetadataParser.parseBytes(pngBytes);
      expect(result, isNotNull);
      expect(result!.source, TagSource.sdMetadata);
      expect(result.displayPrompt, contains('蓝发'));
      expect(result.displayPrompt, contains('星空之下'));
      expect(result.displayPrompt, isNot(contains('<lora:')));
      expect(result.displayNegativePrompt, '模糊, lowres');
      expect(result.modelName, 'illustrious_v1');
      expect(result.loras, hasLength(1));
      expect(result.loras.first.name, 'anime_style');
      expect(result.loras.first.weight, closeTo(0.8, 1e-6));
      expect(result.loras.first.clipWeight, closeTo(0.6, 1e-6));
      expect(result.loras.first.hash, '1234abcd');
    });

    test('decodes Chinese-first EXIF UserComment across UTF-16LE, UTF-16BE, UTF-8, and null-header with preceding XMP APP1',
        () {
      const text = '少女, 星空, 白色连衣裙\nNegative prompt: 崩坏, 模糊\n'
          'Steps: 20, Sampler: DPM++ 2M, CFG scale: 6, Seed: 777, Size: 896x1152';

      final cases = <String, Uint8List>{
        'UNICODE+UTF-16LE (no BOM)': Uint8List.fromList([
          ...ascii.encode('UNICODE\x00'),
          ..._encodeUtf16(text, bigEndian: false),
        ]),
        'UNICODE+UTF-16BE (no BOM)': Uint8List.fromList([
          ...ascii.encode('UNICODE\x00'),
          ..._encodeUtf16(text, bigEndian: true),
        ]),
        'UNICODE+UTF-16LE (with BOM)': Uint8List.fromList([
          ...ascii.encode('UNICODE\x00'),
          0xFF,
          0xFE,
          ..._encodeUtf16(text, bigEndian: false),
        ]),
        'UNICODE+UTF-8': Uint8List.fromList([
          ...ascii.encode('UNICODE\x00'),
          ...utf8.encode(text),
        ]),
        'Zero-8 header + UTF-8': Uint8List.fromList([
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          0,
          ...utf8.encode(text),
        ]),
      };

      for (final entry in cases.entries) {
        final tiff = _buildTiffWithUserComment(entry.value);
        final jpeg = _buildJpegWithXmpThenExif(tiff);
        final result = ImageMetadataParser.parseBytes(jpeg);
        expect(result, isNotNull, reason: 'Failed for ${entry.key}');
        expect(result!.source, TagSource.sdMetadata, reason: entry.key);
        expect(result.displayPrompt, '少女, 星空, 白色连衣裙', reason: entry.key);
        expect(result.displayNegativePrompt, '崩坏, 模糊', reason: entry.key);
        expect(result.metadata?['Steps'], '20', reason: entry.key);
        expect(result.metadata?['Seed'], '777', reason: entry.key);
      }
    });

    test('parses JPEG COM segment fallback', () {
      const text = '1girl, jpeg comment prompt\nSteps: 18, Seed: 99';
      final jpeg = _buildJpegWithCom(utf8.encode(text));
      final result = ImageMetadataParser.parseBytes(jpeg);
      expect(result, isNotNull);
      expect(result!.displayPrompt, '1girl, jpeg comment prompt');
      expect(result.metadata?['Seed'], '99');
    });

    test('parses compressed PNG zTXt and SwarmUI JSON parameters', () {
      final swarmJson = jsonEncode({
        'sui_image_params': {
          'prompt': '1girl, swarm ui forest',
          'negativeprompt': 'blurry',
          'model': 'flux1-dev',
          'steps': 24,
          'cfgscale': 3.5,
          'seed': 888,
          'width': 1024,
          'height': 1024,
          'sampler': 'euler',
          'scheduler': 'simple',
        },
      });
      final pngBytes = _buildPng(ztxtChunks: {'parameters': swarmJson});
      final result = ImageMetadataParser.parseBytes(pngBytes);
      expect(result, isNotNull);
      expect(result!.source, TagSource.sdMetadata);
      expect(result.modelName, 'flux1-dev');
      expect(result.displayPrompt, '1girl, swarm ui forest');
      expect(result.displayNegativePrompt, 'blurry');
      expect(result.metadata?['seed'], 888);
      expect(result.metadata?['steps'], 24);
    });

    test('ImageTagResult JSON roundtrip preserves extended metadata fields',
        () {
      const original = ImageTagResult(
        source: TagSource.comfyuiMetadata,
        general: [TagEntry(tag: '1girl', confidence: 1.0)],
        rawPrompt: '1girl, exact raw prompt',
        negativePrompt: 'lowres',
        modelName: 'test_checkpoint',
        loras: [
          ParsedLora(
            name: 'style_a',
            weight: 0.75,
            clipWeight: 0.5,
            hash: 'a1b2c3d4',
          ),
        ],
        vibes: [
          ParsedVibe(
            encoding: 'ENC',
            strength: 0.6,
            informationExtracted: 0.9,
          ),
        ],
        useCoords: false,
        varietyPlus: true,
        transparentBackground: true,
        straightAlpha: false,
        rawMetadata: '{"test": 1}',
      );

      final restored = ImageTagResult.fromJson(original.toJson());
      expect(restored, original);
      expect(restored.displayPrompt, '1girl, exact raw prompt');
    });
  });
}

// ── Test binary builders ──

Uint8List _buildPng({
  Map<String, String> textChunks = const {},
  Map<String, String> rawUtf8TextChunks = const {},
  Map<String, String> itxtChunks = const {},
  Map<String, String> ztxtChunks = const {},
  List<int> trailingBytes = const [],
}) {
  final base = img.encodePng(img.Image(width: 4, height: 4));
  // Insert chunks right before IEND (last 12 bytes of minimal PNG)
  final prefix = base.sublist(0, base.length - 12);
  final iend = base.sublist(base.length - 12);
  final out = BytesBuilder(copy: false)..add(prefix);

  void addChunk(String type, List<int> data) {
    final header = ByteData(4)..setUint32(0, data.length, Endian.big);
    out.add(header.buffer.asUint8List());
    final typeBytes = ascii.encode(type);
    out.add(typeBytes);
    out.add(data);
    // Compute dummy or real CRC; our parser tolerates CRC and standard readers
    // work best with a valid CRC32 too.
    final crcVal = _crc32([...typeBytes, ...data]);
    final crcBytes = ByteData(4)..setUint32(0, crcVal, Endian.big);
    out.add(crcBytes.buffer.asUint8List());
  }

  for (final e in textChunks.entries) {
    addChunk('tEXt', [...latin1.encode(e.key), 0, ...latin1.encode(e.value)]);
  }
  for (final e in rawUtf8TextChunks.entries) {
    addChunk('tEXt', [...ascii.encode(e.key), 0, ...utf8.encode(e.value)]);
  }
  for (final e in itxtChunks.entries) {
    addChunk('iTXt', [
      ...ascii.encode(e.key),
      0, // null after keyword
      0, // uncompressed
      0, // compression method
      0, // empty language tag + null
      0, // empty translated keyword + null
      ...utf8.encode(e.value),
    ]);
  }
  for (final e in ztxtChunks.entries) {
    final compressed = zlib.encode(utf8.encode(e.value));
    addChunk('zTXt', [
      ...ascii.encode(e.key),
      0,
      0, // deflate
      ...compressed,
    ]);
  }

  out.add(iend);
  if (trailingBytes.isNotEmpty) {
    out.add(trailingBytes);
  }
  return out.toBytes();
}

Uint8List _buildStealthAlphaPng(String jsonPayload) {
  final compressed = gzip.encode(utf8.encode(jsonPayload));
  final magic = ascii.encode('stealth_pngcomp');
  final bitLength = compressed.length * 8;
  final lenBytes = ByteData(4)..setUint32(0, bitLength, Endian.big);
  final raw = Uint8List.fromList([
    ...magic,
    ...lenBytes.buffer.asUint8List(),
    ...compressed,
  ]);
  final totalBits = raw.length * 8;
  const height = 64;
  final width = (totalBits / height).ceil() + 2;
  final image = img.Image(width: width, height: height, numChannels: 4);

  var bitIdx = 0;
  for (var x = 0; x < width; x++) {
    for (var y = 0; y < height; y++) {
      var bit = 0;
      if (bitIdx < totalBits) {
        final byte = raw[bitIdx >> 3];
        bit = (byte >> (7 - (bitIdx & 7))) & 1;
        bitIdx++;
      }
      image.setPixelRgba(x, y, 120, 140, 160, 254 | bit);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

Uint8List _encodeUtf16(String text, {required bool bigEndian}) {
  final out = Uint8List(text.length * 2);
  final bd = ByteData.sublistView(out);
  for (var i = 0; i < text.length; i++) {
    bd.setUint16(i * 2, text.codeUnitAt(i),
        bigEndian ? Endian.big : Endian.little);
  }
  return out;
}

Uint8List _buildTiffWithUserComment(Uint8List userCommentBytes) {
  // Little-endian TIFF:
  // 0..7: Header ('II', 42, ifd0Offset = 8)
  // 8..25: IFD0 (1 entry: ExifIFD 0x8769 -> offset 26; nextIfd = 0)
  // 26..43: ExifIFD (1 entry: UserComment 0x9286 -> offset 44; nextIfd = 0)
  // 44..: userCommentBytes
  const headerSize = 8;
  const ifd0Size = 2 + 12 + 4;
  const exifIfdOffset = headerSize + ifd0Size;
  const exifIfdSize = 2 + 12 + 4;
  const dataOffset = exifIfdOffset + exifIfdSize;

  final bytes = Uint8List(dataOffset + userCommentBytes.length);
  final bd = ByteData.sublistView(bytes);
  bytes[0] = 0x49; // 'I'
  bytes[1] = 0x49; // 'I'
  bd.setUint16(2, 42, Endian.little);
  bd.setUint32(4, headerSize, Endian.little);

  // IFD0
  bd.setUint16(8, 1, Endian.little);
  bd.setUint16(10, 0x8769, Endian.little); // ExifIFDPointer
  bd.setUint16(12, 4, Endian.little); // LONG
  bd.setUint32(14, 1, Endian.little);
  bd.setUint32(18, exifIfdOffset, Endian.little);
  bd.setUint32(22, 0, Endian.little);

  // ExifIFD
  bd.setUint16(exifIfdOffset, 1, Endian.little);
  bd.setUint16(exifIfdOffset + 2, 0x9286, Endian.little); // UserComment
  bd.setUint16(exifIfdOffset + 4, 7, Endian.little); // UNDEFINED
  bd.setUint32(exifIfdOffset + 6, userCommentBytes.length, Endian.little);
  bd.setUint32(exifIfdOffset + 10, dataOffset, Endian.little);
  bd.setUint32(exifIfdOffset + 14, 0, Endian.little);

  bytes.setRange(dataOffset, bytes.length, userCommentBytes);
  return bytes;
}

Uint8List _buildJpegWithXmpThenExif(Uint8List tiffBytes) {
  final out = BytesBuilder(copy: false);
  // SOI
  out.add([0xFF, 0xD8]);
  // APP1 #1: XMP
  final xmpPayload = utf8.encode('http://ns.adobe.com/xap/1.0/\x00<x:xmpmeta/>');
  final xmpLen = ByteData(2)..setUint16(0, xmpPayload.length + 2, Endian.big);
  out.add([0xFF, 0xE1]);
  out.add(xmpLen.buffer.asUint8List());
  out.add(xmpPayload);
  // APP1 #2: Exif
  final exifPayload = Uint8List.fromList([
    ...ascii.encode('Exif\x00\x00'),
    ...tiffBytes,
  ]);
  final exifLen = ByteData(2)..setUint16(0, exifPayload.length + 2, Endian.big);
  out.add([0xFF, 0xE1]);
  out.add(exifLen.buffer.asUint8List());
  out.add(exifPayload);
  // EOI
  out.add([0xFF, 0xD9]);
  return out.toBytes();
}

Uint8List _buildJpegWithCom(List<int> comBytes) {
  final out = BytesBuilder(copy: false);
  out.add([0xFF, 0xD8]);
  final len = ByteData(2)..setUint16(0, comBytes.length + 2, Endian.big);
  out.add([0xFF, 0xFE]);
  out.add(len.buffer.asUint8List());
  out.add(comBytes);
  out.add([0xFF, 0xD9]);
  return out.toBytes();
}

Uint8List _buildWebpWithExif(Uint8List tiffBytes) {
  final exifData = Uint8List.fromList([
    ...ascii.encode('Exif\x00\x00'),
    ...tiffBytes,
  ]);
  final paddedExifLen = exifData.length + (exifData.length.isOdd ? 1 : 0);
  final riffPayloadSize = 4 + 8 + paddedExifLen;
  final out = BytesBuilder(copy: false);
  out.add(ascii.encode('RIFF'));
  final riffLen = ByteData(4)..setUint32(0, riffPayloadSize, Endian.little);
  out.add(riffLen.buffer.asUint8List());
  out.add(ascii.encode('WEBP'));
  out.add(ascii.encode('EXIF'));
  final chunkLen = ByteData(4)..setUint32(0, exifData.length, Endian.little);
  out.add(chunkLen.buffer.asUint8List());
  out.add(exifData);
  if (exifData.length.isOdd) out.addByte(0);
  return out.toBytes();
}

int _crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
    }
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}
