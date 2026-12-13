import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/core/constants/api_constants.dart';
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/core/di/injection.dart';
import 'package:nai_huishi/data/datasources/local/official_novelai_token_store.dart';
import 'package:nai_huishi/data/datasources/remote/official_novelai_api_service.dart';
import 'package:nai_huishi/domain/entities/api_endpoint.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/domain/entities/novelai_connection.dart';
import 'package:nai_huishi/domain/entities/official_novelai_profile.dart';
import 'package:nai_huishi/presentation/app_theme.dart';
import 'package:nai_huishi/presentation/pages/api_config_page.dart';
import 'package:nai_huishi/presentation/pages/settings_page.dart';
import 'package:nai_huishi/presentation/viewmodels/settings_viewmodel.dart';
import 'package:nai_huishi/presentation/widgets/tools/tools_quota_card.dart';

void main() {
  late _SettingsFake settings;
  late _TokenStoreFake tokens;
  late _OfficialApiFake api;

  setUp(() async {
    await sl.reset();
    settings = _SettingsFake();
    tokens = _TokenStoreFake();
    api = _OfficialApiFake();
    sl.registerSingleton<SettingsViewModel>(settings);
    sl.registerSingleton<OfficialNovelAiTokenStore>(tokens);
    sl.registerSingleton<OfficialNovelAiApiService>(api);
  });

  tearDown(() async {
    await sl.reset();
    settings.dispose();
  });

  for (final custom in [false, true]) {
    testWidgets('adds and selects a model in the native channel custom=$custom',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      settings.endpoint = settings.endpoint.copyWith(
        baseUrl: custom ? 'https://relay.example' : '',
        streamEnabled: false,
      );
      await tester.pumpWidget(MaterialApp(
        theme: buildNaiHuishiTheme(Brightness.dark),
        home: const ApiConfigPage(),
      ));
      await tester.pumpAndSettle();
      expect(find.text('7877'), findsNothing);
      expect(find.text('ikun'), findsNothing);
      expect(
        find.text(custom ? 'NovelAI 自定义渠道' : 'NovelAI 官方'),
        findsAtLeastNWidgets(1),
      );

      final addModel = find.byKey(const ValueKey('novelai-add-model'));
      await tester.ensureVisible(addModel);
      await tester.pumpAndSettle();
      await tester.tap(addModel);
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('novelai-model-name'));
      await tester.enterText(field, '  ');
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(find.text('请输入模型名称'), findsOneWidget);
      await tester.enterText(field, ApiConstants.officialNovelAiModels.first);
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(find.text('该模型已存在'), findsOneWidget);
      await tester.enterText(field, '  channel-model-vNext  ');
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(settings.endpoint.models.last, 'channel-model-vNext');
      expect(settings.endpoint.streamEnabled, isFalse);
      final modelRow =
          find.byKey(const ValueKey('api-model-channel-model-vNext'));
      await tester.ensureVisible(modelRow);
      await tester.pumpAndSettle();
      await tester.tap(modelRow);
      await tester.pumpAndSettle();
      expect(settings.selectedModel, 'channel-model-vNext');
      expect(tester.widget<ListTile>(modelRow).selected, isTrue);
      expect(api.accountRequests, 0);
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('streaming switch saves and restores on page reopen',
      (tester) async {
    Future<void> openPage() async {
      await tester.pumpWidget(MaterialApp(
        theme: buildNaiHuishiTheme(Brightness.dark),
        home: const ApiConfigPage(),
      ));
      await tester.pumpAndSettle();
    }

    final toggle = find.byKey(const ValueKey('novelai-streaming-switch'));
    await openPage();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.endpoint.streamEnabled, isFalse);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    await openPage();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(settings.endpoint.streamEnabled, isTrue);
    expect(api.accountRequests, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom URL saves a separate key and blank URL restores official',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiTheme(Brightness.dark),
      home: const ApiConfigPage(),
    ));
    await tester.pumpAndSettle();
    final editBtn = find.byKey(
      const ValueKey('novelai-profile-edit-${OfficialNovelAiProfile.defaultId}'),
    );
    await tester.ensureVisible(editBtn);
    await tester.pumpAndSettle();
    await tester.tap(editBtn);
    await tester.pumpAndSettle();

    final nameFinder = find.byKey(const ValueKey('novelai-profile-name'));
    final urlFinder = find.byKey(const ValueKey('novelai-channel-url'));
    final keyFinder = find.byKey(const ValueKey('novelai-channel-key'));
    expect(tester.widget<TextFormField>(nameFinder).controller!.text, isEmpty);
    expect(tester.widget<TextFormField>(urlFinder).controller!.text, isEmpty);
    final field = tester.widget<TextField>(
        find.descendant(of: urlFinder, matching: find.byType(TextField)));
    expect(field.decoration!.hintText, ApiConstants.officialImageBaseUrl);
    expect(tester.widget<TextFormField>(keyFinder).controller!.text,
        'official-token');

    await tester.enterText(urlFinder, 'https://relay.example/novelai');
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(keyFinder).controller!.text, isEmpty);
    await tester.enterText(keyFinder, 'third-party-key');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(settings.endpoint.baseUrl, 'https://relay.example/novelai');
    expect(tokens.saved[ApiConstants.officialImageBaseUrl], 'official-token');
    expect(tokens.saved['https://relay.example/novelai'], 'third-party-key');
    expect(find.text('NovelAI 自定义渠道'), findsAtLeastNWidgets(1));
    expect(find.text('验证 Token'), findsNothing);
    expect(api.accountRequests, 0);

    await tester.ensureVisible(editBtn);
    await tester.pumpAndSettle();
    await tester.tap(editBtn);
    await tester.pumpAndSettle();
    await tester.enterText(urlFinder, '');
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(keyFinder).controller!.text,
        'official-token');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(settings.endpoint.baseUrl, ApiConstants.officialImageBaseUrl);
    expect(find.text('NovelAI 官方'), findsAtLeastNWidgets(1));
    expect(find.text('验证 Token'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'adds multiple profiles with custom channel names, switches manually, and deletes',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiTheme(Brightness.dark),
      home: const ApiConfigPage(),
    ));
    await tester.pumpAndSettle();

    Future<void> addProfile({
      required String name,
      required String url,
      required String key,
    }) async {
      final addBtn = find.byKey(const ValueKey('novelai-add-profile'));
      await tester.ensureVisible(addBtn);
      await tester.pumpAndSettle();
      await tester.tap(addBtn);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('novelai-profile-name')), name);
      if (url.isNotEmpty) {
        await tester.enterText(
            find.byKey(const ValueKey('novelai-channel-url')), url);
      }
      await tester.enterText(
          find.byKey(const ValueKey('novelai-channel-key')), key);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
    }

    await addProfile(name: '官方主号', url: '', key: 'token-main');
    final mainId = settings.endpoint.activeProfileId!;
    expect(settings.endpoint.name, '官方主号');
    expect(settings.endpoint.baseUrl, ApiConstants.officialImageBaseUrl);

    await addProfile(name: '备用官方', url: '', key: 'token-backup');
    final backupId = settings.endpoint.activeProfileId!;
    expect(backupId, isNot(mainId));
    expect(settings.endpoint.name, '备用官方');

    await addProfile(
      name: '我的中转站',
      url: 'https://relay.example/v1',
      key: 'relay-key-1',
    );
    final relayId = settings.endpoint.activeProfileId!;
    expect(settings.endpoint.name, '我的中转站');
    expect(settings.endpoint.baseUrl, 'https://relay.example/v1');
    expect(find.text('验证 Token'), findsNothing);

    final mainRow = find.byKey(ValueKey('novelai-profile-$mainId'));
    await tester.ensureVisible(mainRow);
    await tester.pumpAndSettle();
    await tester.tap(mainRow);
    await tester.pumpAndSettle();
    expect(settings.endpoint.activeProfileId, mainId);
    expect(settings.endpoint.name, '官方主号');

    final verifyBtn = find.byKey(const ValueKey('novelai-verify-token'));
    await tester.ensureVisible(verifyBtn);
    await tester.pumpAndSettle();
    await tester.tap(verifyBtn);
    await tester.pumpAndSettle();
    expect(api.verifiedTokens, ['token-main']);

    final backupRow = find.byKey(ValueKey('novelai-profile-$backupId'));
    await tester.ensureVisible(backupRow);
    await tester.pumpAndSettle();
    await tester.tap(backupRow);
    await tester.pumpAndSettle();
    expect(settings.endpoint.activeProfileId, backupId);
    await tester.ensureVisible(verifyBtn);
    await tester.pumpAndSettle();
    await tester.tap(verifyBtn);
    await tester.pumpAndSettle();
    expect(api.verifiedTokens, ['token-main', 'token-backup']);

    final deleteBackup =
        find.byKey(ValueKey('novelai-profile-delete-$backupId'));
    await tester.ensureVisible(deleteBackup);
    await tester.pumpAndSettle();
    await tester.tap(deleteBackup);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();

    expect(
      settings.endpoint.profiles.map((p) => p.id),
      [OfficialNovelAiProfile.defaultId, mainId, relayId],
    );
    expect(
      await tokens.readForProfile(backupId, ApiConstants.officialImageBaseUrl),
      isNull,
    );
    expect(
      settings.endpoint.activeProfileId,
      OfficialNovelAiProfile.defaultId,
    );

    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('edits channel name on existing profile and persists custom name',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiTheme(Brightness.dark),
      home: const ApiConfigPage(),
    ));
    await tester.pumpAndSettle();
    final editBtn = find.byKey(
      const ValueKey('novelai-profile-edit-${OfficialNovelAiProfile.defaultId}'),
    );
    await tester.tap(editBtn);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('novelai-profile-name')),
      '常用官渠',
    );
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(settings.endpoint.name, '常用官渠');
    expect(settings.endpoint.effectiveActiveOfficialProfile.name, '常用官渠');
    expect(find.text('常用官渠'), findsAtLeastNWidgets(1));
    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final mode in AppearanceMode.values) {
    testWidgets('renders NovelAI config cleanly in ${mode.name}',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 720);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      settings.endpoint = settings.endpoint.withOfficialProfiles(const [
        OfficialNovelAiProfile(
          id: OfficialNovelAiProfile.defaultId,
          name: '主账号',
          baseUrl: ApiConstants.officialImageBaseUrl,
        ),
        OfficialNovelAiProfile(
          id: 'p2',
          name: '超长自定义渠道名称测试防止窄屏溢出',
          baseUrl: 'https://relay.example/novelai/custom',
        ),
      ], activeProfileId: 'p2');
      await tester.pumpWidget(MaterialApp(
        theme: buildNaiHuishiAppearanceTheme(mode),
        home: const ApiConfigPage(),
      ));
      await tester.pumpAndSettle();
      expect(find.text('7877'), findsNothing);
      expect(find.text('ikun'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('custom channel hides quota and skips official account requests',
      (tester) async {
    settings.endpoint =
        settings.endpoint.copyWith(baseUrl: 'https://relay.example/novelai');
    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiTheme(Brightness.dark),
      home: SettingsPage(
        appearanceMode: AppearanceMode.dark,
        onAppearanceChanged: (_) {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(ToolsQuotaCard), findsNothing);
    expect(tokens.officialReads, 0);
    expect(api.accountRequests, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('official subscription expiry loads and refreshes with quota',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiTheme(Brightness.dark),
      home: SettingsPage(
        appearanceMode: AppearanceMode.dark,
        onAppearanceChanged: (_) {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('2026-11-30 08:50'), findsOneWidget);
    api.expiresAt = DateTime(2026, 12, 30, 8, 50);
    await tester.tap(find.byKey(const ValueKey('tools-quota-refresh')));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-30 08:50'), findsOneWidget);
    expect(find.text('2026-11-30 08:50'), findsNothing);
    expect(api.accountRequests, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'switching between two official profiles reloads SettingsPage quota with active token',
      (tester) async {
    await tokens.writeForProfile(
      'second',
      ApiConstants.officialImageBaseUrl,
      'second-token',
    );
    settings.endpoint = settings.endpoint.withOfficialProfiles(const [
      OfficialNovelAiProfile(
        id: OfficialNovelAiProfile.defaultId,
        name: '一号',
      ),
      OfficialNovelAiProfile(
        id: 'second',
        name: '二号',
      ),
    ], activeProfileId: OfficialNovelAiProfile.defaultId);

    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiTheme(Brightness.dark),
      home: SettingsPage(
        appearanceMode: AppearanceMode.dark,
        onAppearanceChanged: (_) {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(api.v5UsageTokens, ['official-token']);

    await settings.updateEndpoint(
      ImageProviderType.novelAi,
      settings.endpoint.withOfficialProfiles(
        settings.endpoint.profiles,
        activeProfileId: 'second',
      ),
    );
    await tester.pumpAndSettle();
    expect(api.v5UsageTokens, ['official-token', 'second-token']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching to custom clears an already visible official quota',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildNaiHuishiTheme(Brightness.dark),
      home: SettingsPage(
        appearanceMode: AppearanceMode.dark,
        onAppearanceChanged: (_) {},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(ToolsQuotaCard), findsOneWidget);
    expect(api.accountRequests, 1);
    await settings.updateEndpoint(ImageProviderType.novelAi,
        settings.endpoint.copyWith(baseUrl: 'https://relay.example'));
    await tester.pumpAndSettle();
    expect(find.byType(ToolsQuotaCard), findsNothing);
    expect(api.accountRequests, 1);
  });
}

class _SettingsFake extends ChangeNotifier implements SettingsViewModel {
  String? selectedModel;
  ApiEndpoint endpoint = const ApiEndpoint(
    id: AppConstants.novelAiOfficialEndpointId,
    name: 'NovelAI 官方',
    baseUrl: ApiConstants.officialImageBaseUrl,
    apiKey: '',
    models: ApiConstants.officialNovelAiModels,
    protocol: AppConstants.novelAiOfficialProtocol,
  );

  @override
  Future<void> loadSettings() async {}

  @override
  List<ApiEndpoint> endpoints(ImageProviderType provider) =>
      provider == ImageProviderType.novelAi ? [endpoint] : [];

  @override
  String? activeEndpointId(ImageProviderType provider) => endpoint.id;

  @override
  String? activeModel(ImageProviderType provider) =>
      selectedModel ?? endpoint.models.first;

  @override
  Future<void> setActive(
      ImageProviderType provider, String endpointId, String? model) async {
    selectedModel = model;
    notifyListeners();
  }

  @override
  Future<void> updateEndpoint(
      ImageProviderType provider, ApiEndpoint value) async {
    endpoint = value;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TokenStoreFake extends OfficialNovelAiTokenStore {
  final saved = <String, String>{
    ApiConstants.officialImageBaseUrl: 'official-token',
  };
  int officialReads = 0;

  bool _isDefault(String? profileId) =>
      profileId == null ||
      profileId.trim().isEmpty ||
      profileId.trim() == OfficialNovelAiProfile.defaultId;

  String _key(String? profileId, String baseUrl) {
    final normalizedUrl = NovelAiConnection.normalizeBaseUrl(baseUrl);
    if (_isDefault(profileId)) return normalizedUrl;
    return '${profileId!.trim()}|$normalizedUrl';
  }

  @override
  Future<String?> read() async {
    officialReads++;
    return saved[ApiConstants.officialImageBaseUrl];
  }

  @override
  Future<String?> readForBaseUrl(String baseUrl) async {
    final normalized = NovelAiConnection.normalizeBaseUrl(baseUrl);
    if (!NovelAiConnection.isCustomBaseUrl(normalized)) {
      return read();
    }
    return saved[normalized];
  }

  @override
  Future<void> writeForBaseUrl(String baseUrl, String token) async {
    final normalized = NovelAiConnection.normalizeBaseUrl(baseUrl);
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      saved.remove(normalized);
    } else {
      saved[normalized] = trimmed;
    }
  }

  @override
  Future<String?> readForProfile(String? profileId, String baseUrl) async {
    if (_isDefault(profileId)) {
      return readForBaseUrl(baseUrl);
    }
    if (!NovelAiConnection.isCustomBaseUrl(baseUrl)) {
      officialReads++;
    }
    return saved[_key(profileId, baseUrl)];
  }

  @override
  Future<void> writeForProfile(
      String? profileId, String baseUrl, String token) async {
    if (_isDefault(profileId)) {
      await writeForBaseUrl(baseUrl, token);
      return;
    }
    final key = _key(profileId, baseUrl);
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      saved.remove(key);
    } else {
      saved[key] = trimmed;
    }
  }

  @override
  Future<void> deleteForProfile(String? profileId, String baseUrl) async {
    if (_isDefault(profileId)) {
      saved.remove(NovelAiConnection.normalizeBaseUrl(baseUrl));
      return;
    }
    saved.remove(_key(profileId, baseUrl));
  }
}

class _OfficialApiFake extends OfficialNovelAiApiService {
  int accountRequests = 0;
  final verifiedTokens = <String>[];
  final v5UsageTokens = <String>[];
  DateTime expiresAt = DateTime(2026, 11, 30, 8, 50);

  @override
  Future<OfficialNovelAiV5Usage?> fetchV5Usage(String token) async {
    accountRequests++;
    v5UsageTokens.add(token);
    return OfficialNovelAiV5Usage(
      percent: 90,
      isNegative: false,
      tier: 3,
      expiresAt: expiresAt,
      fixedTrainingStepsLeft: 1000,
    );
  }

  @override
  Future<OfficialNovelAiAccount> verifyToken(String token) async {
    accountRequests++;
    verifiedTokens.add(token);
    return const OfficialNovelAiAccount();
  }
}
