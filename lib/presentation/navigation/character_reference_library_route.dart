import 'package:flutter/cupertino.dart';
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/data/datasources/local/catalog_reference_workspace_file.dart';
import 'package:nai_huishi/data/repositories/character_reference_catalog_repository.dart';
import 'package:nai_huishi/domain/entities/character_reference_asset.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/presentation/navigation/studio_page_route.dart';
import 'package:nai_huishi/presentation/pages/character_reference_library_page.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/studio_alert_dialog.dart';

Future<bool> openCharacterReferenceLibrary(
  BuildContext context,
  GenerationViewModel workspace, {
  bool selectPrecise = false,
}) async {
  final applied = await Navigator.of(context, rootNavigator: true)
      .push(studioPageRoute<bool>(
    context: context,
    name: '/character-reference-library',
    builder: (libraryContext) => ListenableBuilder(
      listenable: workspace,
      builder: (_, __) {
        final supportsPrecise = !workspace.isNonNovelAiProvider &&
            workspace.supportsPreciseReferences;
        final supportsVibe = !selectPrecise &&
            !workspace.isNonNovelAiProvider &&
            workspace.supportsVibeReferences;
        final pickerUnavailable = selectPrecise
            ? _referenceUnavailableReason(workspace, ReferenceMode.precise)
            : null;
        final canSelectPrecise = selectPrecise && pickerUnavailable == null;
        return CharacterReferenceLibraryPage(
          repository: sl<CharacterReferenceCatalogRepository>(),
          startOnSaved: selectPrecise,
          maxPreciseSelection: selectPrecise
              ? canSelectPrecise
                  ? GenerationViewModel.maxPreciseReferences -
                      workspace.preciseReferences.length
                  : 0
              : null,
          onApplyPreciseSelection: canSelectPrecise
              ? (references) =>
                  _applyPreciseReferences(libraryContext, workspace, references)
              : null,
          onApplyPrecise: supportsPrecise && pickerUnavailable == null
              ? (reference) => _applyPreciseReferences(
                  libraryContext, workspace, [reference])
              : null,
          onApplyVibe: supportsVibe
              ? (reference) =>
                  _applyVibeReference(libraryContext, workspace, reference.path)
              : null,
          applyUnavailableReason: selectPrecise
              ? pickerUnavailable
              : !supportsPrecise && !supportsVibe
                  ? '当前模型或渠道不支持角色精确参考和氛围转移。仍可保存参考图。'
                  : null,
        );
      },
    ),
  ));
  return applied == true;
}

Future<bool> confirmReferenceModeSwitch(
  BuildContext context,
  GenerationViewModel workspace,
  ReferenceMode target,
) async {
  final current = workspace.referenceMode;
  if (current == target) return true;
  final hasCurrentReferences = current == ReferenceMode.vibe
      ? workspace.vibeReferences.isNotEmpty
      : workspace.preciseReferences.isNotEmpty;
  if (!hasCurrentReferences) return true;

  final targetLabel = target == ReferenceMode.vibe ? '氛围转移' : '角色精确参考';
  final currentLabel = current == ReferenceMode.vibe ? '氛围参考图' : '角色精确参考图';
  final confirmed = await showStudioAlertDialog<bool>(
    context: context,
    builder: (dialogContext) => StudioAlertDialog(
      title: Text('切换为$targetLabel？'),
      content: Text('切换后会清空当前的$currentLabel。'),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('清空并切换'),
        ),
      ],
    ),
  );
  return confirmed == true && context.mounted;
}

Future<bool> _applyPreciseReferences(
  BuildContext context,
  GenerationViewModel workspace,
  List<SavedCharacterReference> references,
) async {
  if (references.isEmpty) return false;
  const mode = ReferenceMode.precise;
  _checkWorkspaceAvailability(workspace, mode, count: references.length);
  if (!await confirmReferenceModeSwitch(context, workspace, mode) ||
      !context.mounted) {
    return false;
  }

  final paths = await copyCatalogReferencesToWorkspace(
    references.map((reference) => reference.path),
    existingPaths: workspace.preciseReferences.map((item) => item.path).toSet(),
  );
  if (!context.mounted) return false;
  _checkWorkspaceAvailability(workspace, mode, count: references.length);
  if (workspace.preciseReferences.any((item) => paths.contains(item.path))) {
    throw StateError('工作台已添加所选图片中的角色精确参考图。');
  }
  return workspace.addPreciseReferences(
    paths,
    referenceType: 'character',
  );
}

Future<bool> _applyVibeReference(
  BuildContext context,
  GenerationViewModel workspace,
  String sourcePath,
) async {
  const mode = ReferenceMode.vibe;
  _checkWorkspaceAvailability(workspace, mode);
  if (!await confirmReferenceModeSwitch(context, workspace, mode) ||
      !context.mounted) {
    return false;
  }

  final path = await copyCatalogReferenceToWorkspace(sourcePath);
  if (!context.mounted) return false;
  _checkWorkspaceAvailability(workspace, mode);
  if (workspace.vibeReferences.any((reference) => reference.path == path)) {
    throw StateError('工作台已添加这张氛围参考图。');
  }
  return await workspace.addVibeReferences([path]) > 0;
}

void _checkWorkspaceAvailability(
  GenerationViewModel workspace,
  ReferenceMode mode, {
  int count = 1,
}) {
  final reason = _referenceUnavailableReason(workspace, mode, count: count);
  if (reason != null) throw StateError(reason);
}

String? _referenceUnavailableReason(
  GenerationViewModel workspace,
  ReferenceMode mode, {
  int count = 1,
}) {
  if (workspace.isGenerating || workspace.isProcessingImage) {
    return '工作台正在处理图片，请完成后再添加参考图。';
  }
  final supported = mode == ReferenceMode.precise
      ? workspace.supportsPreciseReferences
      : workspace.supportsVibeReferences;
  if (workspace.isNonNovelAiProvider || !supported) {
    return '当前模型或渠道不支持此参考方式。';
  }
  if (mode == ReferenceMode.precise &&
      workspace.preciseReferences.length + count >
          GenerationViewModel.maxPreciseReferences) {
    return '工作台最多支持 ${GenerationViewModel.maxPreciseReferences} 张角色精确参考图。';
  }
  if (mode == ReferenceMode.vibe &&
      workspace.vibeReferences.length >= workspace.maxVibeReferences) {
    return '当前渠道最多支持 ${workspace.maxVibeReferences} 张氛围参考图。';
  }
  return null;
}
