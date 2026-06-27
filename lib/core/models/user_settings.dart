/// User Settings model
/// Represents user preferences and app settings
class UserSettings {
  final String userId;
  final String? name;
  final String? email;
  final String? profileImageUrl;
  final UnitSystem unitSystem; // Metric or Imperial
  final bool darkMode; // Theme preference
  final bool notificationsEnabled;
  final bool maintenanceRemindersEnabled;
  final int maintenanceReminderDaysBefore; // Days before due date to remind
  final bool diagnosticAlertsEnabled; // Alert on new DTCs
  final bool autoScanEnabled; // Automatically scan on connection
  final String? defaultVehicleId; // Default vehicle to show
  final Map<String, dynamic>? customSettings; // Additional custom settings
  final DateTime createdAt;
  final DateTime? updatedAt;

  UserSettings({
    required this.userId,
    this.name,
    this.email,
    this.profileImageUrl,
    this.unitSystem = UnitSystem.metric,
    this.darkMode = true,
    this.notificationsEnabled = true,
    this.maintenanceRemindersEnabled = true,
    this.maintenanceReminderDaysBefore = 7,
    this.diagnosticAlertsEnabled = true,
    this.autoScanEnabled = false,
    this.defaultVehicleId,
    this.customSettings,
    DateTime? createdAt,
    this.updatedAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Create UserSettings from JSON
  factory UserSettings.fromJson(Map<String, dynamic> json) {
    return UserSettings(
      userId: json['userId'] as String,
      name: json['name'] as String?,
      email: json['email'] as String?,
      profileImageUrl: json['profileImageUrl'] as String?,
      unitSystem: UnitSystemExtension.fromString(
          json['unitSystem'] as String? ?? 'metric'),
      darkMode: json['darkMode'] as bool? ?? true,
      notificationsEnabled: json['notificationsEnabled'] as bool? ?? true,
      maintenanceRemindersEnabled:
          json['maintenanceRemindersEnabled'] as bool? ?? true,
      maintenanceReminderDaysBefore:
          json['maintenanceReminderDaysBefore'] as int? ?? 7,
      diagnosticAlertsEnabled:
          json['diagnosticAlertsEnabled'] as bool? ?? true,
      autoScanEnabled: json['autoScanEnabled'] as bool? ?? false,
      defaultVehicleId: json['defaultVehicleId'] as String?,
      customSettings: json['customSettings'] as Map<String, dynamic>?,
      createdAt: json['createdAt'] != null
          ? DateTime.parse(json['createdAt'] as String)
          : null,
      updatedAt: json['updatedAt'] != null
          ? DateTime.parse(json['updatedAt'] as String)
          : null,
    );
  }

  /// Convert UserSettings to JSON
  Map<String, dynamic> toJson() {
    return {
      'userId': userId,
      'name': name,
      'email': email,
      'profileImageUrl': profileImageUrl,
      'unitSystem': unitSystem.toString(),
      'darkMode': darkMode,
      'notificationsEnabled': notificationsEnabled,
      'maintenanceRemindersEnabled': maintenanceRemindersEnabled,
      'maintenanceReminderDaysBefore': maintenanceReminderDaysBefore,
      'diagnosticAlertsEnabled': diagnosticAlertsEnabled,
      'autoScanEnabled': autoScanEnabled,
      'defaultVehicleId': defaultVehicleId,
      'customSettings': customSettings,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt?.toIso8601String(),
    };
  }

  /// Get distance unit based on unit system
  String get distanceUnit => unitSystem == UnitSystem.metric ? 'km' : 'miles';

  /// Get speed unit based on unit system
  String get speedUnit =>
      unitSystem == UnitSystem.metric ? 'km/h' : 'mph';

  /// Get temperature unit based on unit system
  String get temperatureUnit =>
      unitSystem == UnitSystem.metric ? '°C' : '°F';

  /// Convert internal kilometers to the user's distance unit.
  double convertDistance(double kilometers) {
    if (unitSystem == UnitSystem.imperial) {
      return kilometers * 0.621371; // Convert to miles
    }
    return kilometers;
  }

  /// Convert kilometers to user distance/speed-family units.
  double convertDistanceFromKm(double kilometers) {
    return convertDistance(kilometers);
  }

  /// Convert a user-entered distance value into internal kilometers.
  double toKilometers(double valueInCurrentUnit) {
    if (unitSystem == UnitSystem.imperial) {
      return valueInCurrentUnit * 1.60934;
    }
    return valueInCurrentUnit;
  }

  /// Create a copy with updated fields
  UserSettings copyWith({
    String? userId,
    String? name,
    String? email,
    String? profileImageUrl,
    UnitSystem? unitSystem,
    bool? darkMode,
    bool? notificationsEnabled,
    bool? maintenanceRemindersEnabled,
    int? maintenanceReminderDaysBefore,
    bool? diagnosticAlertsEnabled,
    bool? autoScanEnabled,
    String? defaultVehicleId,
    Map<String, dynamic>? customSettings,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return UserSettings(
      userId: userId ?? this.userId,
      name: name ?? this.name,
      email: email ?? this.email,
      profileImageUrl: profileImageUrl ?? this.profileImageUrl,
      unitSystem: unitSystem ?? this.unitSystem,
      darkMode: darkMode ?? this.darkMode,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      maintenanceRemindersEnabled:
          maintenanceRemindersEnabled ?? this.maintenanceRemindersEnabled,
      maintenanceReminderDaysBefore:
          maintenanceReminderDaysBefore ?? this.maintenanceReminderDaysBefore,
      diagnosticAlertsEnabled:
          diagnosticAlertsEnabled ?? this.diagnosticAlertsEnabled,
      autoScanEnabled: autoScanEnabled ?? this.autoScanEnabled,
      defaultVehicleId: defaultVehicleId ?? this.defaultVehicleId,
      customSettings: customSettings ?? this.customSettings,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? DateTime.now(),
    );
  }
}

/// Unit System enumeration
enum UnitSystem {
  metric, // Kilometers, Celsius, etc.
  imperial, // Miles, Fahrenheit, etc.
}

/// Extension for UnitSystem to add utility methods
extension UnitSystemExtension on UnitSystem {
  static UnitSystem fromString(String value) {
    return UnitSystem.values.firstWhere(
      (e) => e.toString().split('.').last == value,
      orElse: () => UnitSystem.metric,
    );
  }
}
