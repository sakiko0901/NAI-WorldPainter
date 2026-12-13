import '../widgets/studio_scroll_surface.dart';
import 'package:nai_huishi/presentation/widgets/studio_animated_icon.dart';
import 'package:nai_huishi/presentation/widgets/studio_entrance.dart';
import 'package:flutter/cupertino.dart';
import 'package:nai_huishi/presentation/pages/watermark_page.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/core/constants/api_constants.dart';
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/core/services/app_update_service.dart';
import 'package:nai_huishi/data/datasources/local/official_novelai_token_store.dart';
import 'package:nai_huishi/data/datasources/remote/official_novelai_api_service.dart';
import 'package:nai_huishi/domain/entities/api_endpoint.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/domain/entities/app_update.dart';
import 'package:nai_huishi/domain/entities/official_novelai_profile.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/navigation/character_reference_library_route.dart';
import 'package:nai_huishi/presentation/navigation/studio_page_route.dart';
import 'package:nai_huishi/presentation/pages/api_config_page.dart';
import 'package:nai_huishi/presentation/pages/app_update_page.dart';
import 'package:nai_huishi/presentation/pages/artist_prompt_manager_page.dart';
import 'package:nai_huishi/presentation/pages/comic_projects_page.dart';
import 'package:nai_huishi/presentation/pages/danbooru_tag_search_page.dart';
import 'package:nai_huishi/presentation/pages/director_tools_page.dart';
import 'package:nai_huishi/presentation/pages/image_tag_page.dart';
import 'package:nai_huishi/presentation/pages/official_upscale_page.dart';
import 'package:nai_huishi/presentation/pages/online_gallery_page.dart';
import 'package:nai_huishi/presentation/pages/studio_settings_page.dart';
import 'package:nai_huishi/presentation/pages/tag_completion_settings_page.dart';
import 'package:nai_huishi/presentation/pages/vibe_encoding_library_page.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/settings_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/tools/tools_quota_card.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';
import 'package:nai_huishi/presentation/widgets/studio_background.dart';

class SettingsPage extends StatelessWidget {
  final VoidCallback? onNavigateToGenerate;
  final AppearanceMode appearanceMode;
  final ValueChanged<AppearanceMode> onAppearanceChanged;
  final bool frostedGlassEnabled;
  final ValueChanged<bool>? onFrostedGlassChanged;

  const SettingsPage({
    super.key,
    this.onNavigateToGenerate,
    required this.appearanceMode,
    required this.onAppearanceChanged,
    this.frostedGlassEnabled = true,
    this.onFrostedGlassChanged,
  });

  @override
  Widget build(BuildContext context) {
    final statusBarInset = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: StudioScrollSurface(
        initialHeaderHeight: statusBarInset,
        background: StudioBackground(
          headerGridInset: statusBarInset + 8,
          showHeaderArtwork: true,
        ),
        header: SizedBox(height: statusBarInset),
        bodyBuilder: (insets) => BackdropGroup(
            child: ListView(
          padding: EdgeInsets.fromLTRB(
              16, insets.top, 16, 32 + MediaQuery.paddingOf(context).bottom),
          children: [
            const _ApiSettingsSection(),
            const SizedBox(height: 18),
            _SettingsGroup(
              title: '创作扩展',
              children: [
                _SettingsTile(
                  icon: CupertinoIcons.video_camera_solid,
                  title: '导演工具',
                  subtitle: '去杂物、背景移除、线稿、草图、上色与表情',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/director-tools',
                      builder: (_) => const DirectorToolsPage(),
                    ),
                  ),
                ),
                _SettingsTile(
                  icon: CupertinoIcons.tag,
                  title: '图片解析',
                  subtitle: 'NAI / SD / ComfyUI 参数与 WD-Tagger 识别',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/image-tag',
                      builder: (_) => ImageTagPage(
                        onNavigateToGenerate: onNavigateToGenerate,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SettingsGroup(
              title: '素材与提示词',
              children: [
                _SettingsTile(
                  icon: CupertinoIcons.text_cursor,
                  title: '标签补全',
                  subtitle: '完整离线词库、中文释义与在线补充',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/tag-completion-settings',
                      builder: (_) => const TagCompletionSettingsPage(),
                    ),
                  ),
                ),
                _SettingsTile(
                  icon: CupertinoIcons.photo_on_rectangle,
                  title: '在线图库',
                  subtitle: '浏览公开作品与提示词，可复用到创作草稿',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/online-gallery',
                      builder: (_) => OnlineGalleryScreen(
                        onNavigateToGenerate: onNavigateToGenerate,
                      ),
                    ),
                  ),
                ),
                _SettingsTile(
                  icon: CupertinoIcons.search,
                  title: 'Danbooru 查词',
                  subtitle: '直接搜索真实 Danbooru 标签',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/danbooru-search',
                      builder: (_) => const DanbooruTagSearchPage(),
                    ),
                  ),
                ),
                _SettingsTile(
                  icon: CupertinoIcons.person_2_square_stack,
                  title: '画师串管理',
                  subtitle: '分类管理画师、调权重并生成 NAI 画师串',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/artist-prompt-manager',
                      builder: (_) => const ArtistPromptManagerPage(),
                    ),
                  ),
                ),
                _SettingsTile(
                  icon: CupertinoIcons.collections,
                  title: '参考预设',
                  subtitle: '按作品查找、保存并复用角色参考图',
                  onTap: () async {
                    final applied = await openCharacterReferenceLibrary(
                        context, sl<GenerationViewModel>());
                    if (applied && context.mounted) {
                      onNavigateToGenerate?.call();
                    }
                  },
                ),
                _SettingsTile(
                  icon: CupertinoIcons.waveform,
                  title: 'Vibe 编码库',
                  subtitle: '管理已保存的氛围编码，复用时跳过重复编码',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/vibe-encoding-library',
                      builder: (_) => const VibeEncodingLibraryPage(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SettingsGroup(
              title: '图像处理',
              children: [
                _SettingsTile(
                  icon: CupertinoIcons.arrow_up_right_square,
                  title: 'Upscale',
                  subtitle: 'NovelAI 官方 2× / 4× 放大',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/official-upscale',
                      builder: (_) => const OfficialUpscalePage(),
                    ),
                  ),
                ),
                _SettingsTile(
                  icon: CupertinoIcons.square_stack_3d_up,
                  title: '添加水印',
                  subtitle: '图片水印图层、自由调整与常用水印库',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/watermark',
                      builder: (_) => const WatermarkPage(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SettingsGroup(
              title: '设置',
              children: [
                _SettingsTile(
                  icon: CupertinoIcons.slider_horizontal_3,
                  title: '设置',
                  subtitle: '行间译文、中译英、行间距与主题外观',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/studio-settings',
                      builder: (_) => StudioSettingsPage(
                        appearanceMode: appearanceMode,
                        onAppearanceChanged: onAppearanceChanged,
                        frostedGlassEnabled: frostedGlassEnabled,
                        onFrostedGlassChanged: onFrostedGlassChanged,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _SettingsGroup(
              title: '更多',
              children: [
                _SettingsTile(
                  icon: CupertinoIcons.rectangle_3_offgrid,
                  title: '漫画生成',
                  subtitle: '分镜项目、候选主图与本地对白后期',
                  onTap: () => Navigator.of(context).push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/comic-projects',
                      builder: (_) => const ComicProjectsPage(),
                    ),
                  ),
                ),
              ],
            ),
            if (sl.isRegistered<AppUpdateService>()) ...[
              const SizedBox(height: 18),
              _SettingsGroup(
                title: '应用',
                children: [
                  _AppUpdateEntry(service: sl<AppUpdateService>()),
                ],
              ),
            ],
            const SizedBox(height: 18),
          ],
        )),
      ),
    );
  }
}

class _ApiSettingsSection extends StatefulWidget {
  const _ApiSettingsSection();

  @override
  State<_ApiSettingsSection> createState() => _ApiSettingsSectionState();
}

// Quota and profile changes must not rebuild the whole scrollable tool list.
class _ApiSettingsSectionState extends State<_ApiSettingsSection>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late final SettingsViewModel _vm;
  OfficialNovelAiV5Usage? _v5Usage;
  bool _v5Loading = false;
  String? _v5Error;
  int? _anlas;
  bool _v5TokenConfigured = false;
  bool _settingsLoaded = false;
  String? _loadedOfficialProfileKey;
  String? _v5LoadingProfileKey;
  int _v5RequestVersion = 0;

  ApiEndpoint? get _officialEndpoint {
    final endpoints = _vm.endpoints(ImageProviderType.novelAi);
    for (final endpoint in endpoints) {
      if (endpoint.id == AppConstants.novelAiOfficialEndpointId) {
        return endpoint;
      }
    }
    return endpoints.isNotEmpty ? endpoints.first : null;
  }

  OfficialNovelAiProfile? get _activeOfficialProfile =>
      _officialEndpoint?.effectiveActiveOfficialProfile;

  String _profileKey(OfficialNovelAiProfile? profile) =>
      '${profile?.id ?? OfficialNovelAiProfile.defaultId}|${profile?.normalizedBaseUrl ?? ApiConstants.officialImageBaseUrl}';

  bool get _isCustomNovelAiChannel {
    if (!_settingsLoaded) return false;
    return _activeOfficialProfile?.isCustomBaseUrl ?? false;
  }

  @override
  void initState() {
    super.initState();
    _vm = sl<SettingsViewModel>();
    _vm.addListener(_onVmChanged);
    _load();
  }

  Future<void> _load() async {
    await _vm.loadSettings();
    if (!mounted) return;
    _settingsLoaded = true;
    _loadedOfficialProfileKey = _profileKey(_activeOfficialProfile);
    await _loadV5Usage();
  }

  /// 汇总官方 V5 体力与 Anlas；缺少 Token 或字段时显示不可用状态。
  Future<void> _loadV5Usage() async {
    if (!mounted || !_settingsLoaded || _isCustomNovelAiChannel) return;
    final profile = _activeOfficialProfile;
    final profileKey = _profileKey(profile);
    if (_v5Loading && _v5LoadingProfileKey == profileKey) return;
    final requestVersion = ++_v5RequestVersion;
    _v5Loading = true;
    _v5LoadingProfileKey = profileKey;
    if (mounted) {
      setState(() => _v5Error = null);
    }
    try {
      final token = await sl<OfficialNovelAiTokenStore>().readForProfile(
        profile?.id,
        profile?.normalizedBaseUrl ?? ApiConstants.officialImageBaseUrl,
      );
      if (!mounted ||
          requestVersion != _v5RequestVersion ||
          _isCustomNovelAiChannel) {
        return;
      }
      _loadedOfficialProfileKey = profileKey;
      if (token == null || token.trim().isEmpty) {
        if (mounted) {
          setState(() {
            _v5TokenConfigured = false;
            _v5Usage = null;
            _v5Error = null;
            _anlas = null;
          });
        }
        return;
      }
      if (mounted) setState(() => _v5TokenConfigured = true);
      final usage = await sl<OfficialNovelAiApiService>().fetchV5Usage(token);
      if (mounted &&
          requestVersion == _v5RequestVersion &&
          !_isCustomNovelAiChannel) {
        setState(() {
          _v5Usage = usage;
          _anlas = usage?.totalAnlas;
          _v5Error = null;
        });
      }
    } catch (_) {
      if (mounted && requestVersion == _v5RequestVersion) {
        setState(() {
          // Keep credential and server details out of the tools summary.
          _v5Usage = null;
          _anlas = null;
          _v5Error = '查询失败';
        });
      }
    } finally {
      if (requestVersion == _v5RequestVersion) {
        _v5Loading = false;
        _v5LoadingProfileKey = null;
        if (mounted) setState(() {});
      }
    }
  }

  void _onVmChanged() {
    if (!mounted || !_settingsLoaded) return;
    final nextProfileKey = _profileKey(_activeOfficialProfile);
    if (nextProfileKey == _loadedOfficialProfileKey) return;
    setState(() {
      _loadedOfficialProfileKey = nextProfileKey;
      _v5RequestVersion++;
      _v5Loading = false;
      _v5LoadingProfileKey = null;
      _v5Usage = null;
      _anlas = null;
      _v5Error = null;
      _v5TokenConfigured = false;
    });
    if (!_isCustomNovelAiChannel) _loadV5Usage();
  }

  @override
  void dispose() {
    _vm.removeListener(_onVmChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsGroup(
          title: 'API 配置',
          children: [
            _SettingsTile(
              icon: CupertinoIcons.cube_box,
              title: 'API 配置',
              subtitle: 'NovelAI 官渠与 GPT / Nano Banana 模型配置',
              onTap: () => Navigator.of(context)
                  .push(
                    studioPageRoute<void>(
                      context: context,
                      name: '/api-config',
                      builder: (_) => const ApiConfigPage(),
                    ),
                  )
                  .then((_) => _loadV5Usage()),
            ),
          ],
        ),
        if (!_isCustomNovelAiChannel && _v5TokenConfigured) ...[
          const SizedBox(height: 18),
          _buildV5UsageCard(),
        ],
      ],
    );
  }

  /// 官方用量卡片；没有配置 Token 或接口未返回字段时显示不可用值。
  Widget _buildV5UsageCard() {
    return ToolsQuotaCard(
      tokenConfigured: _v5TokenConfigured,
      isLoading: _v5Loading,
      hasError: _v5Error != null,
      staminaPercent: _v5Usage?.percent,
      isNegative: _v5Usage?.isNegative ?? false,
      tier: _v5Usage?.tier,
      expiresAt: _v5Usage?.expiresAt,
      anlas: _anlas,
      onRefresh: _loadV5Usage,
    );
  }
}

class _AppUpdateEntry extends StatefulWidget {
  final AppUpdateService service;

  const _AppUpdateEntry({required this.service});

  @override
  State<_AppUpdateEntry> createState() => _AppUpdateEntryState();
}

class _AppUpdateEntryState extends State<_AppUpdateEntry> {
  late String _subtitle;

  @override
  void initState() {
    super.initState();
    _subtitle = _appUpdateSubtitle(widget.service);
    widget.service.addListener(_onChanged);
  }

  @override
  void didUpdateWidget(covariant _AppUpdateEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      oldWidget.service.removeListener(_onChanged);
      widget.service.addListener(_onChanged);
    }
    _subtitle = _appUpdateSubtitle(widget.service);
  }

  void _onChanged() {
    final subtitle = _appUpdateSubtitle(widget.service);
    if (subtitle != _subtitle) setState(() => _subtitle = subtitle);
  }

  @override
  void dispose() {
    widget.service.removeListener(_onChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _SettingsTile(
        icon: CupertinoIcons.arrow_down_circle,
        title: '软件更新',
        subtitle: _subtitle,
        onTap: () => Navigator.of(context).push(
          studioPageRoute<void>(
            context: context,
            name: '/app-update',
            builder: (_) => AppUpdatePage(service: widget.service),
          ),
        ),
      );
}

String _appUpdateSubtitle(AppUpdateService updater) {
  return switch (updater.phase) {
    UpdatePhase.checking => '正在检查新版本',
    UpdatePhase.upToDate => '已是最新版本',
    UpdatePhase.available => updater.manifest == null
        ? '发现新版本，点击查看'
        : '发现新版本 ${updater.manifest!.versionName}，点击查看',
    UpdatePhase.downloading => '正在下载更新，点击查看进度',
    UpdatePhase.verifying => '正在校验更新',
    UpdatePhase.ready => '更新已准备好，点击安装',
    UpdatePhase.permissionRequired => '需要允许安装，点击继续',
    UpdatePhase.awaitingInstall => '等待系统安装，点击查看',
    UpdatePhase.failed => '更新未完成，点击查看',
    UpdatePhase.unsupported =>
      updater.canCheckForUpdates ? '此更新不兼容当前设备，点击重新检查' : '当前平台或预览包暂不支持应用内更新',
    UpdatePhase.idle => '检查版本与更新说明',
  };
}

class _SettingsGroup extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _SettingsGroup({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    final dividerColor = Theme.of(context).colorScheme.outlineVariant;
    final colors = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: StudioEntrance(
            role: StudioEntranceRole.heading,
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ),
        FrostedSurface(
          radius: 18,
          shadows: FrostedSurface.cardShadows(context, subtle: true),
          child: Column(
            children: [
              for (var i = 0; i < children.length; i++) ...[
                StudioEntranceGroup(order: i, child: children[i]),
                if (i != children.length - 1)
                  Padding(
                    padding: const EdgeInsets.only(left: 57),
                    child: StudioEntrance(
                      role: StudioEntranceRole.rule,
                      child: Divider(
                        height: 1,
                        thickness: 0.7,
                        color: dividerColor,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  const _SettingsTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        child: Row(
          children: [
            SizedBox(
              width: 30,
              height: 30,
              child: Center(
                child: StudioEntrance(
                    role: StudioEntranceRole.icon,
                    child: StudioAnimatedIcon(
                      icon,
                      size: 20,
                      color: Theme.of(context).colorScheme.primary,
                    )),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  StudioEntrance(
                      role: StudioEntranceRole.content,
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.2,
                          color: Theme.of(context).colorScheme.onSurface,
                        ),
                      )),
                  const SizedBox(height: 3),
                  StudioEntrance(
                      role: StudioEntranceRole.detail,
                      child: Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      )),
                ],
              ),
            ),
            if (onTap != null)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: StudioEntrance(
                    role: StudioEntranceRole.action,
                    child: StudioAnimatedIcon(
                      CupertinoIcons.chevron_right,
                      size: 18,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurfaceVariant
                          .withValues(alpha: 0.58),
                    )),
              ),
          ],
        ),
      ),
    );
  }
}
