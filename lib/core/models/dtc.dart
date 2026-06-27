/// Diagnostic Trouble Code (DTC) model
/// Represents an OBD-II diagnostic trouble code
class DTC {
  final String code; // e.g., "P0301", "P0420", "B1234"
  final String description;
  final DTCStatus status;
  final DTCType type;
  final DateTime? firstDetected;
  final DateTime? lastDetected;
  final int? freezeFrameNumber;
  final Map<String, dynamic>? freezeFrameData; // Additional data at time of detection

  DTC({
    required this.code,
    required this.description,
    required this.status,
    required this.type,
    this.firstDetected,
    this.lastDetected,
    this.freezeFrameNumber,
    this.freezeFrameData,
  });

  /// Create a DTC from JSON
  factory DTC.fromJson(Map<String, dynamic> json) {
    return DTC(
      code: json['code'] as String,
      description: json['description'] as String,
      status: DTCStatusExtension.fromString(json['status'] as String),
      type: DTCTypeExtension.fromCode(json['code'] as String),
      firstDetected: json['firstDetected'] != null
          ? DateTime.parse(json['firstDetected'] as String)
          : null,
      lastDetected: json['lastDetected'] != null
          ? DateTime.parse(json['lastDetected'] as String)
          : null,
      freezeFrameNumber: json['freezeFrameNumber'] as int?,
      freezeFrameData: json['freezeFrameData'] as Map<String, dynamic>?,
    );
  }

  /// Convert DTC to JSON
  Map<String, dynamic> toJson() {
    return {
      'code': code,
      'description': description,
      'status': status.toString(),
      'type': type.toString(),
      'firstDetected': firstDetected?.toIso8601String(),
      'lastDetected': lastDetected?.toIso8601String(),
      'freezeFrameNumber': freezeFrameNumber,
      'freezeFrameData': freezeFrameData,
    };
  }

  /// Check if the DTC is currently active
  bool get isActive => status == DTCStatus.active;

  /// Check if the DTC is pending
  bool get isPending => status == DTCStatus.pending;

  /// Get severity level based on code type
  DTCSeverity get severity {
    switch (type) {
      case DTCType.powertrain:
        // P0xxx are generic, P1xxx are manufacturer-specific
        if (code.startsWith('P0')) return DTCSeverity.high;
        return DTCSeverity.medium;
      case DTCType.body:
        return DTCSeverity.medium;
      case DTCType.chassis:
        return DTCSeverity.high;
      case DTCType.network:
        return DTCSeverity.low;
    }
  }
}

/// DTC Status enumeration
enum DTCStatus {
  active, // Currently active fault
  pending, // Pending confirmation
  permanent, // Permanent fault
  stored, // Stored in history
  cleared, // Cleared but may return
}

/// Extension for DTCStatus to add utility methods
extension DTCStatusExtension on DTCStatus {
  static DTCStatus fromString(String value) {
    return DTCStatus.values.firstWhere(
      (e) => e.toString().split('.').last == value,
      orElse: () => DTCStatus.active,
    );
  }
}

/// DTC Type based on the first character of the code
enum DTCType {
  powertrain, // P0xxx, P1xxx, P2xxx, P3xxx
  body, // B0xxx, B1xxx, B2xxx, B3xxx
  chassis, // C0xxx, C1xxx, C2xxx, C3xxx
  network, // U0xxx, U1xxx, U2xxx, U3xxx
}

/// Extension for DTCType to add utility methods
extension DTCTypeExtension on DTCType {
  static DTCType fromCode(String code) {
    if (code.isEmpty) return DTCType.powertrain;
    final firstChar = code[0].toUpperCase();
    switch (firstChar) {
      case 'P':
        return DTCType.powertrain;
      case 'B':
        return DTCType.body;
      case 'C':
        return DTCType.chassis;
      case 'U':
        return DTCType.network;
      default:
        return DTCType.powertrain;
    }
  }
}

/// DTC Severity levels
enum DTCSeverity {
  low, // Non-critical, can be addressed later
  medium, // Should be addressed soon
  high, // Critical, should be addressed immediately
}
