import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:nai_huishi/core/utils/image_utils.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// The draft and generation history must keep the image after library removal.
Future<String> copyCatalogReferenceToWorkspace(String sourcePath) async =>
    (await copyCatalogReferencesToWorkspace([sourcePath])).single;

Future<List<String>> copyCatalogReferencesToWorkspace(
  Iterable<String> sourcePaths, {
  Set<String> existingPaths = const {},
}) async {
  const uuid = Uuid();
  final directory = await ImageUtils.getImageDirectory();
  final sourcesByTarget = <String, File>{};
  for (final sourcePath in sourcePaths) {
    final source = File(sourcePath);
    final sourceExtension = p.extension(sourcePath).toLowerCase();
    final extension = sourceExtension == '.jpeg' ? '.jpg' : sourceExtension;
    if (!const {'.png', '.jpg', '.webp'}.contains(extension)) {
      throw const FormatException('参考图格式不受支持。');
    }
    final checksum = await sha256.bind(source.openRead()).first;
    final id = uuid.v5(Namespace.url.value, 'nai-huishi:reference:$checksum');
    final targetPath = p.join(directory.path, '$id$extension');
    if (sourcesByTarget.containsKey(targetPath)) {
      throw StateError('所选图片中有重复的参考图。');
    }
    if (existingPaths.contains(targetPath)) {
      throw StateError('工作台已添加所选图片中的参考图。');
    }
    sourcesByTarget[targetPath] = source;
  }

  for (final entry in sourcesByTarget.entries) {
    await _copyReference(entry.value, File(entry.key));
  }
  return sourcesByTarget.keys.toList(growable: false);
}

Future<void> _copyReference(File source, File target) async {
  if (await target.exists()) return;

  final staging = File(p.join(target.parent.path, '${const Uuid().v4()}.part'));
  try {
    await source.copy(staging.path);
    try {
      await staging.rename(target.path);
    } on FileSystemException {
      if (!await target.exists()) rethrow;
    }
  } finally {
    if (await staging.exists()) await staging.delete();
  }
}
