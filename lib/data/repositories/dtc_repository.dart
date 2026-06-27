import 'dart:convert';
import 'package:flutter/services.dart';

/// Repository for DTC (Diagnostic Trouble Code) descriptions
/// Loads DTC codes from local JSON file
class DTCRepository {
  static const String _assetPath = 'assets/dtcmapping.json';
  Map<String, String>? _dtcMap;
  Future<void>? _loadFuture;

  /// Get DTC description by code (e.g., "P0133")
  Future<String?> getDescription(String code) async {
    await _ensureLoaded();
    return _dtcMap?[code.toUpperCase()];
  }

  /// Get descriptions for multiple codes
  Future<Map<String, String>> getDescriptions(List<String> codes) async {
    await _ensureLoaded();

    final descriptions = <String, String>{};
    for (final code in codes) {
      final desc = _dtcMap?[code.toUpperCase()];
      descriptions[code] = desc ?? 'No description available';
    }
    return descriptions;
  }

  /// Ensure DTC codes are loaded from local JSON file
  Future<void> _ensureLoaded() async {
    if (_dtcMap != null) return;
    _loadFuture ??= _loadOnce();
    await _loadFuture!;
  }

  Future<void> _loadOnce() async {
    try {
      final String jsonString = await rootBundle.loadString(_assetPath);
      final jsonData = json.decode(jsonString) as Map<String, dynamic>;
      _dtcMap = jsonData.map((key, value) => MapEntry(key, value.toString()));
    } catch (e) {
      _dtcMap = {};
    }
  }

  /// Check if a code exists in the database
  Future<bool> codeExists(String code) async {
    await _ensureLoaded();
    return _dtcMap?.containsKey(code.toUpperCase()) ?? false;
  }

  /// Get all available codes
  Future<List<String>> getAllCodes() async {
    await _ensureLoaded();
    return _dtcMap?.keys.toList() ?? [];
  }
}
