import 'dtc.dart';

/// OBD-II Scan Snapshot model
/// Represents a complete snapshot of vehicle data at a point in time
class ScanSnapshot {
  final String id;
  final String vehicleId; // Reference to the vehicle
  final DateTime timestamp;
  final List<DTC> diagnosticCodes; // All DTCs found
  final Map<String, dynamic> liveData; // Real-time sensor data (PIDs)
  final Map<String, dynamic> freezeFrames; // Freeze frame data
  final String? notes; // User notes about this scan
  final bool isCleared; // Whether codes were cleared after this scan

  ScanSnapshot({
    required this.id,
    required this.vehicleId,
    required this.timestamp,
    required this.diagnosticCodes,
    required this.liveData,
    this.freezeFrames = const {},
    this.notes,
    this.isCleared = false,
  });

  /// Create a ScanSnapshot from JSON
  factory ScanSnapshot.fromJson(Map<String, dynamic> json) {
    return ScanSnapshot(
      id: json['id'] as String,
      vehicleId: json['vehicleId'] as String,
      timestamp: DateTime.parse(json['timestamp'] as String),
      diagnosticCodes: (json['diagnosticCodes'] as List<dynamic>?)
              ?.map((e) => DTC.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      liveData: json['liveData'] as Map<String, dynamic>? ?? {},
      freezeFrames: json['freezeFrames'] as Map<String, dynamic>? ?? {},
      notes: json['notes'] as String?,
      isCleared: json['isCleared'] as bool? ?? false,
    );
  }

  /// Convert ScanSnapshot to JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'vehicleId': vehicleId,
      'timestamp': timestamp.toIso8601String(),
      'diagnosticCodes': diagnosticCodes.map((dtc) => dtc.toJson()).toList(),
      'liveData': liveData,
      'freezeFrames': freezeFrames,
      'notes': notes,
      'isCleared': isCleared,
    };
  }

  /// Get active DTCs only
  List<DTC> get activeCodes =>
      diagnosticCodes.where((dtc) => dtc.isActive).toList();

  /// Get pending DTCs only
  List<DTC> get pendingCodes =>
      diagnosticCodes.where((dtc) => dtc.isPending).toList();

  /// Get count of active codes
  int get activeCodeCount => activeCodes.length;

  /// Get count of all codes
  int get totalCodeCount => diagnosticCodes.length;

  /// Check if there are any active codes
  bool get hasActiveCodes => activeCodes.isNotEmpty;

  /// Get a specific PID value from live data
  dynamic getPID(String pidCode) {
    return liveData[pidCode];
  }

  /// Get engine RPM if available
  double? get engineRPM {
    final rpm = getPID('0C'); // Mode 01 PID 0C = Engine RPM
    if (rpm is num) return rpm.toDouble();
    return null;
  }

  /// Get vehicle speed if available
  double? get vehicleSpeed {
    final speed = getPID('0D'); // Mode 01 PID 0D = Vehicle Speed
    if (speed is num) return speed.toDouble();
    return null;
  }

  /// Get engine coolant temperature if available
  double? get coolantTemperature {
    final temp = getPID('05'); // Mode 01 PID 05 = Engine Coolant Temperature
    if (temp is num) return temp.toDouble();
    return null;
  }

  /// Get throttle position if available
  double? get throttlePosition {
    final throttle = getPID('11'); // Mode 01 PID 11 = Throttle Position
    if (throttle is num) return throttle.toDouble();
    return null;
  }
}
