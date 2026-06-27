import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cai_app/core/models/user_settings.dart';

class SettingsService extends ChangeNotifier {
  static const String _key = 'user_settings';

  UserSettings _settings = UserSettings(userId: 'local_user');
  UserSettings get settings => _settings;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString(_key);
    if (json != null) {
      _settings = UserSettings.fromJson(jsonDecode(json) as Map<String, dynamic>);
    }
  }

  Future<void> update(UserSettings updated) async {
    _settings = updated;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(_settings.toJson()));
    notifyListeners();
  }
}
