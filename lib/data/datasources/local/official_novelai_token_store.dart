import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/domain/entities/api_endpoint.dart';
import 'package:nai_huishi/domain/entities/novelai_connection.dart';
import 'package:nai_huishi/domain/entities/official_novelai_profile.dart';

class OfficialNovelAiTokenStore {
  final FlutterSecureStorage _storage;

  OfficialNovelAiTokenStore([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  Future<String?> read() =>
      _storage.read(key: AppConstants.keyNovelAiOfficialToken);

  Future<void> write(String token) async {
    final normalized = token.trim();
    if (normalized.isEmpty) {
      await clear();
      return;
    }
    await _storage.write(
      key: AppConstants.keyNovelAiOfficialToken,
      value: normalized,
    );
  }

  Future<void> clear() =>
      _storage.delete(key: AppConstants.keyNovelAiOfficialToken);

  // A relay has its own credential. Changing the URL must never forward the
  // user's existing official token (or another relay's key) to a new host.
  String _relayKey(String baseUrl) =>
      '${AppConstants.keyNovelAiOfficialToken}_relay_${sha256.convert(utf8.encode(NovelAiConnection.normalizeBaseUrl(baseUrl)))}';

  Future<String?> readForBaseUrl(String baseUrl) =>
      NovelAiConnection.isCustomBaseUrl(baseUrl)
          ? _storage.read(key: _relayKey(baseUrl))
          : read();

  Future<void> writeForBaseUrl(String baseUrl, String token) async {
    if (!NovelAiConnection.isCustomBaseUrl(baseUrl)) {
      await write(token);
      return;
    }
    final key = _relayKey(baseUrl);
    final normalized = token.trim();
    if (normalized.isEmpty) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: normalized);
    }
  }

  bool _isDefaultProfile(String? profileId) =>
      profileId == null ||
      profileId.trim().isEmpty ||
      profileId.trim() == OfficialNovelAiProfile.defaultId;

  String _profileKey(String profileId, String baseUrl) =>
      '${AppConstants.keyNovelAiOfficialToken}_profile_${profileId.trim()}_${sha256.convert(utf8.encode(NovelAiConnection.normalizeBaseUrl(baseUrl)))}';

  Future<String?> readForProfile(String? profileId, String baseUrl) {
    if (_isDefaultProfile(profileId)) {
      return readForBaseUrl(baseUrl);
    }
    return _storage.read(key: _profileKey(profileId!, baseUrl));
  }

  Future<void> writeForProfile(
    String? profileId,
    String baseUrl,
    String token,
  ) async {
    if (_isDefaultProfile(profileId)) {
      await writeForBaseUrl(baseUrl, token);
      return;
    }
    final key = _profileKey(profileId!, baseUrl);
    final normalized = token.trim();
    if (normalized.isEmpty) {
      await _storage.delete(key: key);
    } else {
      await _storage.write(key: key, value: normalized);
    }
  }

  Future<void> deleteForProfile(String? profileId, String baseUrl) async {
    if (_isDefaultProfile(profileId)) {
      await writeForBaseUrl(baseUrl, '');
      return;
    }
    await _storage.delete(key: _profileKey(profileId!, baseUrl));
  }

  Future<String?> readForEndpoint(ApiEndpoint? endpoint) {
    if (endpoint == null) return read();
    final profile = endpoint.effectiveActiveOfficialProfile;
    return readForProfile(profile.id, profile.normalizedBaseUrl);
  }
}
