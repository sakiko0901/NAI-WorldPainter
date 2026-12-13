import 'package:equatable/equatable.dart';
import 'package:nai_huishi/core/constants/api_constants.dart';
import 'package:nai_huishi/domain/entities/novelai_connection.dart';

/// A single official-protocol NovelAI connection profile (channel name + URL).
/// Credentials are stored separately in [OfficialNovelAiTokenStore].
class OfficialNovelAiProfile extends Equatable {
  static const String defaultId = 'default';

  final String id;
  final String name;
  final String baseUrl;

  const OfficialNovelAiProfile({
    required this.id,
    this.name = '',
    this.baseUrl = ApiConstants.officialImageBaseUrl,
  });

  String get normalizedBaseUrl => NovelAiConnection.normalizeBaseUrl(baseUrl);

  bool get isCustomBaseUrl => NovelAiConnection.isCustomBaseUrl(baseUrl);

  String get displayName {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return isCustomBaseUrl ? 'NovelAI 自定义渠道' : 'NovelAI 官方';
  }

  /// Normalizes pre-profile endpoint names so default labels remain adaptive
  /// when switching between official and custom URLs.
  static String normalizeLegacyName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed == 'NovelAI 官方' ||
        trimmed == 'NovelAI 自定义渠道') {
      return '';
    }
    return trimmed;
  }

  OfficialNovelAiProfile copyWith({
    String? id,
    String? name,
    String? baseUrl,
  }) {
    return OfficialNovelAiProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name.trim(),
        'base_url': normalizedBaseUrl,
      };

  factory OfficialNovelAiProfile.fromJson(Map<String, dynamic> json) {
    final rawId = (json['id'] as String? ?? '').trim();
    return OfficialNovelAiProfile(
      id: rawId.isEmpty ? defaultId : rawId,
      name: (json['name'] as String? ?? '').trim(),
      baseUrl: NovelAiConnection.normalizeBaseUrl(
        json['base_url'] as String? ?? '',
      ),
    );
  }

  @override
  List<Object?> get props => [id, name, baseUrl];
}
