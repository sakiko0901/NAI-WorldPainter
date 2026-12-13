import 'package:equatable/equatable.dart';
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/domain/entities/novelai_connection.dart';
import 'package:nai_huishi/domain/entities/official_novelai_profile.dart';

/// 单个中转站配置（API 端点）
class ApiEndpoint extends Equatable {
  final String id;
  final String name;
  final String baseUrl;
  final String apiKey;
  final List<String> models;
  final String protocol;

  /// Null preserves the channel default for configurations saved before this
  /// setting existed (official on, custom relay off).
  final bool? streamEnabled;

  /// Multi-profile entries for the NovelAI official-protocol endpoint.
  final List<OfficialNovelAiProfile> profiles;
  final String? activeProfileId;

  const ApiEndpoint({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.apiKey,
    required this.models,
    this.protocol = 'openaiChat',
    this.streamEnabled,
    this.profiles = const [],
    this.activeProfileId,
  });

  List<OfficialNovelAiProfile> get effectiveOfficialProfiles {
    if (profiles.isNotEmpty) return profiles;
    return [
      OfficialNovelAiProfile(
        id: OfficialNovelAiProfile.defaultId,
        name: OfficialNovelAiProfile.normalizeLegacyName(name),
        baseUrl: NovelAiConnection.normalizeBaseUrl(baseUrl),
      ),
    ];
  }

  OfficialNovelAiProfile get effectiveActiveOfficialProfile {
    final list = effectiveOfficialProfiles;
    final targetId = activeProfileId;
    if (targetId != null && targetId.isNotEmpty) {
      final matched = list.where((profile) => profile.id == targetId);
      if (matched.isNotEmpty) return matched.first;
    }
    return list.first;
  }

  ApiEndpoint withOfficialProfiles(
    List<OfficialNovelAiProfile> nextProfiles, {
    String? activeProfileId,
  }) {
    final seenIds = <String>{};
    final normalized = <OfficialNovelAiProfile>[];
    for (final profile in nextProfiles) {
      final trimmedId = profile.id.trim();
      if (trimmedId.isEmpty || !seenIds.add(trimmedId)) continue;
      normalized.add(OfficialNovelAiProfile(
        id: trimmedId,
        name: profile.name.trim(),
        baseUrl: profile.normalizedBaseUrl,
      ));
    }
    if (normalized.isEmpty) {
      normalized.add(
        const OfficialNovelAiProfile(id: OfficialNovelAiProfile.defaultId),
      );
    }
    final targetId = activeProfileId ?? this.activeProfileId;
    final matched = normalized.where((profile) => profile.id == targetId);
    final active = matched.isNotEmpty ? matched.first : normalized.first;
    return copyWith(
      name: active.displayName,
      baseUrl: active.normalizedBaseUrl,
      apiKey: '',
      protocol: AppConstants.novelAiOfficialProtocol,
      profiles: normalized,
      activeProfileId: active.id,
    );
  }

  ApiEndpoint copyWith({
    String? id,
    String? name,
    String? baseUrl,
    String? apiKey,
    List<String>? models,
    String? protocol,
    bool? streamEnabled,
    List<OfficialNovelAiProfile>? profiles,
    String? activeProfileId,
  }) {
    List<OfficialNovelAiProfile>? updatedProfiles = profiles;
    if (baseUrl != null && profiles == null && this.profiles.isNotEmpty) {
      final normalizedUrl = NovelAiConnection.normalizeBaseUrl(baseUrl);
      final targetId = activeProfileId ?? this.activeProfileId;
      final activeIndex =
          this.profiles.indexWhere((profile) => profile.id == targetId);
      final indexToUpdate = activeIndex >= 0 ? activeIndex : 0;
      updatedProfiles = [
        for (var i = 0; i < this.profiles.length; i++)
          i == indexToUpdate
              ? this.profiles[i].copyWith(baseUrl: normalizedUrl)
              : this.profiles[i],
      ];
    }
    return ApiEndpoint(
      id: id ?? this.id,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      apiKey: apiKey ?? this.apiKey,
      models: models ?? this.models,
      protocol: protocol ?? this.protocol,
      streamEnabled: streamEnabled ?? this.streamEnabled,
      profiles: updatedProfiles ?? this.profiles,
      activeProfileId: activeProfileId ?? this.activeProfileId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'base_url': baseUrl,
        'api_key': apiKey,
        'models': models,
        'protocol': protocol,
        if (streamEnabled != null) 'stream_enabled': streamEnabled,
        if (profiles.isNotEmpty)
          'profiles': profiles.map((profile) => profile.toJson()).toList(),
        if (activeProfileId != null) 'active_profile_id': activeProfileId,
      };

  factory ApiEndpoint.fromJson(Map<String, dynamic> json) => ApiEndpoint(
        id: json['id'] as String,
        name: json['name'] as String? ?? '',
        baseUrl: json['base_url'] as String? ?? '',
        apiKey: json['api_key'] as String? ?? '',
        models: (json['models'] as List?)?.map((e) => e as String).toList() ??
            const [],
        protocol: json['protocol'] as String? ?? 'openaiChat',
        streamEnabled: json['stream_enabled'] as bool?,
        profiles: (json['profiles'] as List?)
                ?.whereType<Map>()
                .map((e) => OfficialNovelAiProfile.fromJson(
                      Map<String, dynamic>.from(e),
                    ))
                .toList() ??
            const [],
        activeProfileId: json['active_profile_id'] as String?,
      );

  @override
  List<Object?> get props => [
        id,
        name,
        baseUrl,
        apiKey,
        models,
        protocol,
        streamEnabled,
        profiles,
        activeProfileId,
      ];
}
