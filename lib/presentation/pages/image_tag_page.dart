import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/domain/entities/image_tag_result.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/navigation/studio_page_route.dart';
import 'package:nai_huishi/presentation/pages/image_metadata_editor_page.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/image_tag_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/vibe_encoding_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/floating_toast.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';
import 'package:nai_huishi/presentation/widgets/image_tag_workspace.dart';
import 'package:nai_huishi/presentation/widgets/studio_scaffold.dart';

/// 图片解析页面：导入图片 → 原图元数据解析 / WD-Tagger 识别 → 直接查看并复用元数据
class ImageTagPage extends StatefulWidget {
  final VoidCallback? onNavigateToGenerate;

  const ImageTagPage({super.key, this.onNavigateToGenerate});

  @override
  State<ImageTagPage> createState() => _ImageTagPageState();
}

class _ImageTagPageState extends State<ImageTagPage> {
  static const _metadataLabels = <String, String>{
    'Model': '模型',
    'model': '模型',
    'Model hash': '模型哈希',
    'seed': '随机种子',
    'Seed': '随机种子',
    'steps': '迭代步数',
    'step': '迭代步数',
    'Steps': '迭代步数',
    'sampler': '采样器',
    'Sampler': '采样器',
    'Schedule type': '调度类型',
    'scale': '引导比例 (CFG)',
    'CFG scale': '引导比例 (CFG)',
    'cfg_rescale': '引导重缩放',
    'noise_schedule': '噪声调度',
    'width': '宽度',
    'height': '高度',
    'Size': '分辨率',
    'Clip skip': 'Clip Skip',
    'Denoising strength': '重绘幅度',
    'Source': '来源',
    'Software': '生成软件',
    'Lora hashes': 'LoRA 哈希',
  };

  late final ImageTagViewModel _vm;
  final ImagePicker _picker = ImagePicker();
  bool _rawExpanded = false;
  String? _lastResultIdentity;

  @override
  void initState() {
    super.initState();
    _vm = sl<ImageTagViewModel>();
    _vm.addListener(_onChanged);
    _vm.loadCache();
  }

  @override
  void dispose() {
    _vm.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (!mounted) return;
    final identity =
        '${_vm.imagePath ?? ''}|${_vm.result?.source.name ?? ''}|${_vm.result?.rawMetadata?.hashCode ?? 0}';
    if (identity != _lastResultIdentity) {
      _lastResultIdentity = identity;
      _rawExpanded = false;
    }
    setState(() {});
  }

  Future<void> _pickImage() async {
    if (_vm.isAnalyzing) return;
    final picked = await _picker.pickImage(source: ImageSource.gallery);
    if (picked == null) return;
    await _vm.setImagePath(picked.path);
  }

  Future<void> _analyze() async {
    if (_vm.imagePath == null) {
      showFloatingToast(context, '请先选择图片', icon: CupertinoIcons.photo);
      return;
    }
    await _vm.analyze();
    if (!mounted) return;
    if (_vm.error != null) {
      showFloatingToast(
        context,
        _vm.error!,
        icon: CupertinoIcons.exclamationmark_circle,
      );
    } else if (_vm.result != null) {
      showFloatingToast(context, '解析完成', icon: CupertinoIcons.checkmark_circle);
    }
  }

  void _openMetadataEditor({bool strip = false}) {
    if (_vm.isAnalyzing) return;
    Navigator.of(context).push(
      studioPageRoute<void>(
        context: context,
        name: '/image-metadata-editor',
        builder: (_) => ImageMetadataEditorPage(
          initialImagePath: _vm.imagePath,
          initialStripMetadata: strip,
        ),
      ),
    );
  }

  Future<void> _copyText(String text, {String label = '已复制'}) async {
    if (text.trim().isEmpty) {
      showFloatingToast(
        context,
        '没有可复制的内容',
        icon: CupertinoIcons.exclamationmark_circle,
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    showFloatingToast(context, label, icon: CupertinoIcons.doc_on_doc);
  }

  Future<void> _copyAllMetadata() async {
    final r = _vm.result;
    if (r == null) return;
    final parts = <String>[];
    final sourceTitle = _sourceInfo(r.source).label;
    final headerLine = r.modelName?.trim().isNotEmpty == true
        ? '【来源】$sourceTitle · ${r.modelName!.trim()}'
        : '【来源】$sourceTitle';
    parts.add(headerLine);

    final positive = r.displayPrompt;
    final negative = r.displayNegativePrompt;
    if (positive.isNotEmpty) {
      parts.add('【正向提示词】\n$positive');
    }
    if (negative.isNotEmpty) {
      parts.add('【负向提示词】\n$negative');
    }
    if (r.character.isNotEmpty) {
      final wdChars = r.character.map((t) => t.tag).join(', ');
      if (wdChars.isNotEmpty) {
        parts.add('【识别角色】\n$wdChars');
      }
    }
    for (final entry in (r.characters ?? const <CharacterSpec>[]).indexed) {
      final character = entry.$2;
      if (character.prompt.trim().isNotEmpty) {
        parts.add('【角色 ${entry.$1 + 1}】\n${character.prompt.trim()}');
      }
      if (character.uc?.trim().isNotEmpty == true) {
        parts.add('【角色 ${entry.$1 + 1} 负向】\n${character.uc!.trim()}');
      }
    }
    if (r.loras.isNotEmpty) {
      final loraLines = r.loras
          .map((l) => l.clipWeight != null && l.clipWeight != l.weight
              ? '${l.name} (${_fmtNum(l.weight)} / clip ${_fmtNum(l.clipWeight!)})'
              : '${l.name} (${_fmtNum(l.weight)})')
          .join('\n');
      parts.add('【LoRA】\n$loraLines');
    }
    final params = _collectParameterItems(r);
    if (params.isNotEmpty) {
      parts.add(
        '【生成参数】\n${params.map((p) => '${p.label}: ${p.value}').join('\n')}',
      );
    }

    if (parts.length <= 1) {
      showFloatingToast(
        context,
        '没有可复制的元数据',
        icon: CupertinoIcons.exclamationmark_circle,
      );
      return;
    }
    await _copyText(parts.join('\n\n'), label: '已复制全部元数据');
  }

  Future<void> _importToGenerate() async {
    final r = _vm.result;
    if (r == null) return;
    final positive = r.displayPrompt;
    final negative = r.displayNegativePrompt;

    List<String>? charPrompts;
    List<String>? charNegatives;
    if (r.characters != null && r.characters!.isNotEmpty) {
      charPrompts = r.characters!.map((c) => c.prompt).toList();
      charNegatives = r.characters!.map((c) => c.uc ?? '').toList();
    }

    final genVm = sl<GenerationViewModel>();
    await genVm.replaceAll(
      positive: positive,
      negative: negative,
      characterPrompts: charPrompts,
      characterNegatives: charNegatives,
    );

    if (!mounted) return;
    showFloatingToast(context, '已导入文生图', icon: CupertinoIcons.checkmark_circle);
    widget.onNavigateToGenerate?.call();
  }

  Future<void> _saveVibeEncodings(List<String> encodings) async {
    final sourceImagePath = _vm.imagePath;
    if (sourceImagePath == null || sourceImagePath.isEmpty) {
      showFloatingToast(context, '请先选择图片', icon: CupertinoIcons.photo);
      return;
    }
    if (encodings.isEmpty) return;
    final fileName = sourceImagePath.replaceAll('\\', '/').split('/').last;
    final dot = fileName.lastIndexOf('.');
    final titlePrefix = dot > 0 ? fileName.substring(0, dot) : fileName;
    try {
      final viewModel = sl<VibeEncodingViewModel>();
      final created = await viewModel.createManyFromEncodings(
        titlePrefix: titlePrefix,
        sourceImagePath: sourceImagePath,
        encodedVibes: encodings,
      );
      if (!mounted) return;
      showFloatingToast(
        context,
        '已保存 ${created.length} 个氛围编码',
        icon: CupertinoIcons.checkmark_circle_fill,
      );
    } catch (e) {
      if (!mounted) return;
      showFloatingToast(
        context,
        '保存氛围编码失败：$e',
        icon: CupertinoIcons.exclamationmark_circle,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return StudioScaffold(
      appBar: AppBar(
        title: const Text('图片解析'),
        actions: [
          IconButton(
            tooltip: '修改原图数据',
            icon: const Icon(CupertinoIcons.pencil_circle, size: 22),
            onPressed: _vm.isAnalyzing ? null : _openMetadataEditor,
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 36),
          children: [
            ImageTagWorkspace(
              imagePath: _vm.imagePath,
              busy: _vm.isAnalyzing,
              onPickImage: _pickImage,
            ),
            if (_vm.imagePath != null) ...[
              const SizedBox(height: 14),
              _buildMetadataActions(),
            ],
            const SizedBox(height: 18),
            _buildModeSelector(),
            if (_vm.mode == TagAnalysisMode.wdTagger) ...[
              const SizedBox(height: 14),
              _buildWdSettings(),
            ],
            const SizedBox(height: 18),
            _buildAnalyzeButton(),
            if (_vm.error != null) ...[
              const SizedBox(height: 14),
              _buildError(),
            ],
            if (_vm.result != null) ...[
              const SizedBox(height: 22),
              _buildResultSection(_vm.result!),
            ],
          ],
        ),
      ),
    );
  }

  // ── 原图元数据编辑操作栏 ──
  Widget _buildMetadataActions() {
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('image-tag-edit-metadata'),
                onPressed: _vm.isAnalyzing ? null : _openMetadataEditor,
                icon: const Icon(CupertinoIcons.pencil, size: 17),
                label: const Text('修改原图数据'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('image-tag-strip-metadata'),
                onPressed: _vm.isAnalyzing
                    ? null
                    : () => _openMetadataEditor(strip: true),
                icon: const Icon(Icons.cleaning_services_outlined, size: 17),
                label: const Text('抹去原图数据'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(left: 2),
          child: Text(
            '编辑 PNG 内的提示词等数据，另存副本并保留原文件。',
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }

  // ── 分析方式 ──
  Widget _buildModeSelector() {
    final glass = FrostedTheme.of(context);
    final isMetadataSelected = _vm.mode != TagAnalysisMode.wdTagger;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeading('分析方式', const Color(0xFF59B8C9)),
        FrostedSurface(
          radius: 18,
          shadows: FrostedSurface.cardShadows(context),
          topHighlight: true,
          child: Column(
            children: [
              _modeTile(
                selected: isMetadataSelected,
                title: '原图元数据解析',
                desc: '自动识别 NovelAI / SD WebUI / ComfyUI，支持 PNG、JPEG、WebP 与隐写',
                onTap: _vm.isAnalyzing
                    ? null
                    : () => _vm.setMode(TagAnalysisMode.naiMetadata),
              ),
              Divider(
                height: 1,
                thickness: 0.7,
                indent: 52,
                color: glass.border,
              ),
              _modeTile(
                selected: !isMetadataSelected,
                title: 'WD-Tagger 识别',
                desc: '通过在线 AI 模型识别图片标签（SwinV2 v3）',
                onTap: _vm.isAnalyzing
                    ? null
                    : () => _vm.setMode(TagAnalysisMode.wdTagger),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _modeTile({
    required bool selected,
    required String title,
    required String desc,
    required VoidCallback? onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    final primary = colors.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        child: Row(
          children: [
            Icon(
              selected
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.circle,
              size: 21,
              color: selected
                  ? primary
                  : colors.onSurfaceVariant.withValues(alpha: 0.42),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    desc,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.35,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── WD-Tagger 设置 ──
  Widget _buildWdSettings() {
    final colors = Theme.of(context).colorScheme;
    final primary = colors.primary;
    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      shadows: FrostedSurface.cardShadows(context, subtle: true),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.cloud, size: 16, color: primary),
              const SizedBox(width: 8),
              Text(
                'SwinV2 v3（在线分析）',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '通过 Hugging Face Space 在线推理，无需下载模型',
            style: TextStyle(
              fontSize: 11.5,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              const Text(
                '通用阈值',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                _vm.generalThreshold.toStringAsFixed(2),
                style: TextStyle(
                  fontSize: 13,
                  color: primary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Slider(
            value: _vm.generalThreshold,
            min: 0.1,
            max: 0.9,
            divisions: 80,
            onChanged:
                _vm.isAnalyzing ? null : (v) => _vm.setGeneralThreshold(v),
          ),
          Row(
            children: [
              const Text(
                '角色阈值',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                _vm.characterThreshold.toStringAsFixed(2),
                style: TextStyle(
                  fontSize: 13,
                  color: primary,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Slider(
            value: _vm.characterThreshold,
            min: 0.1,
            max: 0.99,
            divisions: 89,
            onChanged:
                _vm.isAnalyzing ? null : (v) => _vm.setCharacterThreshold(v),
          ),
        ],
      ),
    );
  }

  // ── 开始分析按钮 ──
  Widget _buildAnalyzeButton() {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        boxShadow: FrostedSurface.cardShadows(context, subtle: true),
      ),
      child: SizedBox(
        width: double.infinity,
        height: 50,
        child: FilledButton(
          style: FilledButton.styleFrom(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          onPressed: _vm.isAnalyzing ? null : _analyze,
          child: _vm.isAnalyzing
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.onPrimary,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      '解析中...',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                )
              : const Text(
                  '开始分析',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
        ),
      ),
    );
  }

  Widget _buildError() {
    final colors = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: colors.error.withValues(alpha: isDark ? 0.15 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: colors.error.withValues(alpha: isDark ? 0.35 : 0.25),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            CupertinoIcons.exclamationmark_circle,
            size: 17,
            color: colors.error,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              _vm.error ?? '',
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: colors.error,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── 解析结果区（直接展示元数据卡片，无单 tag 选择）──
  Widget _buildResultSection(ImageTagResult r) {
    final paramItems = _collectParameterItems(r);
    final rawText = _resolveRawMetadata(r);
    final hasVibes = r.vibes.isNotEmpty || r.vibeEncodings.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHeading('元数据结果', _sourceInfo(r.source).accent),
        _buildOverviewCard(r),
        if (r.displayPrompt.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildPromptCard(r),
        ],
        if (r.displayNegativePrompt.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildNegativePromptCard(r),
        ],
        if (r.characters != null && r.characters!.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildMultiCharacterCard(r),
        ],
        if (r.character.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildWdCharacterCard(r),
        ],
        if (paramItems.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildParametersCard(paramItems),
        ],
        if (r.loras.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildLorasCard(r.loras),
        ],
        if (hasVibes) ...[
          const SizedBox(height: 14),
          _buildVibesCard(r),
        ],
        if (rawText != null && rawText.isNotEmpty) ...[
          const SizedBox(height: 14),
          _buildRawMetadataCard(rawText),
        ],
        const SizedBox(height: 18),
        _buildBottomActions(),
      ],
    );
  }

  // ── 1. 来源与模型概览卡 ──
  Widget _buildOverviewCard(ImageTagResult r) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = glass.appearanceMode == AppearanceMode.dark;
    final info = _sourceInfo(r.source);
    final modelText = r.modelName?.trim().isNotEmpty == true
        ? r.modelName!.trim()
        : r.metadata?['Model']?.toString().trim() ??
            r.metadata?['Source']?.toString().trim();

    final badges = <String>[];
    final resolution = _resolveResolution(r);
    if (resolution != null) badges.add(resolution);
    final fileSize = _readFileSizeLabel(_vm.imagePath);
    if (fileSize != null) badges.add(fileSize);
    if (r.characters != null && r.characters!.isNotEmpty) {
      badges.add('${r.characters!.length} 个角色');
    }
    if (r.loras.isNotEmpty) {
      badges.add('${r.loras.length} 个 LoRA');
    }
    final vibeCount =
        r.vibes.isNotEmpty ? r.vibes.length : r.vibeEncodings.length;
    if (vibeCount > 0) {
      badges.add('$vibeCount 个氛围');
    }
    if (r.transparentBackground == true) {
      badges.add('透明背景');
    }

    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: info.accent.withValues(alpha: isDark ? 0.18 : 0.13),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: info.accent.withValues(alpha: isDark ? 0.38 : 0.28),
                    width: 0.9,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      info.icon,
                      size: 13,
                      color: isDark
                          ? Color.lerp(colors.onSurface, info.accent, 0.55)!
                          : info.accent,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      info.label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isDark
                            ? Color.lerp(colors.onSurface, info.accent, 0.45)!
                            : info.accent,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              _miniBtn(
                icon: CupertinoIcons.doc_on_doc,
                label: '复制全部',
                onTap: _copyAllMetadata,
              ),
            ],
          ),
          if (modelText != null && modelText.isNotEmpty) ...[
            const SizedBox(height: 10),
            SelectableText(
              modelText,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.3,
                color: colors.onSurface,
              ),
            ),
          ],
          if (badges.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final badge in badges)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: glass.field,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: glass.border, width: 0.75),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ── 2. 正向提示词 / 识别标签卡 ──
  Widget _buildPromptCard(ImageTagResult r) {
    final colors = Theme.of(context).colorScheme;
    final title = r.source == TagSource.wdTagger ? '识别标签' : '正向提示词';
    final promptText = r.displayPrompt;
    final translatedText = _formatTranslatedSummary(r);

    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.text_alignleft,
                size: 15,
                color: colors.primary,
              ),
              const SizedBox(width: 7),
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              if (r.general.isNotEmpty) ...[
                const SizedBox(width: 7),
                Text(
                  '${r.general.length} 项',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              const Spacer(),
              if (_vm.tagTranslations.isEmpty &&
                  !_vm.isTranslating &&
                  r.general.isNotEmpty) ...[
                _miniBtn(
                  icon: CupertinoIcons.globe,
                  label: '翻译',
                  onTap: _vm.translateTags,
                ),
                const SizedBox(width: 6),
              ],
              _miniBtn(
                icon: CupertinoIcons.doc_on_doc,
                label: '复制',
                onTap: () => _copyText(promptText, label: '已复制$title'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _insetTextBox(promptText),
          if (_vm.isTranslating) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 8),
                Text(
                  '正在翻译中文释义...',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
          if (translatedText != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '中文释义对照',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                _miniBtn(
                  icon: CupertinoIcons.doc_on_doc,
                  label: '复制译文',
                  onTap: () => _copyText(translatedText, label: '已复制中文释义'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            _insetTextBox(translatedText, muted: true),
          ],
        ],
      ),
    );
  }

  // ── 3. 负向提示词卡 ──
  Widget _buildNegativePromptCard(ImageTagResult r) {
    final colors = Theme.of(context).colorScheme;
    final negativeText = r.displayNegativePrompt;
    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.minus_circle,
                size: 15,
                color: colors.error.withValues(alpha: 0.85),
              ),
              const SizedBox(width: 7),
              Text(
                '负向提示词',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              const Spacer(),
              _miniBtn(
                icon: CupertinoIcons.doc_on_doc,
                label: '复制',
                onTap: () => _copyText(negativeText, label: '已复制负向提示词'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _insetTextBox(
            negativeText,
            borderTint: colors.error.withValues(alpha: 0.24),
          ),
        ],
      ),
    );
  }

  // ── 4. 多角色提示词卡（NovelAI V4 / V4.5 / V5）──
  Widget _buildMultiCharacterCard(ImageTagResult r) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final chars = r.characters!;

    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.person_2, size: 15, color: colors.primary),
              const SizedBox(width: 7),
              Text(
                '角色提示词',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                '${chars.length} 个',
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (r.useCoords != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: glass.field,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: glass.border, width: 0.7),
                  ),
                  child: Text(
                    r.useCoords! ? '指定坐标' : 'AI 自动构图',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          for (int i = 0; i < chars.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            _buildCharacterCardItem(i + 1, chars[i], r.useCoords),
          ],
        ],
      ),
    );
  }

  Widget _buildCharacterCardItem(
    int idx,
    CharacterSpec character,
    bool? useCoords,
  ) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final showCoords = useCoords != false &&
        character.centerX != null &&
        character.centerY != null;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: glass.field,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: glass.border, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '角色 $idx',
                style: TextStyle(
                  fontSize: 13,
                  color: colors.primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (showCoords) ...[
                const SizedBox(width: 8),
                Text(
                  '(${character.centerX!.toStringAsFixed(2)}, ${character.centerY!.toStringAsFixed(2)})',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: colors.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              const Spacer(),
              _miniBtn(
                icon: CupertinoIcons.doc_on_doc,
                label: '复制',
                onTap: () => _copyText(
                  character.prompt,
                  label: '已复制角色 $idx 提示词',
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SelectableText(
            character.prompt,
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: colors.onSurface,
            ),
          ),
          if (character.uc != null && character.uc!.trim().isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Divider(height: 1, thickness: 0.7, color: glass.border),
            ),
            Row(
              children: [
                Text(
                  '角色负向',
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.error.withValues(alpha: 0.85),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                _miniBtn(
                  icon: CupertinoIcons.doc_on_doc,
                  label: '复制',
                  onTap: () => _copyText(
                    character.uc!,
                    label: '已复制角色 $idx 负向',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            SelectableText(
              character.uc!,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── 5. WD-Tagger 角色识别卡（直接文本展示）──
  Widget _buildWdCharacterCard(ImageTagResult r) {
    final colors = Theme.of(context).colorScheme;
    final rawTags = r.character.map((t) => t.tag).join(', ');
    final displayText = r.character
        .map((t) => t.confidence < 1.0
            ? '${t.tag} (${(t.confidence * 100).round()}%)'
            : t.tag)
        .join(', ');
    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.person_crop_circle,
                  size: 15, color: colors.primary),
              const SizedBox(width: 7),
              Text(
                '识别角色',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                '${r.character.length} 项',
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              _miniBtn(
                icon: CupertinoIcons.doc_on_doc,
                label: '复制',
                onTap: () => _copyText(rawTags, label: '已复制识别角色'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _insetTextBox(displayText),
        ],
      ),
    );
  }

  // ── 6. 生成参数网格卡 ──
  Widget _buildParametersCard(List<_ParamItem> items) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final summaryText = items.map((p) => '${p.label}: ${p.value}').join('\n');

    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.slider_horizontal_3,
                size: 15,
                color: colors.primary,
              ),
              const SizedBox(width: 7),
              Text(
                '生成参数',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              const Spacer(),
              _miniBtn(
                icon: CupertinoIcons.doc_on_doc,
                label: '复制参数',
                onTap: () => _copyText(summaryText, label: '已复制生成参数'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 8.0;
              final halfWidth = (constraints.maxWidth - gap) / 2;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final item in items)
                    SizedBox(
                      width: item.fullWidth ? constraints.maxWidth : halfWidth,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: glass.field,
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: glass.border, width: 0.75),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 3),
                            SelectableText(
                              item.value,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                height: 1.3,
                                color: colors.onSurface,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  // ── 7. LoRA 卡片（SD WebUI / ComfyUI）──
  Widget _buildLorasCard(List<ParsedLora> loras) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final allText = loras
        .map((l) => l.clipWeight != null && l.clipWeight != l.weight
            ? '<lora:${l.name}:${_fmtNum(l.weight)}:${_fmtNum(l.clipWeight!)}>'
            : '<lora:${l.name}:${_fmtNum(l.weight)}>')
        .join(', ');

    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.layers_alt, size: 15, color: colors.primary),
              const SizedBox(width: 7),
              Text(
                'LoRA',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                '${loras.length} 个',
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              _miniBtn(
                icon: CupertinoIcons.doc_on_doc,
                label: '全部复制',
                onTap: () => _copyText(allText, label: '已复制 LoRA 列表'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < loras.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: glass.field,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: glass.border, width: 0.75),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          loras[i].name,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: colors.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            Text(
                              loras[i].clipWeight != null &&
                                      loras[i].clipWeight != loras[i].weight
                                  ? '模型 ${_fmtNum(loras[i].weight)} · CLIP ${_fmtNum(loras[i].clipWeight!)}'
                                  : '权重 ${_fmtNum(loras[i].weight)}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            if (loras[i].hash != null &&
                                loras[i].hash!.isNotEmpty)
                              Text(
                                '#${loras[i].hash}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: colors.onSurfaceVariant,
                                  fontFamily: 'monospace',
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  _miniBtn(
                    icon: CupertinoIcons.doc_on_doc,
                    label: '复制',
                    onTap: () => _copyText(loras[i].name, label: '已复制 LoRA 名称'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── 8. 氛围转移 / Vibe 编码卡 ──
  Widget _buildVibesCard(ImageTagResult r) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final encodings = r.vibeEncodings;
    final vibes = r.vibes;
    final total = vibes.isNotEmpty ? vibes.length : encodings.length;

    return FrostedSurface(
      radius: 18,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
      shadows: FrostedSurface.cardShadows(context),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.waveform, size: 15, color: colors.primary),
              const SizedBox(width: 7),
              Text(
                '氛围编码',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '$total 个',
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (encodings.isNotEmpty) ...[
                _miniBtn(
                  icon: CupertinoIcons.archivebox,
                  label: '保存',
                  onTap: () => _saveVibeEncodings(encodings),
                ),
                const SizedBox(width: 6),
                _miniBtn(
                  icon: CupertinoIcons.doc_on_doc,
                  label: '全部复制',
                  onTap: () => _copyText(
                    encodings.join('\n'),
                    label: '已复制氛围编码',
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Text(
            encodings.isNotEmpty
                ? '可复用的 Vibe 编码数据；使用相同编码可跳过重复编码。'
                : '原图记录了氛围转移强度参数（未内嵌完整编码数据）。',
            style: TextStyle(
              fontSize: 11.5,
              height: 1.35,
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          if (vibes.isNotEmpty)
            for (var i = 0; i < vibes.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: glass.field,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: glass.border, width: 0.75),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '氛围 ${i + 1}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: colors.onSurface,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            vibes[i].informationExtracted != null
                                ? '强度 ${_fmtNum(vibes[i].strength)} · 信息提取 ${_fmtNum(vibes[i].informationExtracted!)}'
                                : '强度 ${_fmtNum(vibes[i].strength)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: colors.onSurfaceVariant,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        if (vibes[i].encoding != null &&
                            vibes[i].encoding!.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          _miniBtn(
                            icon: CupertinoIcons.doc_on_doc,
                            label: '复制',
                            onTap: () => _copyText(
                              vibes[i].encoding!,
                              label: '已复制氛围编码 ${i + 1}',
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (vibes[i].encoding != null &&
                        vibes[i].encoding!.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      SelectableText(
                        vibes[i].encoding!.length > 96
                            ? '${vibes[i].encoding!.substring(0, 96)}…'
                            : vibes[i].encoding!,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.35,
                          fontFamily: 'monospace',
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ]
          else
            for (var i = 0; i < encodings.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: glass.field,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: glass.border, width: 0.75),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '编码 ${i + 1}',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: colors.onSurface,
                          ),
                        ),
                        const Spacer(),
                        _miniBtn(
                          icon: CupertinoIcons.doc_on_doc,
                          label: '复制',
                          onTap: () => _copyText(
                            encodings[i],
                            label: '已复制氛围编码 ${i + 1}',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    SelectableText(
                      encodings[i].length > 96
                          ? '${encodings[i].substring(0, 96)}…'
                          : encodings[i],
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.35,
                        fontFamily: 'monospace',
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }

  // ── 9. 原始元数据折叠卡 ──
  Widget _buildRawMetadataCard(String rawText) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    return FrostedSurface(
      radius: 18,
      shadows: FrostedSurface.cardShadows(context, subtle: true),
      topHighlight: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => setState(() => _rawExpanded = !_rawExpanded),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 13, 14, 13),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.doc_plaintext,
                    size: 15,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '原始元数据',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                  _miniBtn(
                    icon: CupertinoIcons.doc_on_doc,
                    label: '复制',
                    onTap: () => _copyText(rawText, label: '已复制原始元数据'),
                  ),
                  const SizedBox(width: 6),
                  Icon(
                    _rawExpanded
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 15,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          if (_rawExpanded) ...[
            Divider(height: 1, thickness: 0.7, color: glass.border),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Container(
                constraints: const BoxConstraints(maxHeight: 280),
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: glass.field,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: glass.border, width: 0.75),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    rawText,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.45,
                      fontFamily: 'monospace',
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── 底部操作区 ──
  Widget _buildBottomActions() {
    return Column(
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            boxShadow: FrostedSurface.cardShadows(context, subtle: true),
          ),
          child: SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: _importToGenerate,
              icon: const Icon(CupertinoIcons.paintbrush, size: 19),
              label: const Text(
                '导入到文生图',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: _copyAllMetadata,
            icon: const Icon(CupertinoIcons.doc_on_doc, size: 17),
            label: const Text(
              '复制全部元数据',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  // ── 共享局部组件 ──
  Widget _sectionHeading(String title, Color accent) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    final isDark = glass.appearanceMode == AppearanceMode.dark;
    final barColor = switch (glass.appearanceMode) {
      AppearanceMode.dark => Color.lerp(colors.primary, accent, 0.55)!,
      AppearanceMode.light => Color.lerp(colors.primary, accent, 0.65)!,
      AppearanceMode.coffeePaper => Color.lerp(colors.primary, accent, 0.35)!,
    };
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 3,
            height: 13,
            decoration: BoxDecoration(
              color: barColor,
              borderRadius: BorderRadius.circular(2),
              boxShadow: isDark
                  ? [
                      BoxShadow(
                        color: barColor.withValues(alpha: 0.45),
                        blurRadius: 6,
                      ),
                    ]
                  : null,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
          ),
        ],
      ),
    );
  }

  Widget _insetTextBox(
    String text, {
    bool muted = false,
    Color? borderTint,
  }) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: glass.field,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: borderTint ?? glass.border,
          width: 0.8,
        ),
      ),
      child: SelectableText(
        text,
        style: TextStyle(
          fontSize: muted ? 12.5 : 13.5,
          height: 1.55,
          color: muted ? colors.onSurfaceVariant : colors.onSurface,
        ),
      ),
    );
  }

  Widget _miniBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    final glass = FrostedTheme.of(context);
    return Material(
      color: glass.field,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: glass.border, width: 0.7),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12.5, color: colors.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── 数据整理工具 ──
  _SourceVisual _sourceInfo(TagSource source) {
    return switch (source) {
      TagSource.naiMetadata => const _SourceVisual(
          label: 'NovelAI',
          icon: CupertinoIcons.sparkles,
          accent: Color(0xFF7D8BE8),
        ),
      TagSource.sdMetadata => const _SourceVisual(
          label: 'Stable Diffusion',
          icon: CupertinoIcons.slider_horizontal_3,
          accent: Color(0xFF59B8C9),
        ),
      TagSource.comfyuiMetadata => const _SourceVisual(
          label: 'ComfyUI',
          icon: CupertinoIcons.flowchart,
          accent: Color(0xFF5DBE8E),
        ),
      TagSource.wdTagger => const _SourceVisual(
          label: 'WD-Tagger',
          icon: CupertinoIcons.tag,
          accent: Color(0xFFE09F5A),
        ),
    };
  }

  String? _resolveResolution(ImageTagResult r) {
    final meta = r.metadata;
    if (meta == null) return null;
    final w = meta['width'] ?? meta['Width'];
    final h = meta['height'] ?? meta['Height'];
    if (w != null && h != null) {
      return '$w × $h';
    }
    final size = meta['Size']?.toString().trim();
    if (size != null && size.isNotEmpty) {
      return size.replaceAll('x', ' × ');
    }
    return null;
  }

  String? _readFileSizeLabel(String? path) {
    if (path == null || path.isEmpty) return null;
    try {
      final file = File(path);
      if (!file.existsSync()) return null;
      final bytes = file.lengthSync();
      if (bytes < 1024) return '$bytes B';
      if (bytes < 1024 * 1024) {
        return '${(bytes / 1024).toStringAsFixed(1)} KB';
      }
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    } catch (_) {
      return null;
    }
  }

  String? _resolveRawMetadata(ImageTagResult r) {
    final direct = r.rawMetadata?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    final legacy = r.metadata?['完整生成信息']?.toString().trim();
    if (legacy != null && legacy.isNotEmpty) return legacy;
    return null;
  }

  String? _formatTranslatedSummary(ImageTagResult r) {
    if (_vm.tagTranslations.isEmpty) return null;
    final pairs = <String>[];
    for (final entry in r.general) {
      final zh = _vm.tagTranslations[entry.tag];
      if (zh != null && zh.trim().isNotEmpty) {
        pairs.add('${entry.tag}（${zh.trim()}）');
      }
    }
    if (pairs.isEmpty) return null;
    return pairs.join('、');
  }

  List<_ParamItem> _collectParameterItems(ImageTagResult r) {
    final items = <_ParamItem>[];
    final meta = r.metadata ?? const <String, dynamic>{};
    final consumed = <String>{'完整生成信息'};

    void addItem(String label, String? rawValue, {bool? forceFull}) {
      final value = rawValue?.trim();
      if (value == null || value.isEmpty) return;
      final full = forceFull ?? value.length > 22;
      items.add(_ParamItem(label: label, value: value, fullWidth: full));
    }

    // 合并宽高为分辨率
    final w = meta['width'];
    final h = meta['height'];
    if (w != null && h != null) {
      addItem('分辨率', '$w × $h');
      consumed.addAll(const ['width', 'height', 'Size']);
    } else if (meta['Size'] != null) {
      addItem('分辨率', meta['Size'].toString().replaceAll('x', ' × '));
      consumed.add('Size');
    }

    // 按阅读优先级输出常用参数
    const orderedKeys = <String>[
      'seed',
      'Seed',
      'steps',
      'step',
      'Steps',
      'scale',
      'CFG scale',
      'sampler',
      'Sampler',
      'noise_schedule',
      'Schedule type',
      'cfg_rescale',
      'Clip skip',
      'Denoising strength',
      'Model hash',
      'Software',
      'Source',
    ];

    final seenLabels = <String>{};
    for (final key in orderedKeys) {
      if (consumed.contains(key)) continue;
      if (!meta.containsKey(key)) continue;
      final label = _metadataLabels[key] ?? key;
      if (seenLabels.contains(label)) {
        consumed.add(key);
        continue;
      }
      final val = meta[key]?.toString().trim();
      if (val != null && val.isNotEmpty) {
        addItem(label, val);
        seenLabels.add(label);
      }
      consumed.add(key);
    }

    // NAI 扩展特性标志
    if (r.varietyPlus == true) {
      addItem('多样性 (Variety+)', '已开启');
    }
    if (r.transparentBackground == true) {
      addItem('透明背景', '已开启');
    }
    if (r.straightAlpha == true) {
      addItem('Straight Alpha', '已开启');
    }

    // 其余未归类元数据键值
    for (final entry in meta.entries) {
      if (consumed.contains(entry.key)) continue;
      if (entry.key == 'Model' && r.modelName != null) continue;
      final label = _metadataLabels[entry.key] ?? entry.key;
      if (seenLabels.contains(label)) continue;
      final val = entry.value?.toString().trim();
      if (val != null && val.isNotEmpty) {
        addItem(label, val);
        seenLabels.add(label);
      }
    }

    return items;
  }

  String _fmtNum(double v) {
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    final s = v.toStringAsFixed(2);
    return s.endsWith('0') ? s.substring(0, s.length - 1) : s;
  }
}

class _SourceVisual {
  final String label;
  final IconData icon;
  final Color accent;

  const _SourceVisual({
    required this.label,
    required this.icon,
    required this.accent,
  });
}

class _ParamItem {
  final String label;
  final String value;
  final bool fullWidth;

  const _ParamItem({
    required this.label,
    required this.value,
    this.fullWidth = false,
  });
}
