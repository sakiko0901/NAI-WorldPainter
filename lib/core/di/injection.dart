import 'package:nai_huishi/core/services/tag_completion_service.dart';
import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:sqflite/sqflite.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nai_huishi/core/services/app_update_install_guard.dart';
import 'package:nai_huishi/core/services/app_update_service.dart';
import 'package:nai_huishi/data/datasources/app_update_platform.dart';
import 'package:nai_huishi/data/datasources/remote/app_update_source.dart';

import 'package:nai_huishi/data/datasources/local/database_helper.dart';
import 'package:nai_huishi/data/datasources/local/daily_stats_local_datasource.dart';
import 'package:nai_huishi/data/datasources/local/generated_image_cleanup.dart';
import 'package:nai_huishi/data/datasources/local/inpaint_workspace_draft_store.dart';
import 'package:nai_huishi/data/datasources/local/llm_chat_local_datasource.dart';
import 'package:nai_huishi/data/datasources/local/official_novelai_token_store.dart';
import 'package:nai_huishi/data/datasources/local/settings_local_datasource.dart';
import 'package:nai_huishi/data/datasources/remote/llm_api_service.dart';
import 'package:nai_huishi/data/datasources/remote/novelai_api_service.dart';
import 'package:nai_huishi/data/datasources/remote/official_novelai_api_service.dart';
import 'package:nai_huishi/data/datasources/remote/gpt_api_service.dart';
import 'package:nai_huishi/data/datasources/remote/nano_banana_api_service.dart';
import 'package:nai_huishi/data/datasources/remote/bing_search_service.dart';
import 'package:nai_huishi/data/datasources/remote/danbooru_api_service.dart';
import 'package:nai_huishi/data/datasources/remote/wd_tagger_api_service.dart';
import 'package:nai_huishi/core/services/comic_asset_store.dart';
import 'package:nai_huishi/data/repositories/artist_prompt_repository_impl.dart';
import 'package:nai_huishi/data/repositories/character_reference_catalog_repository.dart';
import 'package:nai_huishi/data/repositories/comic_project_repository_impl.dart';
import 'package:nai_huishi/data/repositories/generation_repository_impl.dart';
import 'package:nai_huishi/data/repositories/history_repository_impl.dart';
import 'package:nai_huishi/data/repositories/llm_chat_repository_impl.dart';
import 'package:nai_huishi/data/repositories/preset_repository_impl.dart';
import 'package:nai_huishi/data/repositories/prompt_memory_repository_impl.dart';
import 'package:nai_huishi/data/repositories/prompt_template_repository_impl.dart';
import 'package:nai_huishi/data/repositories/settings_repository_impl.dart';
import 'package:nai_huishi/data/repositories/style_preset_repository_impl.dart';
import 'package:nai_huishi/data/repositories/vibe_encoding_repository_impl.dart';
import 'package:nai_huishi/domain/agents/agent_loop.dart';
import 'package:nai_huishi/domain/agents/tool_registry.dart';
import 'package:nai_huishi/domain/agents/tools/get_memories_tool.dart';
import 'package:nai_huishi/domain/agents/tools/save_memory_tool.dart';
import 'package:nai_huishi/domain/agents/tools/read_current_prompts_tool.dart';
import 'package:nai_huishi/domain/agents/tools/remove_character_tool.dart';
import 'package:nai_huishi/domain/agents/tools/write_prompt_tool.dart';
import 'package:nai_huishi/domain/agents/tools/ask_user_tool.dart';
import 'package:nai_huishi/domain/agents/tools/search_danbooru_tool.dart';
import 'package:nai_huishi/domain/agents/tools/generate_image_tool.dart';
import 'package:nai_huishi/domain/agents/tools/upscale_image_tool.dart';
import 'package:nai_huishi/domain/agents/tools/save_image_tool.dart';
import 'package:nai_huishi/domain/agents/tools/upload_to_pixiv_tool.dart';
import 'package:nai_huishi/domain/repositories/artist_prompt_repository.dart';
import 'package:nai_huishi/domain/repositories/comic_project_repository.dart';
import 'package:nai_huishi/domain/repositories/generation_repository.dart';
import 'package:nai_huishi/domain/repositories/history_repository.dart';
import 'package:nai_huishi/domain/repositories/llm_chat_repository.dart';
import 'package:nai_huishi/domain/repositories/preset_repository.dart';
import 'package:nai_huishi/domain/repositories/prompt_memory_repository.dart';
import 'package:nai_huishi/domain/repositories/prompt_template_repository.dart';
import 'package:nai_huishi/domain/repositories/settings_repository.dart';
import 'package:nai_huishi/domain/repositories/style_preset_repository.dart';
import 'package:nai_huishi/domain/repositories/vibe_encoding_repository.dart';
import 'package:nai_huishi/domain/usecases/manage_artist_prompts.dart';
import 'package:nai_huishi/domain/usecases/manage_comic_projects.dart';
import 'package:nai_huishi/domain/usecases/generate_image.dart';
import 'package:nai_huishi/domain/services/comic_generation_coordinator.dart';
import 'package:nai_huishi/domain/services/comic_rasterizer.dart';
import 'package:nai_huishi/domain/services/comic_task_builder.dart';
import 'package:nai_huishi/domain/services/tiled_img2img_service.dart';
import 'package:nai_huishi/domain/usecases/get_history.dart';
import 'package:nai_huishi/domain/usecases/manage_llm_chat.dart';
import 'package:nai_huishi/domain/usecases/manage_presets.dart';
import 'package:nai_huishi/domain/usecases/manage_prompt_memories.dart';
import 'package:nai_huishi/domain/usecases/manage_prompt_templates.dart';
import 'package:nai_huishi/domain/usecases/manage_settings.dart';
import 'package:nai_huishi/domain/usecases/manage_style_presets.dart';
import 'package:nai_huishi/domain/usecases/manage_vibe_encodings.dart';
import 'package:nai_huishi/domain/usecases/save_image.dart';
import 'package:nai_huishi/domain/usecases/calibrate_with_danbooru.dart';
import 'package:nai_huishi/domain/usecases/extract_keywords.dart';
import 'package:nai_huishi/domain/usecases/search_danbooru_tags.dart';
import 'package:nai_huishi/domain/usecases/upscale_image.dart';
import 'package:nai_huishi/domain/repositories/super_resolution_repository.dart';
import 'package:nai_huishi/data/datasources/super_resolution_channel.dart';
import 'package:nai_huishi/data/repositories/super_resolution_repository_impl.dart';
import 'package:nai_huishi/core/queue/generation_queue.dart';
import 'package:nai_huishi/core/network/robust_http_adapter.dart';
import 'package:nai_huishi/presentation/viewmodels/artist_prompt_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/comic_project_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/director_tools_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/generation_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/history_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/llm_chat_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/preset_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/prompt_memory_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/prompt_template_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/settings_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/style_preset_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/super_resolution_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/image_tag_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/vibe_encoding_viewmodel.dart';
import 'package:nai_huishi/domain/usecases/analyze_image_tags.dart';
import 'package:nai_huishi/domain/entities/online_gallery.dart';
import 'package:nai_huishi/domain/repositories/online_gallery_repository.dart';
import 'package:nai_huishi/data/repositories/online_gallery_repository_impl.dart';
import 'package:nai_huishi/data/datasources/local/online_gallery_local_store.dart';
import 'package:nai_huishi/data/datasources/local/online_gallery_media_store.dart';
import 'package:nai_huishi/data/datasources/remote/gallery/gallery_http.dart';
import 'package:nai_huishi/data/datasources/remote/gallery/gallery_api_adapter.dart';
import 'package:nai_huishi/data/datasources/remote/gallery/gallery_catalog_adapter.dart';

// Pixiv
import 'package:nai_huishi/core/services/pixiv_upload_queue_service.dart';
import 'package:nai_huishi/data/datasources/local/pixiv_image_cloaker.dart';
import 'package:nai_huishi/data/datasources/local/pixiv_settings_local_datasource.dart';
import 'package:nai_huishi/data/datasources/local/pixiv_title_generator.dart';
import 'package:nai_huishi/data/datasources/remote/pixiv_api_service.dart';
import 'package:nai_huishi/data/repositories/pixiv_settings_repository_impl.dart';
import 'package:nai_huishi/data/repositories/pixiv_upload_repository_impl.dart';
import 'package:nai_huishi/domain/repositories/pixiv_settings_repository.dart';
import 'package:nai_huishi/domain/repositories/pixiv_upload_repository.dart';
import 'package:nai_huishi/domain/usecases/manage_pixiv_settings.dart';
import 'package:nai_huishi/domain/usecases/suggest_pixiv_tags.dart';
import 'package:nai_huishi/domain/usecases/upload_to_pixiv.dart';
import 'package:nai_huishi/presentation/viewmodels/pixiv_queue_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/pixiv_settings_viewmodel.dart';
import 'package:nai_huishi/presentation/viewmodels/pixiv_upload_viewmodel.dart';

final sl = GetIt.instance;

Future<void> configureDependencies() async {
  final prefs = await SharedPreferences.getInstance();
  sl.registerSingleton<SharedPreferences>(prefs);
  sl.registerSingleton<AppUpdateInstallGuard>(AppUpdateInstallGuard(),
      dispose: (guard) => guard.dispose());
  sl.registerLazySingleton<AppUpdateService>(
    () => AppUpdateService(
      source: AppUpdateSource(),
      platform: AppUpdatePlatform(),
      preferences: prefs,
      installGuard: sl<AppUpdateInstallGuard>(),
    ),
    dispose: (service) => service.dispose(),
  );

  final db = await DatabaseHelper.instance.database;
  try {
    await GeneratedImageCleanup(db, prefs).runIfDue();
  } catch (error) {
    debugPrint('[Storage] Image cleanup deferred: ${error.runtimeType}');
  }
  sl.registerSingleton<Database>(db);
  sl.registerSingleton<DailyStatsLocalDatasource>(
      DailyStatsLocalDatasource(db));

  sl.registerSingleton<Dio>(createRobustDio());

  sl.registerSingleton<SettingsLocalDatasource>(
      SettingsLocalDatasource(sl<SharedPreferences>()));
  sl.registerSingleton<InpaintWorkspaceDraftStore>(
      InpaintWorkspaceDraftStore(sl<SharedPreferences>()));
  sl.registerSingleton<OfficialNovelAiTokenStore>(OfficialNovelAiTokenStore());
  sl.registerSingleton<OfficialNovelAiApiService>(OfficialNovelAiApiService());
  sl.registerSingleton<NovelAiApiService>(NovelAiApiService(sl<Dio>()));
  sl.registerSingleton<GptApiService>(GptApiService(sl<Dio>()));
  sl.registerSingleton<NanoBananaApiService>(NanoBananaApiService(sl<Dio>()));
  sl.registerSingleton<LlmApiService>(LlmApiService(sl<Dio>()));
  sl.registerSingleton<BingSearchService>(BingSearchService());
  sl.registerSingleton<DanbooruApiService>(DanbooruApiService());
  sl.registerSingleton<WdTaggerApiService>(WdTaggerApiService(sl<Dio>()));
  sl.registerSingleton<LlmChatLocalDatasource>(
      LlmChatLocalDatasource(sl<Database>()));

  // 旧 3 角色 9 key + 旧单配置 → 供应商+绑定 迁移
  sl<SettingsLocalDatasource>().migrateLegacyLlm3RoleToProvider();

  final settingsRepo = SettingsRepositoryImpl(sl<SettingsLocalDatasource>());
  settingsRepo.setApiService(sl<NovelAiApiService>());
  sl.registerSingleton<SettingsRepository>(settingsRepo);

  sl.registerSingleton<VibeEncodingRepository>(
      VibeEncodingRepositoryImpl(sl<Database>()));
  sl.registerSingleton<ComicAssetStore>(ComicAssetStore());
  sl.registerSingleton<ComicProjectRepository>(
    ComicProjectRepositoryImpl(sl<Database>(), sl<ComicAssetStore>()),
  );
  sl.registerSingleton<GenerationRepository>(GenerationRepositoryImpl(
    apiService: sl<NovelAiApiService>(),
    officialApiService: sl<OfficialNovelAiApiService>(),
    officialTokenStore: sl<OfficialNovelAiTokenStore>(),
    gptApiService: sl<GptApiService>(),
    nanoApiService: sl<NanoBananaApiService>(),
    settingsRepo: sl<SettingsRepository>(),
    vibeEncodingRepo: sl<VibeEncodingRepository>(),
  ));
  sl.registerSingleton<HistoryRepository>(
      HistoryRepositoryImpl(sl<Database>()));
  sl.registerSingleton<PresetRepository>(PresetRepositoryImpl(sl<Database>()));
  sl.registerSingleton<PromptMemoryRepository>(
      PromptMemoryRepositoryImpl(sl<Database>()));
  sl.registerSingleton<PromptTemplateRepository>(
      PromptTemplateRepositoryImpl(sl<Database>()));
  sl.registerSingleton<StylePresetRepository>(
      StylePresetRepositoryImpl(sl<Database>()));
  sl.registerSingleton<ArtistPromptRepository>(
      ArtistPromptRepositoryImpl(sl<Database>()));
  sl.registerSingleton<LlmChatRepository>(LlmChatRepositoryImpl(
    local: sl<LlmChatLocalDatasource>(),
    api: sl<LlmApiService>(),
  ));

  sl.registerSingleton<GenerationQueue>(GenerationQueue(
    sl<GenerationRepository>(),
    sl<HistoryRepository>(),
    updateGuard: sl<AppUpdateInstallGuard>(),
  ));
  sl.registerSingleton<TiledImg2ImgService>(
      TiledImg2ImgService(sl<GenerationQueue>()));
  sl.registerSingleton<ComicTaskBuilder>(ComicTaskBuilder());
  sl.registerSingleton<ComicGenerationCoordinator>(
    ComicGenerationCoordinator(
      sl<GenerationQueue>(),
      sl<ComicAssetStore>(),
      sl<ComicTaskBuilder>(),
      updateGuard: sl<AppUpdateInstallGuard>(),
    ),
  );
  sl.registerSingleton<ComicRasterizer>(ComicRasterizer());

  sl.registerSingleton<GenerateImageUseCase>(GenerateImageUseCase(
    sl<HistoryRepository>(),
  ));
  sl.registerSingleton<GetHistoryUseCase>(
      GetHistoryUseCase(sl<HistoryRepository>()));
  sl.registerSingleton<ManagePresetsUseCase>(
      ManagePresetsUseCase(sl<PresetRepository>()));
  sl.registerSingleton<ManagePromptMemoriesUseCase>(
      ManagePromptMemoriesUseCase(sl<PromptMemoryRepository>()));
  sl.registerSingleton<ManagePromptTemplatesUseCase>(
      ManagePromptTemplatesUseCase(sl<PromptTemplateRepository>()));
  sl.registerSingleton<ManageSettingsUseCase>(
      ManageSettingsUseCase(sl<SettingsRepository>()));
  sl.registerSingleton<ManageStylePresetsUseCase>(
      ManageStylePresetsUseCase(sl<StylePresetRepository>()));
  sl.registerLazySingleton<CharacterReferenceCatalogRepository>(
      CharacterReferenceCatalogRepository.new);
  sl.registerLazySingleton<GalleryHttp>(
      () => GalleryHttp(GalleryHttp.createDio()),
      dispose: (client) => client.dio.close(force: true));
  sl.registerLazySingleton<OnlineGalleryRepository>(() {
    final http = sl<GalleryHttp>();
    final credentials = OnlineGalleryCredentialStore();
    final api = GalleryApiAdapter(http, gelbooruCredentials: credentials.read);
    final catalogs = GalleryCatalogAdapter(http);
    return OnlineGalleryRepositoryImpl(
      adapters: {
        for (final source in OnlineGallerySource.values)
          source: source == OnlineGallerySource.quickTag ||
                  source == OnlineGallerySource.tagsGallery
              ? catalogs
              : api,
      },
      local: OnlineGalleryLocalStore(sl<SharedPreferences>()),
      credentials: credentials,
      media: OnlineGalleryMediaStore(http),
      styles: sl<ManageStylePresetsUseCase>(),
    );
  });
  sl.registerSingleton<ManageVibeEncodingsUseCase>(
      ManageVibeEncodingsUseCase(sl<VibeEncodingRepository>()));
  sl.registerSingleton<ManageComicProjectsUseCase>(
      ManageComicProjectsUseCase(sl<ComicProjectRepository>()));
  sl.registerSingleton<ManageArtistPromptsUseCase>(
      ManageArtistPromptsUseCase(sl<ArtistPromptRepository>()));
  sl.registerSingleton<ManageLlmChatUseCase>(
      ManageLlmChatUseCase(sl<LlmChatRepository>()));
  sl.registerSingleton<SaveImageUseCase>(
      SaveImageUseCase(sl<HistoryRepository>()));
  sl.registerSingleton<CalibrateWithDanbooruUseCase>(
      CalibrateWithDanbooruUseCase(sl<DanbooruApiService>()));
  sl.registerSingleton<ExtractKeywordsUseCase>(
      ExtractKeywordsUseCase(sl<LlmApiService>()));
  sl.registerSingleton<SearchDanbooruTagsUseCase>(
      SearchDanbooruTagsUseCase(sl<DanbooruApiService>()));

  // 图片超分
  sl.registerSingleton<SuperResolutionChannel>(SuperResolutionChannel());
  sl.registerSingleton<SuperResolutionRepository>(
      SuperResolutionRepositoryImpl(sl<SuperResolutionChannel>()));
  sl.registerSingleton<UpscaleImageUseCase>(
      UpscaleImageUseCase(sl<SuperResolutionRepository>()));

  sl.registerSingleton<AnalyzeImageTagsUseCase>(AnalyzeImageTagsUseCase(
    remote: sl<WdTaggerApiService>(),
  ));

  // ── Pixiv 投稿 UseCase（Tool 需要，提前注册） ──
  sl.registerSingleton<PixivSettingsLocalDatasource>(
      PixivSettingsLocalDatasource(sl<SharedPreferences>()));
  sl.registerSingleton<PixivApiService>(PixivApiService());
  sl.registerSingleton<PixivImageCloaker>(PixivImageCloaker());
  sl.registerSingleton<PixivTitleGenerator>(
      PixivTitleGenerator(sl<PixivSettingsLocalDatasource>()));
  sl.registerSingleton<PixivSettingsRepository>(
      PixivSettingsRepositoryImpl(sl<PixivSettingsLocalDatasource>()));
  sl.registerSingleton<PixivUploadRepository>(PixivUploadRepositoryImpl(
      sl<PixivApiService>(), sl<PixivSettingsLocalDatasource>()));
  sl.registerSingleton<ManagePixivSettingsUseCase>(
      ManagePixivSettingsUseCase(sl<PixivSettingsRepository>()));
  sl.registerSingleton<SuggestPixivTagsUseCase>(
      SuggestPixivTagsUseCase(sl<PixivUploadRepository>()));
  sl.registerSingleton<UploadToPixivUseCase>(
      UploadToPixivUseCase(sl<PixivUploadRepository>()));
  sl.registerSingleton<PixivUploadQueueService>(PixivUploadQueueService(
    sl<PixivApiService>(),
    sl<PixivSettingsLocalDatasource>(),
    sl<PixivImageCloaker>(),
    updateGuard: sl<AppUpdateInstallGuard>(),
  ));

  // ── GenerationViewModel 注册为 lazySingleton，便于 Tool 复用同一实例 ──
  sl.registerLazySingleton<GenerationViewModel>(() => GenerationViewModel(
        generateImage: sl<GenerateImageUseCase>(),
        manageSettings: sl<ManageSettingsUseCase>(),
        saveImage: sl<SaveImageUseCase>(),
        queue: sl<GenerationQueue>(),
        tiledImg2Img: sl<TiledImg2ImgService>(),
        officialApi: sl<OfficialNovelAiApiService>(),
        officialTokenStore: sl<OfficialNovelAiTokenStore>(),
        dailyStats: sl<DailyStatsLocalDatasource>(),
        updateGuard: sl<AppUpdateInstallGuard>(),
      ));
  sl.registerFactory<SuperResolutionViewModel>(() => SuperResolutionViewModel(
        sl<UpscaleImageUseCase>(),
        sl<SaveImageUseCase>(),
        updateGuard: sl<AppUpdateInstallGuard>(),
      ));
  sl.registerFactory<DirectorToolsViewModel>(() => DirectorToolsViewModel(
        sl<NovelAiApiService>(),
        sl<OfficialNovelAiApiService>(),
        sl<OfficialNovelAiTokenStore>(),
        sl<ManageSettingsUseCase>(),
        sl<SaveImageUseCase>(),
        updateGuard: sl<AppUpdateInstallGuard>(),
      ));
  sl.registerLazySingleton<HistoryViewModel>(
      () => HistoryViewModel(sl<GetHistoryUseCase>(), sl<GenerationQueue>()));
  sl.registerFactory<PresetViewModel>(
      () => PresetViewModel(sl<ManagePresetsUseCase>()));
  sl.registerFactory<PromptMemoryViewModel>(
      () => PromptMemoryViewModel(sl<ManagePromptMemoriesUseCase>()));
  sl.registerFactory<PromptTemplateViewModel>(
      () => PromptTemplateViewModel(sl<ManagePromptTemplatesUseCase>()));
  sl.registerLazySingleton<SettingsViewModel>(
      () => SettingsViewModel(sl<ManageSettingsUseCase>()));
  sl.registerFactory<StylePresetViewModel>(
      () => StylePresetViewModel(sl<ManageStylePresetsUseCase>()));
  sl.registerFactory<VibeEncodingViewModel>(
      () => VibeEncodingViewModel(sl<ManageVibeEncodingsUseCase>()));
  sl.registerFactory<ArtistPromptViewModel>(
      () => ArtistPromptViewModel(sl<ManageArtistPromptsUseCase>()));
  sl.registerFactory<ComicProjectViewModel>(() => ComicProjectViewModel(
        manage: sl<ManageComicProjectsUseCase>(),
        coordinator: sl<ComicGenerationCoordinator>(),
        rasterizer: sl<ComicRasterizer>(),
        assetStore: sl<ComicAssetStore>(),
        saveImage: sl<SaveImageUseCase>(),
        generation: sl<GenerationViewModel>(),
      ));
  // 图片解析
  sl.registerFactory<ImageTagViewModel>(() => ImageTagViewModel(
        useCase: sl<AnalyzeImageTagsUseCase>(),
      ));

  // ── Agent 工具与循环 ──
  final toolRegistry = ToolRegistry()
    ..register(GetMemoriesTool(sl<ManagePromptMemoriesUseCase>()))
    ..register(SaveMemoryTool(sl<ManagePromptMemoriesUseCase>()))
    ..register(ReadCurrentPromptsTool(sl<GenerationViewModel>()))
    ..register(WritePromptTool(sl<GenerationViewModel>()))
    ..register(RemoveCharacterTool(sl<GenerationViewModel>()))
    ..register(ClearCharactersTool(sl<GenerationViewModel>()))
    ..register(AskUserTool())
    ..register(SearchDanbooruTool(sl<DanbooruApiService>(),
        catalog: TagCompletionService.instance.catalog))
    ..register(GenerateImageTool(sl<GenerationViewModel>()))
    ..register(UpscaleImageTool(sl<UpscaleImageUseCase>()))
    ..register(SaveImageTool(sl<SaveImageUseCase>(), sl<HistoryRepository>()))
    ..register(UploadToPixivTool(sl<UploadToPixivUseCase>()));
  sl.registerSingleton<ToolRegistry>(toolRegistry);

  // AgentLoop 注册为 factory：每次 sendUserMessage 时创建新实例并传入本次的 onRequireConfirmation 回调
  sl.registerFactory<AgentLoop>(() => AgentLoop(
        api: sl<LlmApiService>(),
        registry: sl<ToolRegistry>(),
      ));

  sl.registerLazySingleton<LlmChatViewModel>(() {
    // 设置 ViewModel 静态依赖
    LlmChatViewModel.apiServiceSingleton = sl<LlmApiService>();
    LlmChatViewModel.toolRegistrySingleton = sl<ToolRegistry>();
    return LlmChatViewModel(
      manageChat: sl<ManageLlmChatUseCase>(),
      manageSettings: sl<ManageSettingsUseCase>(),
      memories: sl<ManagePromptMemoriesUseCase>(),
      genVm: sl<GenerationViewModel>(),
      analyzeImageTags: sl<AnalyzeImageTagsUseCase>(),
      getHistory: sl<GetHistoryUseCase>(),
      saveImage: sl<SaveImageUseCase>(),
      updateGuard: sl<AppUpdateInstallGuard>(),
    );
  });

  // ── Pixiv 投稿 UI ViewModel ──
  sl.registerFactory<PixivSettingsViewModel>(
      () => PixivSettingsViewModel(sl<ManagePixivSettingsUseCase>()));
  sl.registerFactory<PixivUploadViewModel>(() => PixivUploadViewModel(
        upload: sl<UploadToPixivUseCase>(),
        suggest: sl<SuggestPixivTagsUseCase>(),
        settingsUC: sl<ManagePixivSettingsUseCase>(),
        titleGen: sl<PixivTitleGenerator>(),
        queue: sl<PixivUploadQueueService>(),
      ));
  sl.registerFactory<PixivQueueViewModel>(
      () => PixivQueueViewModel(sl<PixivUploadQueueService>()));
}
