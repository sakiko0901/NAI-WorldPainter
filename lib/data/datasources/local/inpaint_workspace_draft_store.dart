import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:nai_huishi/core/constants/app_constants.dart';
import 'package:nai_huishi/domain/entities/inpaint_workspace.dart';

/// Persists the inpaint workspace editing draft across Android process kills
/// so source images, mask strokes, applied layers, and candidates survive
/// cold restarts.
class InpaintWorkspaceDraftStore {
  InpaintWorkspaceDraftStore(this._preferences);

  final SharedPreferences _preferences;

  InpaintWorkspaceDraft? load() {
    final raw = _preferences.getString(AppConstants.keyInpaintWorkspaceDraft);
    if (raw == null || raw.isEmpty) return null;
    try {
      return InpaintWorkspaceDraft.tryFromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> save(InpaintWorkspaceDraft draft) async {
    await _preferences.setString(
      AppConstants.keyInpaintWorkspaceDraft,
      jsonEncode(draft.toJson()),
    );
  }

  Future<void> clear() async {
    await _preferences.remove(AppConstants.keyInpaintWorkspaceDraft);
  }
}
