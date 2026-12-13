import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/core/constants/api_constants.dart';
import 'package:nai_huishi/data/datasources/local/settings_local_datasource.dart';
import 'package:nai_huishi/domain/entities/generation_task.dart';
import 'package:nai_huishi/domain/entities/official_novelai_profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('upgrades use the new agent and subsequent custom edits persist',
      () async {
    SharedPreferences.setMockInitialValues({'llm_system_prompt': '旧自定义提示词'});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsLocalDatasource(prefs);
    expect(settings.getLlmSystemPrompt(), AppConstants.defaultLlmSystemPrompt);
    await settings.setLlmSystemPrompt('新版内编辑的提示词');
    await prefs.reload();
    expect(SettingsLocalDatasource(prefs).getLlmSystemPrompt(), '新版内编辑的提示词');
    await settings.setLlmSystemPrompt(AppConstants.defaultLlmSystemPrompt);
    expect(settings.getLlmSystemPrompt(), AppConstants.defaultLlmSystemPrompt);
  });

  test(
      'all advanced draft values survive reload including seed zero and random',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final settings = SettingsLocalDatasource(prefs);
    await settings.setSeedDraft(0);
    await settings.setStepsDraft(21);
    await settings.setScaleDraft(6.5);
    await settings.setCfgRescaleDraft(0.4);
    await settings.setSelectedSamplerDraft('k_dpm_2');
    await settings.setSelectedNoiseScheduleDraft('karras');
    await prefs.reload();
    final restored = SettingsLocalDatasource(prefs);
    expect(restored.getSeedDraft(), 0);
    expect(restored.getStepsDraft(), 21);
    expect(restored.getScaleDraft(), 6.5);
    expect(restored.getCfgRescaleDraft(), 0.4);
    expect(restored.getSelectedSamplerDraft(), 'k_dpm_2');
    expect(restored.getSelectedNoiseScheduleDraft(), 'karras');
    await restored.setSeedDraft(null);
    await prefs.reload();
    expect(SettingsLocalDatasource(prefs).getSeedDraft(), isNull);
  });

  for (final baseUrl in [
    ApiConstants.officialImageBaseUrl,
    'https://relay.example/native',
  ]) {
    test('added official model survives normalization and restart at $baseUrl',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final datasource = SettingsLocalDatasource(prefs);
      final endpoint = datasource.getEndpoints(ImageProviderType.novelAi).single;
      await datasource.setEndpoints(ImageProviderType.novelAi, [
        endpoint.copyWith(
          baseUrl: baseUrl,
          streamEnabled: false,
          models: const [
            '  channel-model-vNext  ',
            '',
            'channel-model-vNext',
            'nai-diffusion-5-full',
          ],
        ),
      ]);
      final restored = SettingsLocalDatasource(prefs)
          .getEndpoints(ImageProviderType.novelAi)
          .single;
      expect(restored.models,
          [...ApiConstants.officialNovelAiModels, 'channel-model-vNext']);
      expect(restored.baseUrl, baseUrl);
      expect(restored.streamEnabled, isFalse);
    });
  }

  test(
      'NovelAI streaming preference survives endpoint normalization and restart',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    var datasource = SettingsLocalDatasource(prefs);
    expect(
        datasource
            .getEndpoints(ImageProviderType.novelAi)
            .single
            .streamEnabled,
        isNull);
    for (final enabled in [false, true]) {
      final endpoint = datasource.getEndpoints(ImageProviderType.novelAi).single;
      await datasource.setEndpoints(ImageProviderType.novelAi, [
        endpoint.copyWith(streamEnabled: enabled),
      ]);
      datasource = SettingsLocalDatasource(prefs);
      final restored =
          datasource.getEndpoints(ImageProviderType.novelAi).single;
      expect(restored.streamEnabled, enabled);
      // Editing another channel property must retain the saved preference.
      await datasource.setEndpoints(ImageProviderType.novelAi, [
        restored.copyWith(baseUrl: 'https://relay.example'),
      ]);
      expect(
          SettingsLocalDatasource(prefs)
              .getEndpoints(ImageProviderType.novelAi)
              .single
              .streamEnabled,
          enabled);
    }
  });

  test('inpaint role drafts persist separately from text generation roles',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final datasource = SettingsLocalDatasource(prefs);
    const original = [CharacterSpec(prompt: 'original')];
    const inpaint = [
      CharacterSpec(prompt: 'blue hair', uc: 'hat'),
      CharacterSpec(
          prompt: 'red hair', uc: 'glasses', centerX: .7, centerY: .4),
    ];
    await datasource.setCharactersDraft(original);
    await datasource.setInpaintCharactersDraft(inpaint);
    final reopened = SettingsLocalDatasource(prefs);
    expect(reopened.getCharactersDraft(), original);
    expect(reopened.getInpaintCharactersDraft(), inpaint);
    await reopened.setInpaintCharactersDraft(const []);
    expect(reopened.getInpaintCharactersDraft(), isEmpty);
    expect(reopened.getCharactersDraft(), original);
  });

  test('NovelAI 迁移时移除 7877 与 ikun 并仅保留官方渠道', () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyImageProviderNovelAiEndpoints: jsonEncode([
        {
          'id': AppConstants.novelAiChatCompletionsEndpointId,
          'name': '7877',
          'protocol': AppConstants.novelAiChatCompletionsProtocol,
          'base_url': 'https://7877.example',
          'api_key': '7877-key',
          'models': ['legacy-7877'],
        },
        {
          'id': AppConstants.novelAiImageGenerationsEndpointId,
          'name': 'ikun',
          'protocol': AppConstants.novelAiImageGenerationsProtocol,
          'base_url': 'https://ikun.example',
          'api_key': 'ikun-key',
          'models': ['legacy-ikun'],
        },
        {
          'id': AppConstants.novelAiOfficialEndpointId,
          'name': 'NovelAI 自定义渠道',
          'protocol': AppConstants.novelAiOfficialProtocol,
          'base_url': 'https://relay.example/official/',
          'api_key': '',
          'models': ['nai-diffusion-5-full', 'custom-official'],
          'stream_enabled': false,
        },
      ]),
      AppConstants.keyImageProviderNovelAiActiveEndpointId:
          AppConstants.novelAiImageGenerationsEndpointId,
      AppConstants.keyImageProviderNovelAiActiveModel: 'legacy-ikun',
    });
    final datasource =
        SettingsLocalDatasource(await SharedPreferences.getInstance());
    final endpoints = datasource.getEndpoints(ImageProviderType.novelAi);

    expect(endpoints, hasLength(1));
    final official = endpoints.single;
    expect(official.id, AppConstants.novelAiOfficialEndpointId);
    expect(official.protocol, AppConstants.novelAiOfficialProtocol);
    expect(official.baseUrl, 'https://relay.example/official');
    expect(official.name, 'NovelAI 自定义渠道');
    expect(official.streamEnabled, isFalse);
    expect(
      official.models,
      [...ApiConstants.officialNovelAiModels, 'custom-official'],
    );
    expect(official.profiles, hasLength(1));
    expect(official.profiles.single.id, OfficialNovelAiProfile.defaultId);
    expect(official.profiles.single.name, isEmpty);
    expect(
      official.profiles.single.baseUrl,
      'https://relay.example/official',
    );
    expect(
      datasource.getActiveEndpointId(ImageProviderType.novelAi),
      AppConstants.novelAiOfficialEndpointId,
    );
    expect(
      datasource.getActiveModel(ImageProviderType.novelAi),
      ApiConstants.officialNovelAiModels.first,
    );
  });

  test('新配置默认仅使用 NovelAI 官渠与默认配置项', () async {
    SharedPreferences.setMockInitialValues({});
    final datasource =
        SettingsLocalDatasource(await SharedPreferences.getInstance());
    final endpoints = datasource.getEndpoints(ImageProviderType.novelAi);

    expect(endpoints, hasLength(1));
    final official = endpoints.single;
    expect(official.id, AppConstants.novelAiOfficialEndpointId);
    expect(official.protocol, AppConstants.novelAiOfficialProtocol);
    expect(official.name, 'NovelAI 官方');
    expect(official.baseUrl, ApiConstants.officialImageBaseUrl);
    expect(official.models, ApiConstants.officialNovelAiModels);
    expect(official.profiles, hasLength(1));
    expect(official.activeProfileId, OfficialNovelAiProfile.defaultId);
  });

  test('NovelAI 支持多个自定义渠道名称、URL 与默认配置切换并持久化', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final datasource = SettingsLocalDatasource(prefs);
    final official = datasource.getEndpoints(ImageProviderType.novelAi).single;

    final updated = official.withOfficialProfiles(
      const [
        OfficialNovelAiProfile(
          id: OfficialNovelAiProfile.defaultId,
          name: '主号',
          baseUrl: ApiConstants.officialImageBaseUrl,
        ),
        OfficialNovelAiProfile(
          id: 'backup-1',
          name: '备用中转',
          baseUrl: 'https://relay-a.example/nai/',
        ),
      ],
      activeProfileId: 'backup-1',
    );

    await datasource.setEndpoints(ImageProviderType.novelAi, [updated]);

    final reopened = SettingsLocalDatasource(prefs);
    final saved = reopened.getEndpoints(ImageProviderType.novelAi);
    expect(saved, hasLength(1));
    expect(saved.single.activeProfileId, 'backup-1');
    expect(saved.single.name, '备用中转');
    expect(saved.single.baseUrl, 'https://relay-a.example/nai');
    expect(saved.single.apiKey, isEmpty);
    expect(saved.single.profiles, const [
      OfficialNovelAiProfile(
        id: OfficialNovelAiProfile.defaultId,
        name: '主号',
        baseUrl: ApiConstants.officialImageBaseUrl,
      ),
      OfficialNovelAiProfile(
        id: 'backup-1',
        name: '备用中转',
        baseUrl: 'https://relay-a.example/nai',
      ),
    ]);
  });

  test('参考模式与批量数量会使用合法范围', () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyReferenceModeDraft: 'precise',
      AppConstants.keyBatchCount: 99,
    });
    final preferences = await SharedPreferences.getInstance();
    final datasource = SettingsLocalDatasource(preferences);

    expect(datasource.getReferenceModeDraft(), ReferenceMode.precise);
    expect(datasource.getBatchCount(), AppConstants.maxBatchCount);

    await datasource.setReferenceModeDraft(ReferenceMode.vibe);
    await datasource.setBatchCount(0);

    expect(datasource.getReferenceModeDraft(), ReferenceMode.vibe);
    expect(datasource.getBatchCount(), 1);
  });

  test('NovelAI 自定义官方协议 URL 在重启后保留，留空恢复官渠', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final datasource = SettingsLocalDatasource(prefs);
    final endpoint = datasource.getEndpoints(ImageProviderType.novelAi).single;
    await datasource.setEndpoints(ImageProviderType.novelAi, [
      endpoint.copyWith(baseUrl: 'https://relay.example/novelai/'),
    ]);

    final reopened = SettingsLocalDatasource(prefs);
    final saved = reopened.getEndpoints(ImageProviderType.novelAi);
    expect(saved.single.baseUrl, 'https://relay.example/novelai');
    expect(saved.single.protocol, AppConstants.novelAiOfficialProtocol);
    expect(saved.single.apiKey, isEmpty);

    await reopened.setEndpoints(ImageProviderType.novelAi, [
      saved.single.copyWith(baseUrl: '  '),
    ]);
    expect(
      SettingsLocalDatasource(prefs)
          .getEndpoints(ImageProviderType.novelAi)
          .single
          .baseUrl,
      ApiConstants.officialImageBaseUrl,
    );
  });

  test('Precise 草稿会保留保真度', () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyPreciseReferencesDraft: jsonEncode([
        {
          'path': 'reference.png',
          'reference_type': 'style',
          'strength': 0.7,
          'fidelity': 0.4,
        },
      ]),
    });
    final preferences = await SharedPreferences.getInstance();
    final datasource = SettingsLocalDatasource(preferences);

    final references = await datasource.getPreciseReferencesDraft();

    expect(references, hasLength(1));
    expect(references.single.path, 'reference.png');
    expect(references.single.referenceType, 'style');
    expect(references.single.strength, 0.7);
    final saved = jsonDecode(
      preferences.getString(AppConstants.keyPreciseReferencesDraft)!,
    ) as List;
    expect(saved.single['fidelity'], 0.4);
  });

  test('角色精细参考不会迁移或在读取时清空', () async {
    SharedPreferences.setMockInitialValues({
      AppConstants.keyCharactersDraft: jsonEncode([
        {
          'prompt': 'girl',
          'uc': '',
          'enabled': true,
          'reference_images': [
            {
              'path': 'legacy.png',
              'strength': 0.6,
              'information_extracted': 0.3,
            },
          ],
        },
      ]),
    });
    final preferences = await SharedPreferences.getInstance();
    final datasource = SettingsLocalDatasource(preferences);

    final references = await datasource.getPreciseReferencesDraft();
    final characterReference =
        datasource.getCharactersDraft().single.referenceImages.single;

    expect(references, isEmpty);
    expect(
      preferences.containsKey(AppConstants.keyPreciseReferencesDraft),
      isFalse,
    );
    expect(characterReference.path, 'legacy.png');
    expect(characterReference.strength, 0.6);
    expect(characterReference.informationExtracted, 0.3);
  });
}
