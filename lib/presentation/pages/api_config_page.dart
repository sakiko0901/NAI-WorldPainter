import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/core/constants/api_constants.dart';
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/data/datasources/local/official_novelai_token_store.dart';
import 'package:nai_huishi/data/datasources/remote/official_novelai_api_service.dart';
import 'package:nai_huishi/domain/entities/api_endpoint.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/domain/entities/novelai_connection.dart';
import 'package:nai_huishi/domain/entities/official_novelai_profile.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/viewmodels/settings_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/api_config_widgets.dart';
import 'package:nai_huishi/presentation/widgets/api_endpoint_editor.dart';
import 'package:nai_huishi/presentation/widgets/floating_toast.dart';
import 'package:nai_huishi/presentation/widgets/frosted_surface.dart';
import 'package:nai_huishi/presentation/widgets/studio_scaffold.dart';
import 'package:uuid/uuid.dart';

class ApiConfigPage extends StatefulWidget {
  const ApiConfigPage({super.key});

  @override
  State<ApiConfigPage> createState() => _ApiConfigPageState();
}

class _ApiConfigPageState extends State<ApiConfigPage>
    with SingleTickerProviderStateMixin {
  late final SettingsViewModel _vm;
  late final TabController _tabController;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _vm = sl<SettingsViewModel>();
    _vm.addListener(_onVmChanged);
    _tabController = TabController(length: 3, vsync: this);
    _reload();
  }

  Future<void> _reload() async {
    await _vm.loadSettings();
    if (mounted) setState(() => _loading = false);
  }

  void _onVmChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _vm.removeListener(_onVmChanged);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glass = FrostedTheme.of(context);
    return StudioScaffold(
      appBar: AppBar(
        title: const Text('API 与账号'),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: FrostedSurface(
                    radius: 18,
                    padding: const EdgeInsets.all(4),
                    child: TabBar(
                      controller: _tabController,
                      dividerColor: Colors.transparent,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicator: BoxDecoration(
                        color: glass.selection,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      labelColor: glass.onSelection,
                      unselectedLabelColor:
                          Theme.of(context).colorScheme.onSurfaceVariant,
                      labelStyle: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600),
                      labelPadding: EdgeInsets.zero,
                      tabs: const [
                        Tab(text: 'NovelAI'),
                        Tab(text: 'GPT'),
                        Tab(text: 'Nano Banana'),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : TabBarView(
                          controller: _tabController,
                          children: const [
                            _ProviderTab(provider: ImageProviderType.novelAi),
                            _ProviderTab(provider: ImageProviderType.gpt),
                            _ProviderTab(
                                provider: ImageProviderType.nanoBanana),
                          ],
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProviderTab extends StatefulWidget {
  final ImageProviderType provider;
  const _ProviderTab({required this.provider});

  @override
  State<_ProviderTab> createState() => _ProviderTabState();
}

class _ProviderTabState extends State<_ProviderTab> {
  late final SettingsViewModel _vm;

  @override
  void initState() {
    super.initState();
    _vm = sl<SettingsViewModel>()..addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _vm.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final endpoints = _vm.endpoints(provider);
    final activeId = _vm.activeEndpointId(provider);
    final activeModel = _vm.activeModel(provider);

    if (provider == ImageProviderType.novelAi) {
      if (endpoints.isEmpty) {
        return ListView(
          key: PageStorageKey('api-provider-${provider.name}'),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text('官渠与 API Key',
                  style: Theme.of(context).textTheme.labelLarge),
            ),
            FrostedSurface(
              radius: 22,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '未找到 NovelAI 官渠配置，请稍后重试。',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ),
            ),
          ],
        );
      }
      final officialEndpoint = endpoints
              .where((endpoint) =>
                  endpoint.id == AppConstants.novelAiOfficialEndpointId)
              .firstOrNull ??
          endpoints.first;
      return ListView(
        key: PageStorageKey('api-provider-${provider.name}'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          _OfficialNovelAiSection(
            key: ValueKey(officialEndpoint.id),
            endpoint: officialEndpoint,
            isActive: officialEndpoint.id == activeId,
            activeModel: activeModel,
          ),
        ],
      );
    }

    return ListView(
      key: PageStorageKey('api-provider-${provider.name}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text('渠道与模型', style: Theme.of(context).textTheme.labelLarge),
        ),
        FrostedSurface(
          radius: 22,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < endpoints.length; i++) ...[
                if (i > 0)
                  Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: FrostedTheme.of(context).border),
                _EndpointCard(
                  key: ValueKey(endpoints[i].id),
                  provider: provider,
                  endpoint: endpoints[i],
                  isActive: endpoints[i].id == activeId,
                  activeModel: activeModel,
                ),
              ],
              if (endpoints.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('添加一个渠道，填写连接信息与模型即可开始使用。',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant)),
                ),
              if (endpoints.isNotEmpty)
                Divider(
                    height: 1,
                    indent: 16,
                    endIndent: 16,
                    color: FrostedTheme.of(context).border),
              Padding(
                padding: const EdgeInsets.all(8),
                child: TextButton.icon(
                  onPressed: () => _showEditDialog(context, provider, null),
                  icon: const Icon(CupertinoIcons.plus, size: 18),
                  label: const Text('添加中转站'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OfficialNovelAiSection extends StatefulWidget {
  final ApiEndpoint endpoint;
  final bool isActive;
  final String? activeModel;

  const _OfficialNovelAiSection({
    super.key,
    required this.endpoint,
    required this.isActive,
    required this.activeModel,
  });

  @override
  State<_OfficialNovelAiSection> createState() =>
      _OfficialNovelAiSectionState();
}

class _OfficialNovelAiSectionState extends State<_OfficialNovelAiSection> {
  bool _testing = false;
  bool _savingStreaming = false;
  String? _status;
  OfficialNovelAiAccount? _account;
  Map<String, bool> _hasKeyByProfileId = const {};
  int _keyLoadVersion = 0;

  @override
  void initState() {
    super.initState();
    _refreshKeyStatuses();
  }

  @override
  void didUpdateWidget(covariant _OfficialNovelAiSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldActive = oldWidget.endpoint.effectiveActiveOfficialProfile;
    final nextActive = widget.endpoint.effectiveActiveOfficialProfile;
    if (oldActive.id != nextActive.id ||
        oldActive.normalizedBaseUrl != nextActive.normalizedBaseUrl) {
      _status = null;
      _account = null;
    }
    if (oldWidget.endpoint.effectiveOfficialProfiles !=
            widget.endpoint.effectiveOfficialProfiles ||
        oldActive != nextActive) {
      _refreshKeyStatuses();
    }
  }

  Future<void> _refreshKeyStatuses() async {
    if (!sl.isRegistered<OfficialNovelAiTokenStore>()) return;
    final tokenStore = sl<OfficialNovelAiTokenStore>();
    final profiles = widget.endpoint.effectiveOfficialProfiles;
    final version = ++_keyLoadVersion;
    final result = <String, bool>{};
    for (final profile in profiles) {
      try {
        final token = await tokenStore.readForProfile(
          profile.id,
          profile.normalizedBaseUrl,
        );
        result[profile.id] = token != null && token.trim().isNotEmpty;
      } catch (_) {
        result[profile.id] = false;
      }
    }
    if (!mounted || version != _keyLoadVersion) return;
    setState(() => _hasKeyByProfileId = result);
  }

  Future<void> _setStreaming(bool enabled) async {
    setState(() => _savingStreaming = true);
    try {
      await sl<SettingsViewModel>().updateEndpoint(
        ImageProviderType.novelAi,
        widget.endpoint.copyWith(streamEnabled: enabled),
      );
    } catch (_) {
      if (mounted) showFloatingToast(context, '流式设置保存失败，请重试');
    } finally {
      if (mounted) setState(() => _savingStreaming = false);
    }
  }

  Future<void> _activateModel(String model) async {
    final activeProfile = widget.endpoint.effectiveActiveOfficialProfile;
    await sl<SettingsViewModel>().setActive(
      ImageProviderType.novelAi,
      widget.endpoint.id,
      model,
    );
    if (sl.isRegistered<GenerationViewModel>()) {
      await sl<GenerationViewModel>().loadModels();
    }
    if (mounted) {
      showFloatingToast(
          context, '已切换到 ${activeProfile.displayName} · $model',
          icon: CupertinoIcons.checkmark_circle_fill);
    }
  }

  Future<void> _switchProfile(OfficialNovelAiProfile profile) async {
    final current = widget.endpoint.effectiveActiveOfficialProfile;
    if (current.id == profile.id) return;
    try {
      final updated = widget.endpoint.withOfficialProfiles(
        widget.endpoint.effectiveOfficialProfiles,
        activeProfileId: profile.id,
      );
      await sl<SettingsViewModel>().updateEndpoint(
        ImageProviderType.novelAi,
        updated,
      );
      if (sl.isRegistered<GenerationViewModel>()) {
        await sl<GenerationViewModel>().loadModels();
      }
      if (mounted) {
        setState(() {
          _status = null;
          _account = null;
        });
        showFloatingToast(context, '已切换到 ${profile.displayName}',
            icon: CupertinoIcons.checkmark_circle_fill);
      }
    } catch (_) {
      if (mounted) showFloatingToast(context, '切换配置失败，请重试');
    }
  }

  Future<void> _addProfile() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _NovelAiProfileDialog(endpoint: widget.endpoint),
    );
    if (saved == true && mounted) {
      await _refreshKeyStatuses();
      if (!mounted) return;
      setState(() {
        _status = '已添加并切换到新配置';
        _account = null;
      });
      showFloatingToast(context, 'API Key 配置已添加',
          icon: CupertinoIcons.checkmark_circle_fill);
    }
  }

  Future<void> _editProfile(OfficialNovelAiProfile profile) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          _NovelAiProfileDialog(endpoint: widget.endpoint, profile: profile),
    );
    if (saved == true && mounted) {
      await _refreshKeyStatuses();
      if (!mounted) return;
      setState(() {
        _status = '渠道配置已保存';
        _account = null;
      });
      showFloatingToast(context, '渠道配置已保存',
          icon: CupertinoIcons.checkmark_circle_fill);
    }
  }

  Future<void> _deleteProfile(OfficialNovelAiProfile profile) async {
    final profiles = widget.endpoint.effectiveOfficialProfiles;
    if (profiles.length <= 1) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => ApiConfigDialog(
        title: '删除 API Key 配置',
        subtitle: '删除后将移除该配置及其保存的 API Key。',
        content: Text('确定删除「${profile.displayName}」（${profile.normalizedBaseUrl}）？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      if (sl.isRegistered<OfficialNovelAiTokenStore>()) {
        await sl<OfficialNovelAiTokenStore>().deleteForProfile(
          profile.id,
          profile.normalizedBaseUrl,
        );
      }
      final remaining =
          profiles.where((item) => item.id != profile.id).toList();
      final wasActive =
          widget.endpoint.effectiveActiveOfficialProfile.id == profile.id;
      final nextActiveId =
          wasActive ? remaining.first.id : widget.endpoint.activeProfileId;
      await sl<SettingsViewModel>().updateEndpoint(
        ImageProviderType.novelAi,
        widget.endpoint.withOfficialProfiles(
          remaining,
          activeProfileId: nextActiveId,
        ),
      );
      if (sl.isRegistered<GenerationViewModel>()) {
        await sl<GenerationViewModel>().loadModels();
      }
      await _refreshKeyStatuses();
      if (mounted) {
        setState(() {
          if (wasActive) {
            _status = null;
            _account = null;
          }
        });
        showFloatingToast(context, '已删除 ${profile.displayName}',
            icon: CupertinoIcons.checkmark_circle_fill);
      }
    } catch (_) {
      if (mounted) showFloatingToast(context, '删除配置失败，请重试');
    }
  }

  Future<void> _addModel() async {
    final model = await showDialog<String>(
      context: context,
      builder: (_) =>
          _NovelAiModelDialog(existingModels: widget.endpoint.models),
    );
    if (model == null || !mounted) return;
    try {
      await sl<SettingsViewModel>().updateEndpoint(
        ImageProviderType.novelAi,
        widget.endpoint.copyWith(models: [...widget.endpoint.models, model]),
      );
      if (sl.isRegistered<GenerationViewModel>()) {
        await sl<GenerationViewModel>().loadModels();
      }
      if (mounted) {
        showFloatingToast(context, '模型已添加',
            icon: CupertinoIcons.checkmark_circle_fill);
      }
    } catch (_) {
      if (mounted) showFloatingToast(context, '模型保存失败，请重试');
    }
  }

  Future<void> _test() async {
    final activeProfile = widget.endpoint.effectiveActiveOfficialProfile;
    if (activeProfile.isCustomBaseUrl) return;
    setState(() {
      _testing = true;
      _status = null;
      _account = null;
    });
    try {
      final token =
          await sl<OfficialNovelAiTokenStore>().readForEndpoint(widget.endpoint);
      final stopwatch = Stopwatch()..start();
      final account =
          await sl<OfficialNovelAiApiService>().verifyToken(token ?? '');
      stopwatch.stop();
      if (mounted &&
          !widget.endpoint.effectiveActiveOfficialProfile.isCustomBaseUrl) {
        setState(() {
          _account = account;
          _status = 'Token 有效 · ${stopwatch.elapsedMilliseconds}ms';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() => _status =
            error.toString().replaceFirst('AppException(null): ', ''));
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final glass = FrostedTheme.of(context);
    final profiles = widget.endpoint.effectiveOfficialProfiles;
    final activeProfile = widget.endpoint.effectiveActiveOfficialProfile;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text('官渠与 API Key 配置', style: theme.textTheme.labelLarge),
        ),
        FrostedSurface(
          radius: 22,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: glass.selection,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SizedBox.square(
                        dimension: 38,
                        child: Icon(
                          CupertinoIcons.checkmark_circle_fill,
                          size: 19,
                          color: glass.onSelection,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            activeProfile.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            activeProfile.normalizedBaseUrl,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: glass.field,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: glass.border),
                      ),
                      child: Text(
                        activeProfile.isCustomBaseUrl ? '自定义 URL' : '官方直连',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                  height: 1, indent: 16, endIndent: 16, color: glass.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'API Key 配置 · ${profiles.length}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Text(
                      '点击切换',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              for (final profile in profiles) ...[
                Builder(builder: (context) {
                  final isSelected = profile.id == activeProfile.id;
                  final hasKey = _hasKeyByProfileId[profile.id] ?? false;
                  return Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                    child: Material(
                      color:
                          isSelected ? glass.selection : Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: ValueKey('novelai-profile-${profile.id}'),
                        onTap: () => _switchProfile(profile),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 6, 10),
                          child: Row(
                            children: [
                              Icon(
                                isSelected
                                    ? CupertinoIcons.checkmark_circle_fill
                                    : CupertinoIcons.circle,
                                size: 19,
                                color: isSelected
                                    ? glass.onSelection
                                    : colors.onSurfaceVariant,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          profile.displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: isSelected
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            color: isSelected
                                                ? glass.onSelection
                                                : colors.onSurface,
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: isSelected
                                                ? glass.onSelection
                                                    .withValues(alpha: 0.12)
                                                : glass.field,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                          ),
                                          child: Text(
                                            hasKey ? '已配置 Key' : '未填 Key',
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: isSelected
                                                  ? glass.onSelection
                                                  : colors.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      profile.normalizedBaseUrl,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: isSelected
                                            ? glass.onSelection
                                                .withValues(alpha: 0.78)
                                            : colors.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                key: ValueKey(
                                    'novelai-profile-edit-${profile.id}'),
                                tooltip: '编辑配置',
                                onPressed: _testing
                                    ? null
                                    : () => _editProfile(profile),
                                visualDensity: VisualDensity.compact,
                                constraints: const BoxConstraints(
                                    minWidth: 34, minHeight: 34),
                                padding: EdgeInsets.zero,
                                icon: Icon(
                                  CupertinoIcons.pencil,
                                  size: 17,
                                  color: isSelected
                                      ? glass.onSelection
                                      : colors.onSurfaceVariant,
                                ),
                              ),
                              if (profiles.length > 1)
                                IconButton(
                                  key: ValueKey(
                                      'novelai-profile-delete-${profile.id}'),
                                  tooltip: '删除配置',
                                  onPressed: _testing
                                      ? null
                                      : () => _deleteProfile(profile),
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(
                                      minWidth: 34, minHeight: 34),
                                  padding: EdgeInsets.zero,
                                  icon: Icon(
                                    CupertinoIcons.trash,
                                    size: 17,
                                    color: isSelected
                                        ? glass.onSelection
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
              if (!activeProfile.isCustomBaseUrl ||
                  _status != null ||
                  _account != null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!activeProfile.isCustomBaseUrl)
                        OutlinedButton.icon(
                          key: const ValueKey('novelai-verify-token'),
                          onPressed: _testing ? null : _test,
                          icon: _testing
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2))
                              : const Icon(CupertinoIcons.wifi, size: 16),
                          label: Text(_testing ? '验证中…' : '验证 Token'),
                        ),
                      if (_status != null) ...[
                        if (!activeProfile.isCustomBaseUrl)
                          const SizedBox(height: 10),
                        Text(_status!,
                            style: TextStyle(
                                fontSize: 12,
                                color: _account == null
                                    ? colors.onSurfaceVariant
                                    : colors.primary)),
                      ],
                      if (!activeProfile.isCustomBaseUrl &&
                          _account != null) ...[
                        const SizedBox(height: 6),
                        Text(
                            [
                              if (_account!.tier?.isNotEmpty == true)
                                '套餐：${_account!.tier}',
                              if (_account!.anlas != null)
                                'Anlas：${_account!.anlas}',
                              if (_account!.v5UsagePercent != null)
                                'V5 额度：${_account!.v5UsagePercent!.toStringAsFixed(1)}%',
                            ].join(' · '),
                            style: TextStyle(
                                fontSize: 12, color: colors.onSurfaceVariant)),
                      ],
                    ],
                  ),
                ),
              ],
              Divider(
                  height: 1, indent: 16, endIndent: 16, color: glass.border),
              Padding(
                padding: const EdgeInsets.all(8),
                child: TextButton.icon(
                  key: const ValueKey('novelai-add-profile'),
                  onPressed: _testing ? null : _addProfile,
                  icon: const Icon(CupertinoIcons.plus, size: 18),
                  label: const Text('添加 API Key 配置'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text('渠道设置与模型', style: theme.textTheme.labelLarge),
        ),
        FrostedSurface(
          radius: 22,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SwitchListTile.adaptive(
                key: const ValueKey('novelai-streaming-switch'),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                title: const Text('启用流式传输', style: TextStyle(fontSize: 14)),
                subtitle: Text(
                  activeProfile.isCustomBaseUrl
                      ? '实时预览生成进度，需要对应 URL 平台支持流式传输。'
                      : '实时预览生成进度；关闭后仅显示完成的图片。',
                  style: const TextStyle(fontSize: 12),
                ),
                value: widget.endpoint.streamEnabled ??
                    !activeProfile.isCustomBaseUrl,
                onChanged: _savingStreaming ? null : _setStreaming,
              ),
              Divider(
                  height: 1, indent: 16, endIndent: 16, color: glass.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: ApiModelList(
                  models: widget.endpoint.models,
                  activeModel: widget.isActive ? widget.activeModel : null,
                  onSelected: _activateModel,
                  action: TextButton.icon(
                    key: const ValueKey('novelai-add-model'),
                    icon: const Icon(CupertinoIcons.plus, size: 16),
                    label: const Text('新增模型'),
                    onPressed: _addModel,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _NovelAiModelDialog extends StatefulWidget {
  final List<String> existingModels;

  const _NovelAiModelDialog({required this.existingModels});

  @override
  State<_NovelAiModelDialog> createState() => _NovelAiModelDialogState();
}

class _NovelAiModelDialogState extends State<_NovelAiModelDialog> {
  final _formKey = GlobalKey<FormState>();
  final _controller = TextEditingController();

  void _submit() {
    if (_formKey.currentState!.validate()) {
      Navigator.pop(context, _controller.text.trim());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ApiConfigDialog(
        title: '新增模型',
        content: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: TextFormField(
              key: const ValueKey('novelai-model-name'),
              controller: _controller,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                labelText: '模型名称',
                helperText: '填写渠道支持的完整模型名称',
                helperMaxLines: 2,
              ),
              validator: (value) {
                final model = value?.trim() ?? '';
                if (model.isEmpty) return '请输入模型名称';
                if (widget.existingModels.contains(model)) return '该模型已存在';
                return null;
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(onPressed: _submit, child: const Text('添加')),
        ],
      );
}

class _NovelAiProfileDialog extends StatefulWidget {
  final ApiEndpoint endpoint;
  final OfficialNovelAiProfile? profile;

  const _NovelAiProfileDialog({required this.endpoint, this.profile});

  @override
  State<_NovelAiProfileDialog> createState() => _NovelAiProfileDialogState();
}

class _NovelAiProfileDialogState extends State<_NovelAiProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _url;
  final _key = TextEditingController();
  late String _credentialUrl;
  late bool _loadingKey;
  bool _loadedFromStorage = false;
  bool _showKey = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.profile;
    _name = TextEditingController(text: existing?.name ?? '');
    final custom = existing != null && existing.isCustomBaseUrl;
    _url = TextEditingController(text: custom ? existing.baseUrl : '');
    _credentialUrl = NovelAiConnection.normalizeBaseUrl(_url.text);
    _loadingKey = existing != null;
    if (existing != null) {
      _loadKey(existing.id, _credentialUrl);
    }
  }

  Future<void> _loadKey(String profileId, String baseUrl) async {
    try {
      final value = await sl<OfficialNovelAiTokenStore>()
          .readForProfile(profileId, baseUrl);
      if (!mounted || baseUrl != _credentialUrl) return;
      setState(() {
        _key.text = value ?? '';
        _loadedFromStorage = (value ?? '').isNotEmpty;
        _loadingKey = false;
      });
    } catch (_) {
      if (!mounted || baseUrl != _credentialUrl) return;
      setState(() {
        _loadingKey = false;
        _error = '无法读取已保存的 API Key，请重新填写';
      });
    }
  }

  void _urlChanged(String value) {
    final baseUrl = NovelAiConnection.normalizeBaseUrl(value);
    if (baseUrl == _credentialUrl) return;
    final existing = widget.profile;
    if (existing == null) {
      setState(() {
        _credentialUrl = baseUrl;
        _error = null;
      });
      return;
    }
    final shouldReload = _loadedFromStorage || _key.text.trim().isEmpty;
    setState(() {
      _credentialUrl = baseUrl;
      if (shouldReload) {
        _key.clear();
        _loadedFromStorage = false;
        _loadingKey = true;
      }
      _error = null;
    });
    if (shouldReload) {
      _loadKey(existing.id, baseUrl);
    }
  }

  Future<void> _save() async {
    if (_saving || _loadingKey || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final existing = widget.profile;
      final baseUrl = NovelAiConnection.normalizeBaseUrl(_url.text);
      final profileId = existing?.id ?? const Uuid().v4();
      final tokenStore = sl<OfficialNovelAiTokenStore>();
      await tokenStore.writeForProfile(profileId, baseUrl, _key.text);
      if (existing != null &&
          existing.id != OfficialNovelAiProfile.defaultId &&
          existing.normalizedBaseUrl != baseUrl) {
        await tokenStore.deleteForProfile(
          existing.id,
          existing.normalizedBaseUrl,
        );
      }
      final nextProfile = OfficialNovelAiProfile(
        id: profileId,
        name: _name.text.trim(),
        baseUrl: baseUrl,
      );
      final currentProfiles = widget.endpoint.effectiveOfficialProfiles;
      final updatedProfiles = existing == null
          ? [...currentProfiles, nextProfile]
          : [
              for (final item in currentProfiles)
                item.id == existing.id ? nextProfile : item,
            ];
      final nextActiveId =
          existing == null ? profileId : widget.endpoint.activeProfileId;
      await sl<SettingsViewModel>().updateEndpoint(
        ImageProviderType.novelAi,
        widget.endpoint.withOfficialProfiles(
          updatedProfiles,
          activeProfileId: nextActiveId,
        ),
      );
      if (sl.isRegistered<GenerationViewModel>()) {
        await sl<GenerationViewModel>().loadModels();
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败，请重试';
        });
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final custom = NovelAiConnection.isCustomBaseUrl(_url.text);
    final isEdit = widget.profile != null;
    return PopScope(
      canPop: !_saving,
      child: ApiConfigDialog(
        title: isEdit ? '编辑 API Key 配置' : '添加 API Key 配置',
        content: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const ValueKey('novelai-profile-name'),
                  controller: _name,
                  readOnly: _saving,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: '渠道名称（可选）',
                    hintText: '例如：主号、备用号、中转站',
                    hintStyle:
                        TextStyle(color: colors.onSurface.withValues(alpha: .35)),
                    helperText: '留空将根据 URL 自动显示默认渠道名称',
                    helperMaxLines: 2,
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('novelai-channel-url'),
                  controller: _url,
                  readOnly: _saving,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: _urlChanged,
                  validator: (value) =>
                      NovelAiConnection.validateBaseUrl(value ?? ''),
                  decoration: InputDecoration(
                    labelText: 'URL（可选）',
                    hintText: ApiConstants.officialImageBaseUrl,
                    hintStyle:
                        TextStyle(color: colors.onSurface.withValues(alpha: .35)),
                    helperText: '留空使用 NovelAI 官方地址，也可填写兼容官渠协议的中转 URL',
                    helperMaxLines: 2,
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  key: const ValueKey('novelai-channel-key'),
                  controller: _key,
                  readOnly: _saving || _loadingKey,
                  obscureText: !_showKey,
                  autocorrect: false,
                  enableSuggestions: false,
                  onChanged: (_) => _loadedFromStorage = false,
                  decoration: InputDecoration(
                    labelText:
                        custom ? 'API Key' : 'API Key / Persistent API Token',
                    helperText: _loadingKey
                        ? '读取当前配置的 API Key…'
                        : custom
                            ? '填写该 URL 对应的 API Key'
                            : '填写 NovelAI 官方的 Persistent API Token',
                    helperMaxLines: 2,
                    suffixIcon: IconButton(
                      tooltip: _showKey ? '隐藏 API Key' : '显示 API Key',
                      onPressed: () => setState(() => _showKey = !_showKey),
                      icon: Icon(
                          _showKey
                              ? CupertinoIcons.eye_slash
                              : CupertinoIcons.eye,
                          size: 18),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!,
                      style: TextStyle(color: colors.error, fontSize: 12)),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _saving || _loadingKey ? null : _save,
            child: Text(_saving ? '保存中…' : '保存'),
          ),
        ],
      ),
    );
  }
}

class _EndpointCard extends StatefulWidget {
  final ImageProviderType provider;
  final ApiEndpoint endpoint;
  final bool isActive;
  final String? activeModel;

  const _EndpointCard({
    super.key,
    required this.provider,
    required this.endpoint,
    required this.isActive,
    required this.activeModel,
  });

  @override
  State<_EndpointCard> createState() => _EndpointCardState();
}

class _EndpointCardState extends State<_EndpointCard> {
  bool _expanded = false;
  bool _isTesting = false;
  String? _testStatus;

  String _displayName(ApiEndpoint endpoint) =>
      endpoint.name.isEmpty ? '未命名' : endpoint.name;

  Future<void> _runTest() async {
    setState(() {
      _isTesting = true;
      _testStatus = null;
    });
    try {
      final url = widget.endpoint.baseUrl
          .replaceAll(RegExp(r'/+$'), '')
          .replaceAll(RegExp(r'/v1$'), '')
          .replaceAll(RegExp(r'/origin$'), '');
      final stopwatch = Stopwatch()..start();
      await Dio().get('$url/v1/models',
          options: Options(
              headers: {'Authorization': 'Bearer ${widget.endpoint.apiKey}'}));
      stopwatch.stop();
      if (mounted) {
        setState(
            () => _testStatus = '连接成功 · ${stopwatch.elapsedMilliseconds}ms');
      }
    } on DioException catch (error) {
      if (mounted) {
        setState(() => _testStatus = error.response == null
            ? '连接失败：${error.type.name}'
            : '服务器返回 ${error.response!.statusCode}，但连接成功');
      }
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  Future<void> _activate(String model) async {
    await sl<SettingsViewModel>()
        .setActive(widget.provider, widget.endpoint.id, model);
    if (mounted) {
      showFloatingToast(context, '已切换到 ${widget.endpoint.name} · $model',
          icon: CupertinoIcons.checkmark_circle_fill);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final endpoint = widget.endpoint;
    return Column(
      children: [
        ApiEndpointHeader(
          onTap: () => setState(() => _expanded = !_expanded),
          title: _displayName(endpoint),
          url: endpoint.baseUrl.isEmpty ? '未填写 Base URL' : endpoint.baseUrl,
          active: widget.isActive,
          expanded: _expanded,
        ),
        if (_expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    OutlinedButton.icon(
                        onPressed: _isTesting ? null : _runTest,
                        icon: const Icon(CupertinoIcons.wifi, size: 16),
                        label: Text(_isTesting ? '测试中…' : '测试连接')),
                    OutlinedButton.icon(
                        onPressed: () =>
                            _showEditDialog(context, widget.provider, endpoint),
                        icon: const Icon(CupertinoIcons.pencil, size: 16),
                        label: const Text('编辑')),
                  ]),
                  if (_testStatus != null) ...[
                    const SizedBox(height: 8),
                    Text(_testStatus!,
                        style: TextStyle(
                            fontSize: 12, color: colors.onSurfaceVariant))
                  ],
                  const SizedBox(height: 16),
                  ApiModelList(
                    models: endpoint.models,
                    activeModel: widget.isActive ? widget.activeModel : null,
                    onSelected: _activate,
                  ),
                ]),
          ),
      ],
    );
  }
}

Future<void> _showEditDialog(BuildContext context, ImageProviderType provider,
        ApiEndpoint? existing) =>
    showDialog<void>(
      context: context,
      builder: (_) => ApiEndpointEditor(provider: provider, endpoint: existing),
    );
