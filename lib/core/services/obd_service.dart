import 'dart:async';
import 'package:flutter/foundation.dart';
import 'mock_obd_service.dart';
import 'bluetooth_service.dart';
import '../models/dtc.dart';
import '../models/obd_dtc_scan_result.dart';
import '../models/scan_snapshot.dart';

class ObdDebugEvent {
  ObdDebugEvent({
    required this.timestamp,
    required this.category,
    required this.message,
  });

  final DateTime timestamp;
  final String category;
  final String message;
}

/// Service for OBD2 communication and data retrieval
/// 
/// This service abstracts OBD2 communication, allowing seamless switching
/// between mock (for development/testing) and real Bluetooth scanner (for production).
/// 
/// The interface is designed to work identically with both:
/// - Mock: Simulates a real OBD2 scanner/ECU for testing without hardware
/// - Real: Communicates via Bluetooth with actual ELM327 adapter (Classic BT or BLE)
/// 
/// To switch modes:
/// - Set useMock = true for simulation (development/testing)
/// - Set useMock = false for real Bluetooth communication
/// 
/// This is a singleton class - all screens share the same instance.
class OBDService {
  // Singleton pattern
  static final OBDService _instance = OBDService._internal();
  factory OBDService() => _instance;
  OBDService._internal();
  
  final MockOBDService _mockService = MockOBDService();
  final BluetoothService _bluetoothService = BluetoothService();

  /// Default ELM327 round-trip; live PIDs need enough time for slow ECUs/adapters.
  static const Duration _kDefaultBtTimeout = Duration(milliseconds: 2000);

  /// Mode 03 / multi-frame requests.
  static const Duration _kDtcScanTimeout = Duration(seconds: 12);

  static const Duration _kVinTimeout = Duration(seconds: 12);
  static final RegExp _validVinPattern =
      RegExp(r'^[A-HJ-NPR-Z0-9]{17}$', caseSensitive: false);
  static const int _kMaxDebugEvents = 400;
  final List<ObdDebugEvent> _debugEvents = [];

  bool _useMock = true; // Set to false when using real Bluetooth
  
  /// Get/set mock mode
  bool get useMock => _useMock;
  set useMock(bool value) => _useMock = value;
  
  /// Check if connected (mock is always "connected", Bluetooth requires actual connection)
  bool get isConnected => _useMock || _bluetoothService.isConnected;

  List<ObdDebugEvent> get recentObdDebugEvents => List.unmodifiable(_debugEvents);

  void clearObdDebugEvents() => _debugEvents.clear();

  String _shortRaw(String raw, {int max = 140}) {
    final cleaned = raw.replaceAll('\r', r'\r').replaceAll('\n', r'\n');
    if (cleaned.length <= max) return cleaned;
    return '${cleaned.substring(0, max)}...';
  }

  void _logDebug(String category, String message) {
    _debugEvents.add(
      ObdDebugEvent(
        timestamp: DateTime.now(),
        category: category,
        message: message,
      ),
    );
    if (_debugEvents.length > _kMaxDebugEvents) {
      _debugEvents.removeAt(0);
    }
  }
  
  /// Get the connected device name (null in mock mode)
  String? get connectedDeviceName => _bluetoothService.connectedDeviceName;
  
  /// Get the connection type
  BluetoothConnectionType? get connectionType => _bluetoothService.connectionType;
  
  /// Initialize OBD service
  Future<bool> initialize() async {
    if (_useMock) {
      return await _mockService.initialize();
    }
    await _bluetoothService.initialize();
    return true;
  }
  
  /// Connect to an OBD-II adapter (handles both Classic BT and BLE)
  /// The BluetoothService handles initialization internally
  Future<void> connectToDevice(dynamic device) async {
    if (_useMock) return; // No-op in mock mode

    _cachedVIN = null;
    _lastVinReadError = null;
    _vinReadFuture = null;
    _cachedManufacturer = null;
    _cachedMileage = null;
    _lastMileageReadAt = null;

    // BluetoothService.connect() handles both Classic and BLE,
    // and also initializes the ELM327 adapter
    await _bluetoothService.connect(device);
  }
  
  /// Disconnect from OBD device; clears cached VIN for next vehicle.
  Future<void> disconnect() async {
    _cachedVIN = null;
    _lastVinReadError = null;
    _vinReadFuture = null;
    _cachedManufacturer = null;
    _cachedMileage = null;
    _lastMileageReadAt = null;
    if (!_useMock) {
      await _bluetoothService.disconnect();
    }
  }
  
  /// Send OBD2 command and get protocol-compliant response
  /// 
  /// Commands are standard OBD2 protocol (e.g., "01 0C\r", "03\r")
  /// Responses are hex strings in OBD2 format (e.g., "41 0C 1A F8\r")
  /// 
  /// This method works identically whether using mock or real scanner.
  /// For real Bluetooth, it uses buffered response waiting for ELM327 prompt.
  Future<String> _sendCommand(String command, {Duration? timeout}) async {
    if (_useMock) {
      return await _mockService.sendCommand(command);
    }

    final cleanCommand = command.replaceAll('\r', '').replaceAll('\n', '').trim();

    try {
      final response = await _bluetoothService.sendCommandWithResponse(
        cleanCommand,
        timeout: timeout ?? _kDefaultBtTimeout,
      );

      return _cleanOBDResponse(response);
    } catch (e) {
      return '';
    }
  }

  /// Raw ELM response (before [_cleanOBDResponse]) for DTC/VIN/debug.
  Future<String> _obdRawResponse(String command, {Duration? timeout}) async {
    if (_useMock) {
      return await _mockService.sendCommand(command);
    }
    final cleanCommand = command.replaceAll('\r', '').replaceAll('\n', '').trim();
    try {
      return await _bluetoothService.sendCommandWithResponse(
        cleanCommand,
        timeout: timeout ?? _kDefaultBtTimeout,
      );
    } on TimeoutException {
      rethrow;
    } catch (e) {
      return '';
    }
  }

  /// Clean OBD-II response string
  /// Removes common noise from ELM327 responses
  String _cleanOBDResponse(String response) {
    return response
        .replaceAll('SEARCHING...', '')
        .replaceAll('BUS INIT: ...', '')
        .replaceAll('BUS INIT: OK', '')
        .replaceAll('UNABLE TO CONNECT', '')
        .replaceAll('NO DATA', '')
        .replaceAll('?', '')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .trim();
  }
  
  /// Parse hex response string into bytes
  /// Handles both space-separated and non-space formats from ELM327
  List<int> _parseHexResponse(String response) {
    // Strip everything except hex digits, then parse as 2-char pairs.
    // This handles all adapter formats: space-separated ("49 02 01"),
    // no-space ("490201"), and multi-byte groups ("49020131473146 504242...")
    // without treating grouped bytes as a single large integer.
    final clean = response.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '');
    final bytes = <int>[];
    for (int i = 0; i + 1 < clean.length; i += 2) {
      final value = int.tryParse(clean.substring(i, i + 2), radix: 16);
      if (value != null) bytes.add(value);
    }
    return bytes;
  }

  /// Extract DTC bytes from raw adapter response across formats:
  /// - Plain: `43 01 33 04 20 ...`
  /// - CAF1: `0:430133... 1:0420...`
  /// - Headered/ISO-TP lines.
  List<int> _extractDtcBytesFromRaw(String raw, {required int responseHeader}) {
    final upper = raw.toUpperCase();

    // CAF1 format: collect payload chunks after N: labels.
    final caf1Matches =
        RegExp(r'(\d+):\s*([0-9A-F ]+?)(?=\s*\d+:|$)').allMatches(upper).toList();
    if (caf1Matches.isNotEmpty) {
      final hex = caf1Matches
          .map((m) => (m.group(2) ?? '').replaceAll(RegExp(r'[^0-9A-F]'), ''))
          .join();
      final bytes = _parseHexResponse(hex);
      if (bytes.contains(responseHeader)) return bytes;
    }

    // Try line/token parsing for headered responses.
    final lines = upper
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) =>
            l.isNotEmpty &&
            !l.startsWith('>') &&
            !l.contains('SEARCHING') &&
            !l.contains('BUS INIT'))
        .toList();

    final tokenBytes = <int>[];
    for (final line in lines) {
      final tokens = line
          .split(RegExp(r'\s+'))
          .where((t) => RegExp(r'^[0-9A-F]{2,3}$').hasMatch(t))
          .toList();
      if (tokens.isEmpty) continue;

      var i = 0;
      // Drop CAN header (e.g. 7E8) when present.
      if (tokens[i].length == 3) i++;
      if (i >= tokens.length) continue;

      // Handle common ISO-TP PCI byte forms.
      if (tokens[i].length == 2) {
        final pci = int.tryParse(tokens[i], radix: 16);
        if (pci != null) {
          final frameType = pci >> 4;
          if (frameType == 0x1) {
            // First frame: skip PCI + len.
            i += 2;
          } else if (frameType == 0x2 || frameType == 0x0) {
            // Consecutive/single frame: skip PCI.
            i += 1;
          }
        }
      }

      for (; i < tokens.length; i++) {
        final t = tokens[i];
        if (t.length != 2) continue;
        final b = int.tryParse(t, radix: 16);
        if (b != null) tokenBytes.add(b);
      }
    }
    if (tokenBytes.contains(responseHeader)) return tokenBytes;

    // Fallback: generic hex parsing.
    return _parseHexResponse(_cleanOBDResponse(raw));
  }
  
  /// Mode 03 → 0x43, Mode 07 → 0x47. Count byte + DTC pairs; stops at 00 00 padding.
  Map<String, dynamic> _parseModeXDtcFromBytes(List<int> bytes,
      {required int responseHeader}) {
    final codes = <String>[];
    final seen = <String>{};
    final idx = bytes.indexOf(responseHeader);
    if (idx < 0) return {'codes': codes, 'success': false};

    // Some adapters return:
    // A) 43 <count> <pairs...>
    // B) 43 <pairs...> (no count byte)
    // and may include repeated 43/47 blocks (multi-ECU/multi-frame).
    final headerIdxs = <int>[];
    for (int i = 0; i < bytes.length; i++) {
      if (bytes[i] == responseHeader) headerIdxs.add(i);
    }

    void addCode(int b1, int b2) {
      final dtc = _parseDTC(b1, b2);
      if (dtc.isNotEmpty && seen.add(dtc)) codes.add(dtc);
    }

    for (int h = 0; h < headerIdxs.length; h++) {
      final start = headerIdxs[h] + 1;
      final end = (h + 1 < headerIdxs.length) ? headerIdxs[h + 1] : bytes.length;
      if (start >= end) continue;

      final data = bytes.sublist(start, end);
      if (data.length < 2) continue;

      // Try pattern A first: count byte.
      final count = data[0];
      final countPayloadBytes = count * 2;
      final hasCountShape =
          count > 0 && (1 + countPayloadBytes) <= data.length;

      if (hasCountShape) {
        var parsedAny = false;
        for (int c = 0; c < count; c++) {
          final p = 1 + c * 2;
          if (p + 1 >= data.length) break;
          final b1 = data[p];
          final b2 = data[p + 1];
          if (b1 == 0 && b2 == 0) break;
          addCode(b1, b2);
          parsedAny = true;
        }
        if (parsedAny) continue;
      }

      // Pattern B fallback: no count byte, just pairs.
      for (int i = 0; i + 1 < data.length; i += 2) {
        final b1 = data[i];
        final b2 = data[i + 1];
        if (b1 == 0 && b2 == 0) break;
        addCode(b1, b2);
      }
    }
    return {'codes': codes, 'success': true};
  }

  int _responseHeaderForSource(DtcScanSource source) {
    switch (source) {
      case DtcScanSource.stored:
        return 0x43;
      case DtcScanSource.pending:
        return 0x47;
      case DtcScanSource.permanent:
        return 0x4A;
    }
  }

  ObdDtcScanResult _obdDtcResultFromRaw(String raw, DtcScanSource source) {
    final upper = raw.toUpperCase();
    _logDebug('DTC-${source.name.toUpperCase()}', 'raw=${_shortRaw(raw)}');
    if (upper.contains('UNABLE TO CONNECT')) {
      _logDebug('DTC-${source.name.toUpperCase()}', 'result=unable_to_connect');
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: 'Unable to connect to vehicle bus',
        rawResponse: raw,
        source: source,
      );
    }
    if (upper.contains('NO DATA') || upper.contains('NODATA')) {
      _logDebug('DTC-${source.name.toUpperCase()}', 'result=no_data');
      return ObdDtcScanResult(
        codes: [],
        success: true,   // ← was false; NO DATA on mode 03 = clean vehicle
        error: null,     // ← was 'Vehicle did not respond (NO DATA)'
        rawResponse: raw,
        source: source,
      );
    }
    final header = _responseHeaderForSource(source);
    final bytes = _extractDtcBytesFromRaw(raw, responseHeader: header);
    final parsed = _parseModeXDtcFromBytes(bytes, responseHeader: header);
    if (parsed['success'] == true) {
      final codes = List<String>.from(parsed['codes'] ?? []);
      _logDebug(
        'DTC-${source.name.toUpperCase()}',
        'result=ok codes=${codes.join(",")}',
      );
      return ObdDtcScanResult(
        codes: codes,
        success: true,
        error: null,
        rawResponse: raw,
        source: source,
      );
    }
    _logDebug('DTC-${source.name.toUpperCase()}', 'result=invalid_response');
    return ObdDtcScanResult(
      codes: [],
      success: false,
      error: 'Invalid or no response',
      rawResponse: raw,
      source: source,
    );
  }

  /// Stored DTCs (Mode 03). Uses the same Bluetooth queue as live PIDs.
  Future<ObdDtcScanResult> readDiagnosticCodesResult() async {
    if (_useMock) {
      try {
        final response = await _sendCommand('03\r');
        final cleaned = _cleanOBDResponse(response);
        final bytes = _parseHexResponse(cleaned);
        final parsed =
            _parseModeXDtcFromBytes(bytes, responseHeader: 0x43);
        return ObdDtcScanResult(
          codes: List<String>.from(parsed['codes'] ?? []),
          success: parsed['success'] == true,
          error: parsed['success'] == true ? null : 'Invalid or no response',
          rawResponse: response,
          source: DtcScanSource.stored,
        );
      } catch (e) {
        return ObdDtcScanResult(
          codes: [],
          success: false,
          error: e.toString(),
          rawResponse: null,
          source: DtcScanSource.stored,
        );
      }
    }

    if (!_bluetoothService.isConnected) {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: 'Not connected to adapter',
        rawResponse: null,
        source: DtcScanSource.stored,
      );
    }

    try {
      try {
        await _bluetoothService.sendCommandWithResponse(
          'ATAL',
          timeout: const Duration(seconds: 1),
        );
      } catch (_) {}
      final raw =
          await _obdRawResponse('03', timeout: _kDtcScanTimeout);
      return _obdDtcResultFromRaw(raw, DtcScanSource.stored);
    } on TimeoutException {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: 'Timeout waiting for response',
        rawResponse: null,
        source: DtcScanSource.stored,
      );
    } catch (e) {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: e.toString(),
        rawResponse: null,
        source: DtcScanSource.stored,
      );
    }
  }

  /// Pending DTCs (Mode 07). Same parsing as Mode 03 except response header 0x47.
  Future<ObdDtcScanResult> readPendingCodesResult() async {
    if (_useMock) {
      try {
        final response = await _sendCommand('07\r');
        final cleaned = _cleanOBDResponse(response);
        final bytes = _parseHexResponse(cleaned);
        final parsed =
            _parseModeXDtcFromBytes(bytes, responseHeader: 0x47);
        return ObdDtcScanResult(
          codes: List<String>.from(parsed['codes'] ?? []),
          success: parsed['success'] == true,
          error: parsed['success'] == true ? null : 'Invalid or no response',
          rawResponse: response,
          source: DtcScanSource.pending,
        );
      } catch (e) {
        return ObdDtcScanResult(
          codes: [],
          success: false,
          error: e.toString(),
          rawResponse: null,
          source: DtcScanSource.pending,
        );
      }
    }

    if (!_bluetoothService.isConnected) {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: 'Not connected to adapter',
        rawResponse: null,
        source: DtcScanSource.pending,
      );
    }

    try {
      try {
        await _bluetoothService.sendCommandWithResponse(
          'ATAL',
          timeout: const Duration(seconds: 1),
        );
      } catch (_) {}
      final raw =
          await _obdRawResponse('07', timeout: _kDtcScanTimeout);
      return _obdDtcResultFromRaw(raw, DtcScanSource.pending);
    } on TimeoutException {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: 'Timeout waiting for response',
        rawResponse: null,
        source: DtcScanSource.pending,
      );
    } catch (e) {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: e.toString(),
        rawResponse: null,
        source: DtcScanSource.pending,
      );
    }
  }

  /// Permanent DTCs (Mode 0A). Uses response header 0x4A.
  Future<ObdDtcScanResult> readPermanentCodesResult() async {
    if (_useMock) {
      try {
        final response = await _sendCommand('0A\r');
        final cleaned = _cleanOBDResponse(response);
        final bytes = _parseHexResponse(cleaned);
        final parsed =
            _parseModeXDtcFromBytes(bytes, responseHeader: 0x4A);
        return ObdDtcScanResult(
          codes: List<String>.from(parsed['codes'] ?? []),
          success: parsed['success'] == true,
          error: parsed['success'] == true ? null : 'Invalid or no response',
          rawResponse: response,
          source: DtcScanSource.permanent,
        );
      } catch (e) {
        return ObdDtcScanResult(
          codes: [],
          success: false,
          error: e.toString(),
          rawResponse: null,
          source: DtcScanSource.permanent,
        );
      }
    }

    if (!_bluetoothService.isConnected) {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: 'Not connected to adapter',
        rawResponse: null,
        source: DtcScanSource.permanent,
      );
    }

    try {
      try {
        await _bluetoothService.sendCommandWithResponse(
          'ATAL',
          timeout: const Duration(seconds: 1),
        );
      } catch (_) {}
      final raw =
          await _obdRawResponse('0A', timeout: _kDtcScanTimeout);
      return _obdDtcResultFromRaw(raw, DtcScanSource.permanent);
    } on TimeoutException {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: 'Timeout waiting for response',
        rawResponse: null,
        source: DtcScanSource.permanent,
      );
    } catch (e) {
      return ObdDtcScanResult(
        codes: [],
        success: false,
        error: e.toString(),
        rawResponse: null,
        source: DtcScanSource.permanent,
      );
    }
  }

  Future<String?> _readFreezeFrameRaw() async {
    try {
      if (!_useMock && !_bluetoothService.isConnected) return null;
      final raw = await _obdRawResponse('02', timeout: _kDtcScanTimeout);
      if (raw.trim().isEmpty) return null;
      return raw;
    } catch (_) {
      return null;
    }
  }

  /// Full diagnostic scan sequence:
  /// 03 (stored), 07 (pending), 0A (permanent), 02 (freeze frame), VIN recheck.
  Future<ObdFullScanResult> readFullDiagnosticScanResult({
    bool recheckVin = true,
  }) async {
    _logDebug('SCAN', 'start full scan');
    final stored = await readDiagnosticCodesResult();
    final pending = await readPendingCodesResult();
    final permanent = await readPermanentCodesResult();

    final sourceSets = <String, Set<DtcScanSource>>{};
    void addCodes(List<String> codes, DtcScanSource source) {
      for (final code in codes) {
        sourceSets.putIfAbsent(code, () => <DtcScanSource>{}).add(source);
      }
    }

    addCodes(stored.codes, DtcScanSource.stored);
    addCodes(pending.codes, DtcScanSource.pending);
    addCodes(permanent.codes, DtcScanSource.permanent);

    final codesWithSources = sourceSets.entries
        .map((e) => ObdCodeWithSources(code: e.key, sources: e.value))
        .toList();

    final freezeFrameRaw = await _readFreezeFrameRaw();
    final freezeFrameBytes = freezeFrameRaw == null
        ? const <int>[]
        : _parseHexResponse(_cleanOBDResponse(freezeFrameRaw));

    String? refreshedVin;
    double? refreshedMileage;
    if (recheckVin) {
      try {
        final vin = await readVIN(forceRefresh: true);
        if (_validVinPattern.hasMatch(vin)) {
          refreshedVin = vin.toUpperCase();
          _logDebug('SCAN', 'vin_refreshed=$refreshedVin');
        }
      } catch (_) {}
      try {
        final mileage = await readMileage(forceRefresh: true);
        if (mileage > 0) {
          refreshedMileage = mileage;
          _logDebug('SCAN', 'mileage_refreshed_miles=${mileage.toStringAsFixed(1)}');
        }
      } catch (_) {}
    }

    final dtcSuccess = stored.success || pending.success || permanent.success;
    final errors = <String>[];
    if (!stored.success && (stored.error?.isNotEmpty ?? false)) {
      errors.add('Stored: ${stored.error}');
    }
    if (!pending.success && (pending.error?.isNotEmpty ?? false)) {
      errors.add('Pending: ${pending.error}');
    }
    if (!permanent.success && (permanent.error?.isNotEmpty ?? false)) {
      errors.add('Permanent: ${permanent.error}');
    }

    final result = ObdFullScanResult(
      stored: stored,
      pending: pending,
      permanent: permanent,
      codesWithSources: codesWithSources,
      freezeFrameRaw: freezeFrameRaw,
      freezeFrameBytes: freezeFrameBytes,
      vin: refreshedVin,
      mileage: refreshedMileage,
      success: dtcSuccess,
      error: dtcSuccess
          ? null
          : (errors.isNotEmpty ? errors.join(' | ') : 'Scan failed'),
    );
    _logDebug(
      'SCAN',
      'done success=${result.success} codes=${result.combinedCodes.length}',
    );
    return result;
  }

  /// Read diagnostic trouble codes (Mode 03). Map form for existing UI.
  Future<Map<String, dynamic>> readDiagnosticCodes() async {
    final r = await readDiagnosticCodesResult();
    return r.toMap();
  }

  /// Pending DTCs (Mode 07) as a map (same keys as [readDiagnosticCodes]).
  Future<Map<String, dynamic>> readPendingCodes() async {
    final r = await readPendingCodesResult();
    return r.toMap();
  }

  /// Permanent DTCs (Mode 0A) as a map.
  Future<Map<String, dynamic>> readPermanentCodes() async {
    final r = await readPermanentCodesResult();
    return r.toMap();
  }

  /// Full combined scan map for UI consumption.
  Future<Map<String, dynamic>> readFullDiagnosticScan() async {
    final r = await readFullDiagnosticScanResult();
    return r.toMap();
  }
  
  /// Read diagnostic trouble codes as DTC objects (for Bluetooth mode compatibility)
  Future<List<DTC>> readDiagnosticCodesAsDTC() async {
    final result = await readDiagnosticCodes();
    final codes = List<String>.from(result['codes'] ?? []);
    
    return codes.map((code) => DTC(
      code: code,
      description: _getDTCDescription(code),
      status: DTCStatus.active,
      type: DTCTypeExtension.fromCode(code),
      lastDetected: DateTime.now(),
    )).toList();
  }
  
  /// Parse DTC from two bytes
  String _parseDTC(int byte1, int byte2) {
    final systemBits = (byte1 >> 6) & 0x03;
    final codeValue = ((byte1 & 0x3F) << 8) | byte2;
    
    String system;
    switch (systemBits) {
      case 0:
        system = 'P';
        break;
      case 1:
        system = 'C';
        break;
      case 2:
        system = 'B';
        break;
      case 3:
        system = 'U';
        break;
      default:
        system = 'P';
    }
    
    return '$system${codeValue.toRadixString(16).padLeft(4, '0').toUpperCase()}';
  }
  
  /// Get description for a DTC code
  String _getDTCDescription(String code) {
    final commonCodes = {
      'P0133': 'O2 Sensor Circuit Slow Response (Bank 1 Sensor 1)',
      'P0301': 'Cylinder 1 Misfire Detected',
      'P0302': 'Cylinder 2 Misfire Detected',
      'P0303': 'Cylinder 3 Misfire Detected',
      'P0304': 'Cylinder 4 Misfire Detected',
      'P0420': 'Catalyst System Efficiency Below Threshold (Bank 1)',
      'P0171': 'System Too Lean (Bank 1)',
      'P0172': 'System Too Rich (Bank 1)',
      'P0300': 'Random/Multiple Cylinder Misfire Detected',
      'P0401': 'Exhaust Gas Recirculation Flow Insufficient',
      'P0442': 'Evaporative Emission Control System Leak Detected (Small Leak)',
    };
    
    return commonCodes[code] ?? 'Unknown DTC: $code';
  }
  
  /// Clear diagnostic trouble codes (Mode 04)
  Future<bool> clearCodes() async {
    final response = await _sendCommand('04\r');
    final bytes = _parseHexResponse(response);
    return bytes.isNotEmpty && bytes[0] == 0x44;
  }

  /// Parse Mode 01: find `41 <pid>` (not just first 0x41 — avoids wrong frame on noisy buffers).
  /// [dataLength] must match SAE J1979 for that PID (many PIDs use **one** data byte).
  List<int>? _parseMode01Response(List<int> bytes, int pid, {int dataLength = 2}) {
    for (var i = 0; i < bytes.length - 2; i++) {
      if (bytes[i] != 0x41 || bytes[i + 1] != pid) continue;
      final start = i + 2;
      if (start + dataLength <= bytes.length) {
        return bytes.sublist(start, start + dataLength);
      }
      if (dataLength == 1 && start < bytes.length) {
        return bytes.sublist(start, start + 1);
      }
    }
    return null;
  }

  /// Read engine RPM (PID 0C)
  /// Returns -1.0 if read failed (to distinguish from actual 0 RPM when engine is off)
  Future<double> readRPM() async {
    final response = await _sendCommand('01 0C\r');
    final bytes = _parseHexResponse(response);
    final data = _parseMode01Response(bytes, 0x0C);
    if (data != null && data.length >= 2) {
      return (data[0] * 256 + data[1]) / 4.0;
    }
    return -1.0; // Failed read
  }
  
  /// Read vehicle speed (PID 0D)
  /// Returns -1.0 if read failed
  Future<double> readSpeed() async {
    final response = await _sendCommand('01 0D\r');
    final bytes = _parseHexResponse(response);
    final data = _parseMode01Response(bytes, 0x0D, dataLength: 1);
    if (data != null && data.isNotEmpty) {
      return data[0].toDouble(); // Speed in km/h
    }
    return -1.0; // Failed read
  }
  
  /// Read engine coolant temperature (PID 05)
  /// Returns -999.0 if read failed
  Future<double> readCoolantTemp() async {
    final response = await _sendCommand('01 05\r');
    final bytes = _parseHexResponse(response);
    final data = _parseMode01Response(bytes, 0x05, dataLength: 1);
    if (data != null && data.isNotEmpty) {
      return data[0] - 40.0; // Temperature in Celsius
    }
    return -999.0; // Failed read
  }
  
  /// Read throttle position (PID 11)
  /// Returns -1.0 if read failed
  Future<double> readThrottlePosition() async {
    final response = await _sendCommand('01 11\r');
    final bytes = _parseHexResponse(response);
    final data = _parseMode01Response(bytes, 0x11, dataLength: 1);
    if (data != null && data.isNotEmpty) {
      return (data[0] * 100.0) / 255.0; // Percentage
    }
    return -1.0; // Failed read
  }

  /// Read fuel level (PID 2F)
  /// Returns -1.0 if read failed
  Future<double> readFuelLevel() async {
    final response = await _sendCommand('01 2F\r');
    final bytes = _parseHexResponse(response);
    final data = _parseMode01Response(bytes, 0x2F, dataLength: 1);
    if (data != null && data.isNotEmpty) {
      return (data[0] * 100.0) / 255.0; // Percentage
    }
    return -1.0; // Failed read
  }

  /// Read intake air temperature (PID 0F)
  /// Returns -999.0 if read failed
  Future<double> readIntakeAirTemp() async {
    final response = await _sendCommand('01 0F\r');
    final bytes = _parseHexResponse(response);
    final data = _parseMode01Response(bytes, 0x0F, dataLength: 1);
    if (data != null && data.isNotEmpty) {
      return data[0] - 40.0; // Temperature in Celsius
    }
    return -999.0; // Failed read
  }

  // Cached VIN and manufacturer for detection
  String? _cachedVIN;
  String? _cachedManufacturer;
  double? _cachedMileage;
  DateTime? _lastMileageReadAt;
  String? _lastVinReadError;
  Future<String>? _vinReadFuture;
  static const Duration _kMileageCacheTtl = Duration(seconds: 30);

  /// Last VIN read failure on real hardware (empty if none or success).
  String? get lastVinReadError => _lastVinReadError;
  
  /// Set manufacturer manually (useful when VIN reading fails)
  void setManufacturer(String manufacturer) {
    _cachedManufacturer = manufacturer.toLowerCase();
  }

  /// Maps profile [make] (e.g. from [Car.make]) to internal keys used by [readOilLife] / TPMS.
  void applyVehicleMakeHint(String? make) {
    if (make == null || make.trim().isEmpty) return;
    final m = make.toLowerCase();
    String? key;
    if (m.contains('chev') ||
        m.contains('gmc') ||
        m.contains('buick') ||
        m.contains('cadillac')) {
      key = 'gm';
    } else if (m.contains('ford') || m.contains('lincoln')) {
      key = 'ford';
    } else if (m.contains('toyota') || m.contains('lexus')) {
      key = 'toyota';
    } else if (m.contains('nissan') || m.contains('infiniti')) {
      key = 'nissan';
    } else if (m.contains('honda') || m.contains('acura')) {
      key = 'honda';
    } else if (m.contains('hyundai') || m.contains('kia') || m.contains('genesis')) {
      key = 'hyundai';
    } else if (m.contains('bmw') || m.contains('mini')) {
      key = 'bmw';
    } else if (m.contains('mercedes') || m.contains('benz')) {
      key = 'mercedes';
    } else if (m.contains('volkswagen') || m.contains('audi') || RegExp(r'\bvw\b').hasMatch(m)) {
      key = 'vw';
    } else if (m.contains('mazda')) {
      key = 'mazda';
    } else if (m.contains('subaru')) {
      key = 'subaru';
    } else if (m.contains('volvo')) {
      key = 'volvo';
    } else if (m.contains('tesla')) {
      key = 'tesla';
    } else if (m.contains('chrysler') ||
        m.contains('jeep') ||
        m.contains('dodge') ||
        m.contains('ram')) {
      key = 'chrysler';
    }
    if (key != null) _cachedManufacturer = key;
  }
  
  /// Detect manufacturer from VIN prefix
  String _getManufacturer(String vin) {
    // Return cached if set manually
    if (_cachedManufacturer != null && _cachedManufacturer!.isNotEmpty) {
      return _cachedManufacturer!;
    }
    
    if (vin.length < 2) return 'unknown';
    final prefix = vin.toUpperCase();
    
    // GM/Chevrolet (1G, 2G, 3G - US built GM vehicles)
    if (prefix.startsWith('1G') || prefix.startsWith('2G') || prefix.startsWith('3G')) return 'gm';
    if (prefix.startsWith('1GC') || prefix.startsWith('1GT') || prefix.startsWith('3GC')) return 'gm'; // Trucks
    // Ford
    if (prefix.startsWith('1F') || prefix.startsWith('2F') || prefix.startsWith('3F')) return 'ford';
    // Toyota
    if (prefix.startsWith('JT') || prefix.startsWith('4T') || prefix.startsWith('5T')) return 'toyota';
    // Nissan
    if (prefix.startsWith('JN') || prefix.startsWith('1N') || prefix.startsWith('5N')) return 'nissan';
    // Honda
    if (prefix.startsWith('JH') || prefix.startsWith('1H') || prefix.startsWith('2H') || prefix.startsWith('5F')) return 'honda';
    // Hyundai/Kia
    if (prefix.startsWith('KM') || prefix.startsWith('KN')) return 'hyundai';
    // VW/Audi
    if (prefix.startsWith('WV') || prefix.startsWith('WA') || prefix.startsWith('3V')) return 'vw';
    // BMW (WBA, WBS, 3AX, 4US, 5U, etc.)
    if (prefix.startsWith('WB') ||
        prefix.startsWith('5U') ||
        prefix.startsWith('3AX') ||
        prefix.startsWith('4US')) {
      return 'bmw';
    }
    // Mercedes
    if (prefix.startsWith('WD') || prefix.startsWith('4J')) return 'mercedes';
    // Chrysler/Stellantis
    if (prefix.startsWith('2C') || prefix.startsWith('3C')) return 'chrysler';
    // Mazda
    if (prefix.startsWith('JM') || prefix.startsWith('1YV') || prefix.startsWith('4F')) return 'mazda';
    // Subaru
    if (prefix.startsWith('JF') || prefix.startsWith('4S')) return 'subaru';
    // Volvo
    if (prefix.startsWith('YV')) return 'volvo';
    // Tesla
    if (prefix.startsWith('5YJ') || prefix.startsWith('7SA') || prefix.startsWith('LRW')) return 'tesla';
    
    return 'unknown';
  }
  
  /// Oil life is not a standard OBD-II PID; this tries manufacturer Mode 22 (and
  /// similar) when [readVIN] can infer the brand. Many vehicles return [-1] (unsupported).
  Future<double> readOilLife() async {
    // Get VIN if we don't have it cached
    _cachedVIN ??= await readVIN();
    final manufacturer = _getManufacturer(_cachedVIN ?? '');
    
    try {
      // GM vehicles - Mode 22 PID 4132 (Oil Life Remaining)
      if (manufacturer == 'gm') {
        final response = await _sendCommand('22 41 32\r');
        final bytes = _parseHexResponse(response);
        if (bytes.length >= 4 && bytes[0] == 0x62) {
          return bytes[3] * 100.0 / 255.0; // Convert to percentage
        }
      }
      
      // Ford vehicles - Mode 22 PID 1E33
      if (manufacturer == 'ford') {
        final response = await _sendCommand('22 1E 33\r');
        final bytes = _parseHexResponse(response);
        if (bytes.length >= 4 && bytes[0] == 0x62) {
          return bytes[3] * 100.0 / 255.0;
        }
      }
      
      // Toyota/Nissan - Try Mode 21 (manufacturer-specific)
      if (manufacturer == 'toyota' || manufacturer == 'nissan') {
        final response = await _sendCommand('21 01\r');
        final bytes = _parseHexResponse(response);
        if (bytes.length >= 3 && bytes[0] == 0x61) {
          return bytes[2] * 100.0 / 255.0;
        }
      }
      
      // Honda - Mode 22 PID 1258
      if (manufacturer == 'honda') {
        final response = await _sendCommand('22 12 58\r');
        final bytes = _parseHexResponse(response);
        if (bytes.length >= 4 && bytes[0] == 0x62) {
          return bytes[3] * 100.0 / 255.0;
        }
      }
      
      // BMW - Mode 22 PID 1101 (oil condition / service interval; best-effort)
      if (manufacturer == 'bmw') {
        final response = await _sendCommand('22 11 01\r');
        final bytes = _parseHexResponse(response);
        final idx = bytes.indexOf(0x62);
        if (idx >= 0 && idx + 4 <= bytes.length) {
          final pct = bytes[idx + 3] * 100.0 / 255.0;
          if (pct >= 0 && pct <= 100) return pct;
        }
      }
    } catch (e) {
      // Fall through to default
    }

    // VIN often fails while other Mode 01 PIDs work; try common oil-life PIDs once.
    if (!_useMock && manufacturer == 'unknown') {
      try {
        final response = await _sendCommand('22 41 32\r',
            timeout: const Duration(milliseconds: 2500));
        final bytes = _parseHexResponse(response);
        if (bytes.length >= 4 && bytes[0] == 0x62) {
          return bytes[3] * 100.0 / 255.0;
        }
      } catch (_) {}
      try {
        final response = await _sendCommand('22 1E 33\r',
            timeout: const Duration(milliseconds: 2500));
        final bytes = _parseHexResponse(response);
        if (bytes.length >= 4 && bytes[0] == 0x62) {
          return bytes[3] * 100.0 / 255.0;
        }
      } catch (_) {}
    }

    // Not supported - return simulated value
    return _useMock ? 65.0 : -1.0; // -1 indicates not available
  }

  /// Read tire pressure (TPMS) - tries manufacturer-specific PIDs
  Future<Map<String, double>> readTirePressure() async {
    _cachedVIN ??= await readVIN();
    final manufacturer = _getManufacturer(_cachedVIN ?? '');
    
    try {
      // GM vehicles - Mode 22 TPMS PIDs
      if (manufacturer == 'gm') {
        final pressures = <String, double>{};
        // Try to read TPMS data
        final response = await _sendCommand('22 22 1A\r');
        final bytes = _parseHexResponse(response);
        if (bytes.length >= 6 && bytes[0] == 0x62) {
          pressures['frontLeft'] = bytes[3] * 0.363; // kPa to PSI approx
          pressures['frontRight'] = bytes[4] * 0.363;
          pressures['rearLeft'] = bytes[5] * 0.363;
          if (bytes.length >= 7) pressures['rearRight'] = bytes[6] * 0.363;
          return pressures;
        }
      }
      
      // BMW - Mode 22 TPMS (optional; many BMWs use proprietary TPMS)
      if (manufacturer == 'bmw') {
        final response = await _sendCommand('22 22 01\r');
        final bytes = _parseHexResponse(response);
        final idx = bytes.indexOf(0x62);
        if (idx >= 0 && idx + 7 <= bytes.length) {
          final pressures = <String, double>{
            'frontLeft': bytes[idx + 3] * 0.363,
            'frontRight': bytes[idx + 4] * 0.363,
            'rearLeft': bytes[idx + 5] * 0.363,
            'rearRight': bytes[idx + 6] * 0.363,
          };
          if (pressures.values.any((v) => v > 0)) return pressures;
        }
      }
    } catch (e) {
      // Fall through to default
    }
    
    // TPMS not available via standard OBD - return placeholder
    return {
      'frontLeft': -1.0,
      'frontRight': -1.0,
      'rearLeft': -1.0,
      'rearRight': -1.0,
    };
  }

  /// Read battery/charging system status
  Future<String> readBatteryStatus() async {
    // First try to read actual battery voltage via AT command
    final response = await _sendCommand('ATRV\r');
    final voltageMatch = RegExp(r'(\d+\.?\d*)').firstMatch(response);
    if (voltageMatch != null) {
      final voltage = double.tryParse(voltageMatch.group(1)!) ?? 0;
      if (voltage > 0) {
        if (voltage >= 14.0) return '${voltage.toStringAsFixed(1)}V (Charging)';
        if (voltage >= 12.4) return '${voltage.toStringAsFixed(1)}V (Good)';
        if (voltage >= 12.0) return '${voltage.toStringAsFixed(1)}V (Fair)';
        if (voltage >= 11.5) return '${voltage.toStringAsFixed(1)}V (Low)';
        return '${voltage.toStringAsFixed(1)}V (Critical)';
      }
    }
    
    // Try control module voltage PID (standard OBD)
    final voltResponse = await _sendCommand('01 42\r');
    final voltBytes = _parseHexResponse(voltResponse);
    if (voltBytes.length >= 4 && voltBytes[0] == 0x41 && voltBytes[1] == 0x42) {
      final voltage = ((voltBytes[2] * 256) + voltBytes[3]) / 1000.0;
      if (voltage >= 14.0) return '${voltage.toStringAsFixed(1)}V (Charging)';
      if (voltage >= 12.4) return '${voltage.toStringAsFixed(1)}V (Good)';
      if (voltage >= 12.0) return '${voltage.toStringAsFixed(1)}V (Fair)';
      return '${voltage.toStringAsFixed(1)}V (Low)';
    }
    
    return 'N/A';
  }
  
  /// Strips ELM noise but keeps hex for [ _parseHexResponse ].
  String _normalizeVinRawForHex(String raw) {
    return raw
        .replaceAll('SEARCHING...', '')
        .replaceAll('BUS INIT: ...', '')
        .replaceAll('BUS INIT: OK', '')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .trim();
  }

  String? _vinFromPayloadBytes(List<int> payload) {
    final chars = <int>[];
    for (final b in payload) {
      if (b >= 0x20 && b <= 0x7E) chars.add(b);
    }
    var vin = String.fromCharCodes(chars);
    vin = vin.replaceAll(RegExp(r'[^A-HJ-NPR-Z0-9]'), '');
    if (vin.length >= 17) {
      final v = vin.substring(0, 17);
      if (RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(v)) return v;
    }
    return null;
  }

  /// Walks decoded OBD bytes for `49 02` ISO-TP frames (with or without spaces).
  String? _parseVinFromIsoTpBytes(List<int> bytes) {
    final payload = <int>[];
    var i = 0;
    while (i < bytes.length - 2) {
      if (bytes[i] == 0x49 && bytes[i + 1] == 0x02) {
        i += 2;
        if (i >= bytes.length) break;
        i += 1; // frame / sequence index
        while (i < bytes.length) {
          if (i + 1 < bytes.length &&
              bytes[i] == 0x49 &&
              bytes[i + 1] == 0x02) {
            break;
          }
          payload.add(bytes[i]);
          i++;
        }
        continue;
      }
      i++;
    }
    final fromFrames = _vinFromPayloadBytes(payload);
    if (fromFrames != null) return fromFrames;

    // Fallback: scan raw bytes for 17 consecutive valid VIN chars.
    // VIN uses [A-HJ-NPR-Z0-9] (no I, O, Q). Frame marker bytes like
    // 0x49 ('I'), 0x02, 0x01-0x03 all break the run, so any 17-char
    // run of valid VIN chars in the byte stream must be the actual VIN.
    // This handles any adapter frame format without needing to parse ISO-TP.
    final vinCharRe = RegExp(r'[A-HJ-NPR-Z0-9]');
    final run = <int>[];
    for (final b in bytes) {
      if (b >= 0x30 && b <= 0x5A && vinCharRe.hasMatch(String.fromCharCode(b))) {
        run.add(b);
      } else {
        if (run.length >= 17) {
          final candidate = String.fromCharCodes(run.sublist(0, 17));
          if (RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(candidate)) {
            return candidate;
          }
        }
        run.clear();
      }
    }
    if (run.length >= 17) {
      final candidate = String.fromCharCodes(run.sublist(0, 17));
      if (RegExp(r'^[A-HJ-NPR-Z0-9]{17}$').hasMatch(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  /// Parse VIN from raw ISO-TP frames using PCI byte (obdium approach).
  /// Works with ATCAF0 + ATS1: each line is one CAN frame, first byte is PCI.
  /// PCI high nibble: 0=single, 1=first frame, 2=consecutive frame.
  String? _parseVinFromPciFrames(String raw) {
    final payload = <int>[];

    final lines = raw
        .split('\r')
        .map((l) => l.replaceAll('\n', '').trim())
        .where((l) => l.isNotEmpty && !l.startsWith('>') && !l.contains('SEARCHING') && !l.contains('BUS INIT'))
        .toList();

    for (final line in lines) {
      final tokens = line
          .split(RegExp(r'\s+'))
          .where((s) => s.isNotEmpty && RegExp(r'^[0-9A-Fa-f]+$').hasMatch(s))
          .toList();

      if (tokens.isEmpty) continue;

      // Skip 3-char CAN address prefix (ATH1 mode e.g. "7E8")
      var idx = (tokens[0].length == 3) ? 1 : 0;
      if (idx >= tokens.length) continue;

      final pci = int.tryParse(tokens[idx], radix: 16);
      if (pci == null) continue;

      final frameType = pci >> 4;

      switch (frameType) {
        case 0x0: // Single frame — length in low nibble, data starts at idx+1
          final len = pci & 0x0F;
          for (int i = idx + 1; i < tokens.length && i <= idx + len; i++) {
            final b = int.tryParse(tokens[i], radix: 16);
            if (b != null) payload.add(b);
          }
          break;
        case 0x1: // First frame — skip PCI + length byte, data at idx+2
          for (int i = idx + 2; i < tokens.length; i++) {
            final b = int.tryParse(tokens[i], radix: 16);
            if (b != null) payload.add(b);
          }
          break;
        case 0x2: // Consecutive frame — skip PCI byte, data at idx+1
          for (int i = idx + 1; i < tokens.length; i++) {
            final b = int.tryParse(tokens[i], radix: 16);
            if (b != null) payload.add(b);
          }
          break;
      }
    }

    if (payload.isEmpty) return null;

    // Payload: 49 02 01 [VIN bytes...] — skip to after "49 02 XX"
    int vinStart = 0;
    for (int i = 0; i < payload.length - 2; i++) {
      if (payload[i] == 0x49 && payload[i + 1] == 0x02) {
        vinStart = i + 3; // skip 49, 02, frame-index byte
        break;
      }
    }

    if (vinStart >= payload.length) return null;
    return _vinFromPayloadBytes(payload.sublist(vinStart));
  }

  /// Parse VIN from ATH1 response. Each line: "7E8 <PCI> <data...>"
  /// Skip the CAN ID and PCI byte, concatenate data, find 490201, decode to ASCII.
  String? _parseVinFromHeaders(String raw) {
    return _parseVinFromIsoTpFrames(raw);
  }

  /// VIN parsing for multi-frame ISO-TP Mode 09 PID 02 responses.
  ///
  /// Adapter frames may look like:
  /// - With spaces: `7E8 10 14 49 02 01 31 47 31`
  /// - Without spaces: `7E81014490201314731`
  ///
  /// Decoding rules:
  /// 1. Split raw response into per-frame "lines"
  /// 2. For each line:
  ///    - Remove CAN header (first 3 hex chars like `7E8`) when present
  ///    - Remove ISO-TP PCI/frame byte (first byte, e.g. `10`, `21`, `22`)
  ///    - For first frame (`10`): remove `14 49 02 01`
  ///    - For continuation frames (`21`, `22`, ...): keep remaining bytes
  /// 3. Concatenate remaining hex bytes across frames
  /// 4. Convert hex -> ASCII
  /// 5. Trim to 17 VIN characters
  String? _parseVinFromIsoTpFrames(String raw) {
    print('VIN PARSER INPUT: $raw');
    final cleaned = raw
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .replaceAll('>', '')
        .trim();

    // Keep true frame boundaries from raw for ISO-TP parsing.
    final lines = raw
        .split(RegExp(r'[\r\n]+'))
        .map((l) => l.trim())
        .where((l) =>
            l.isNotEmpty &&
            !l.startsWith('>') &&
            !l.contains('SEARCHING') &&
            !l.contains('BUS INIT') &&
            !l.contains('UNABLE TO CONNECT') &&
            !l.contains('NO DATA') &&
            !l.contains('NODATA'))
        .toList();

    if (lines.isEmpty) return null;

    String? _findVinInHex(String hex) {
      final normalized = hex.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
      if (normalized.length < 34) return null; // VIN = 17 bytes

      final asciiChars = <int>[];
      for (int i = 0; i + 1 < normalized.length; i += 2) {
        final b = int.tryParse(normalized.substring(i, i + 2), radix: 16);
        if (b == null) break;
        asciiChars.add(b);
      }
      final ascii = String.fromCharCodes(asciiChars).toUpperCase();
      final vinMatch = RegExp(r'[A-HJ-NPR-Z0-9]{17}').firstMatch(ascii);
      return vinMatch?.group(0);
    }

    // CAF1 (ATCAF1) format:
    // In the wild, frames may be line-separated OR multiple frames can appear
    // on the same line. Example:
    //   `014 0: 490201314731 1: 504C3553483544 2: 37313335323434`
    // So we regex-extract ALL occurrences of `(<index>: <hex>)` from the
    // *entire* raw string.
    final caf1HexParts = <String>[];
    // Capture each `<frameIndex>:<hexPayload>` chunk, stopping payload right
    // before the next frame label (`N:`) or end-of-string. This works even if
    // the adapter collapses spaces between frames.
    final caf1FrameRe = RegExp(r'(\d+):\s*([0-9A-Fa-f]+?)(?=\s*\d+:|$)');
    for (final m in caf1FrameRe.allMatches(cleaned)) {
      final hex = m.group(2)?.toUpperCase() ?? '';
      if (hex.isNotEmpty) caf1HexParts.add(hex);
    }

    if (caf1HexParts.isNotEmpty) {
      final vin = _findVinInHex(caf1HexParts.join(''));
      if (vin != null) {
        print('VIN FOUND: $vin');
        return vin;
      }
    }

    final hexParts = <String>[];

    // Handle compact multi-frame blobs that may arrive on one line:
    // `7E810... 7E821... 7E822...`
    // and still tolerate other spacing variants.
    final frameChunks = <String>[];
    for (final line in lines) {
      final tokens = line.split(RegExp(r'\s+')).where((t) => t.isNotEmpty);
      var addedToken = false;
      for (final t in tokens) {
        if (RegExp(r'^[0-9A-Fa-f]+$').hasMatch(t) && t.length >= 4) {
          frameChunks.add(t);
          addedToken = true;
        }
      }
      // If a line has no clean tokens, fall back to the line itself.
      if (!addedToken) {
        frameChunks.add(line);
      }
    }

    for (final chunk in frameChunks) {
      // Normalize to continuous hex (drops spaces/colons).
      var hex = chunk.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
      if (hex.length < 4) continue; // need at least PCI byte + some data

      // Strip CAN address prefix if adapter includes it.
      // Example: `7E8` + remaining bytes => odd-length hex string (3 + even).
      if (hex.length.isOdd && hex.length >= 6) {
        hex = hex.substring(3);
      }

      if (hex.length < 4) continue;

      // ISO-TP: first byte is the PCI/frame indicator (10/21/22/...).
      var afterPci = hex.substring(2);
      if (afterPci.isEmpty) continue;

      // Keep payload after PCI for all frame types.
      hexParts.add(afterPci);
    }

    if (hexParts.isEmpty) return null;

    final vin = _findVinInHex(hexParts.join(''));
    if (vin != null) {
      print('VIN FOUND: $vin');
    }
    return vin;
  }

  String? _findVinDirectly(String raw) {
    final clean = raw.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    final asciiChars = <int>[];
    for (int i = 0; i + 1 < clean.length; i += 2) {
      final b = int.tryParse(clean.substring(i, i + 2), radix: 16);
      if (b == null) break;
      asciiChars.add(b);
    }
    final ascii = String.fromCharCodes(asciiChars).toUpperCase();
    final match = RegExp(r'[A-HJ-NPR-Z0-9]{17}').firstMatch(ascii);
    return match?.group(0);
  }

  Future<String> _readVinBody() async {
    if (_useMock) {
      String response = '';
      for (int attempt = 0; attempt < 3; attempt++) {
        response = await _sendCommand('09 02\r');
        if (response.contains('49') || response.contains('NO DATA')) break;
        await Future.delayed(const Duration(milliseconds: 200));
      }
      final cleaned = _cleanOBDResponse(response);
      final bytes = _parseHexResponse(cleaned);
      final v = _parseVinFromIsoTpBytes(bytes);
      if (v != null) {
        _cachedVIN = v;
        _lastVinReadError = null;
        _logDebug('VIN', 'mock_vin=$v');
        return v;
      }
      return '';
    }

    if (!_bluetoothService.isConnected) {
      _lastVinReadError = 'Not connected';
      _logDebug('VIN', 'not_connected');
      return '';
    }

    String lastRaw = '';
    try {
      // VIN session init (robust across ELM327 variants).
      try {
        await _bluetoothService.sendCommandWithResponse('ATZ', timeout: const Duration(seconds: 3));
        await _bluetoothService.sendCommandWithResponse('ATE0', timeout: const Duration(seconds: 1));
        await _bluetoothService.sendCommandWithResponse('ATL0', timeout: const Duration(seconds: 1));
        await _bluetoothService.sendCommandWithResponse('ATS0', timeout: const Duration(seconds: 1));
        await _bluetoothService.sendCommandWithResponse('ATH1', timeout: const Duration(seconds: 1));
        await _bluetoothService.sendCommandWithResponse('ATSP0', timeout: const Duration(seconds: 2));
        await _bluetoothService.sendCommandWithResponse('ATCAF1', timeout: const Duration(seconds: 1));
        await _bluetoothService.sendCommandWithResponse('ATST FF', timeout: const Duration(seconds: 1));
      } catch (_) {}

      for (int attempt = 0; attempt < 3; attempt++) {
        try {
          final raw = await _obdRawResponse('09 02', timeout: _kVinTimeout);
          lastRaw = raw;
          print('RAW VIN RESPONSE >>> $raw');
          _logDebug('VIN', 'raw_attempt_${attempt + 1}=${_shortRaw(raw)}');
          final upper = raw.toUpperCase();
          if (upper.contains('NO DATA') || upper.contains('NODATA')) {
            _lastVinReadError = 'NO DATA';
            await Future.delayed(const Duration(milliseconds: 500));
            continue;
          }
          _lastVinReadError = null;
          final finalVin = _parseVinFromPciFrames(raw) ??
              _parseVinFromIsoTpFrames(raw) ??
              _findVinDirectly(raw);
          if (finalVin != null) {
            print('FINAL VIN: $finalVin');
            _logDebug('VIN', 'parsed_vin=$finalVin');
            _cachedVIN = finalVin;
            _lastVinReadError = null;
            return finalVin;
          }
        } on TimeoutException {
          _lastVinReadError = 'Timeout';
          _logDebug('VIN', 'timeout_attempt_${attempt + 1}');
        } catch (e) {
          _lastVinReadError = e.toString();
          _logDebug('VIN', 'error_attempt_${attempt + 1}=$e');
        }
        await Future.delayed(const Duration(milliseconds: 800));
      }

      final preview = lastRaw.length > 60 ? lastRaw.substring(0, 60) : lastRaw;
      _lastVinReadError ??= 'Could not parse VIN. Raw: "$preview"';
      _logDebug('VIN', 'failed reason=${_lastVinReadError ?? "unknown"}');
      return '';
    } finally {
      // Restore settings for live data PIDs on both success and failure.
      try {
        await _bluetoothService.sendCommandWithResponse('ATH0', timeout: const Duration(seconds: 1));
        await _bluetoothService.sendCommandWithResponse('ATSP0', timeout: const Duration(seconds: 1));
        await _bluetoothService.sendCommandWithResponse('ATST32', timeout: const Duration(seconds: 1));
        _logDebug('VIN', 'restored_live_pid_state');
      } catch (e) {
        _logDebug('VIN', 'restore_failed=$e');
      }
    }
  }

  /// Read VIN (Mode 09 PID 02). Queued like other OBD commands; multi-frame safe.
  /// Set [forceRefresh] to true to force a fresh adapter request and bypass cache.
  Future<String> readVIN({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedVIN != null && _cachedVIN!.isNotEmpty) {
      return _cachedVIN!;
    }
    if (forceRefresh) {
      _cachedVIN = null;
    }
    _vinReadFuture ??= _readVinBody();
    try {
      return await _vinReadFuture!;
    } finally {
      _vinReadFuture = null;
    }
  }
  
  /// Stream live data for real-time dashboard updates
  /// Optimized for fast updates - reads core PIDs every cycle,
  /// and other PIDs on alternating cycles
  Stream<Map<String, dynamic>> streamLiveData() async* {
    int cycle = 0;
    double lastCoolantTemp = 0;
    double lastThrottlePosition = 0;
    double lastFuelLevel = 0;
    double lastIntakeAirTemp = 0;
    
    while (true) {
      try {
        // Always read RPM and speed (most important for real-time)
        final rpm = await readRPM();
        final speed = await readSpeed();
        
        // Read other PIDs less frequently (every 3rd cycle)
        // This gives ~3x faster updates for RPM/speed
        if (cycle % 3 == 0) {
          lastCoolantTemp = await readCoolantTemp();
          lastThrottlePosition = await readThrottlePosition();
        } else if (cycle % 3 == 1) {
          lastFuelLevel = await readFuelLevel();
          lastIntakeAirTemp = await readIntakeAirTemp();
        }
        
        yield {
          'rpm': rpm,
          'speed': speed,
          'coolantTemp': lastCoolantTemp,
          'throttlePosition': lastThrottlePosition,
          'fuelLevel': lastFuelLevel,
          'intakeAirTemp': lastIntakeAirTemp,
          'timestamp': DateTime.now(),
        };
        
        cycle++;
        // Minimal delay - the OBD reads themselves take time
        await Future.delayed(const Duration(milliseconds: 50));
      } catch (e) {
        _logDebug('LIVE', 'stream_error=$e');
        yield {'error': e.toString()};
        break;
      }
    }
  }
  
  /// Stop streaming live data
  void stopStreaming() {
    if (_useMock) {
      _mockService.stopStreaming();
    }
  }
  
  /// Get all live data at once
  Future<Map<String, dynamic>> getAllLiveData() async {
    return {
      'rpm': await readRPM(),
      'speed': await readSpeed(),
      'coolantTemp': await readCoolantTemp(),
      'throttlePosition': await readThrottlePosition(),
      'fuelLevel': await readFuelLevel(),
      'intakeAirTemp': await readIntakeAirTemp(),
      'oilLife': await readOilLife(),
      'batteryStatus': await readBatteryStatus(),
      'tirePressure': await readTirePressure(),
      'mileage': await readMileage(),
    };
  }
  
  /// Read vehicle mileage/odometer
  /// Tries standard Mode 09 PID 0A first, then manufacturer-specific PIDs
  Future<double> readMileage({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _cachedMileage != null &&
        _cachedMileage! > 0 &&
        _lastMileageReadAt != null &&
        DateTime.now().difference(_lastMileageReadAt!) <= _kMileageCacheTtl) {
      return _cachedMileage!;
    }
    if (forceRefresh) {
      _cachedMileage = null;
      _lastMileageReadAt = null;
    }

    bool isNoData(String response) {
      final upper = response.toUpperCase();
      return upper.contains('NO DATA') || upper.contains('NODATA');
    }

    double normalizeMileage(double rawValue) {
      return rawValue;
    }

    int? parseStandard090A(String response) {
      final bytes = _parseHexResponse(response);
      for (int i = 0; i + 5 < bytes.length; i++) {
        if (bytes[i] == 0x49 && bytes[i + 1] == 0x0A) {
          final remaining = bytes.length - i;
          // GM-like format: 49 0A XX AA BB CC (3-byte mileage after metadata byte)
          if (remaining == 6) {
            return (bytes[i + 3] << 16) |
                (bytes[i + 4] << 8) |
                bytes[i + 5];
          }
          // 4-byte mileage: 49 0A XX AA BB CC DD
          if (remaining >= 7) {
            return (bytes[i + 3] << 24) |
                (bytes[i + 4] << 16) |
                (bytes[i + 5] << 8) |
                bytes[i + 6];
          }
        }
      }
      return null;
    }

    int? parse61Or62WithMarker(String response, int marker) {
      final bytes = _parseHexResponse(response);
      for (int i = 0; i + 4 < bytes.length; i++) {
        if (bytes[i] == marker) {
          return (bytes[i + 2] << 16) | (bytes[i + 3] << 8) | bytes[i + 4];
        }
      }
      return null;
    }

    int? parseBmwResponse(String response) {
      final bytes = _parseHexResponse(response);
      final idx = bytes.indexOf(0x62);
      if (idx >= 0 && idx + 3 < bytes.length) {
        return (bytes[idx + 1] << 16) | (bytes[idx + 2] << 8) | bytes[idx + 3];
      }
      return null;
    }

    Future<double?> attempt({
      required String command,
      required int? Function(String response) parser,
    }) async {
      try {
        final response = await _sendCommand(command, timeout: const Duration(seconds: 10));
        print('Mileage raw: $response');
        if (response.trim().isEmpty || isNoData(response)) return null;

        final mileage = parser(response);
        print('Parsed mileage: ${mileage ?? -1}');
        if (mileage != null && mileage > 0) {
          return normalizeMileage(mileage.toDouble());
        }
      } catch (_) {
        // continue fallback chain
      }
      return null;
    }

    // STEP 1 - Standard OBD
    final standardMileage = await attempt(
      command: '09 0A\r',
      parser: parseStandard090A,
    );
    if (standardMileage != null) {
      _cachedMileage = standardMileage;
      _lastMileageReadAt = DateTime.now();
      return standardMileage;
    }

    // STEP 2 - Manufacturer-specific fallback
    _cachedVIN ??= await readVIN();
    final manufacturer = _getManufacturer(_cachedVIN ?? '');

    if (manufacturer == 'gm') {
      final gmMileage = await attempt(
        command: '22 02 00\r',
        parser: (r) => parse61Or62WithMarker(r, 0x62),
      );
      if (gmMileage != null) {
        _cachedMileage = gmMileage;
        _lastMileageReadAt = DateTime.now();
        return gmMileage;
      }
    }

    if (manufacturer == 'ford') {
      final fordMileage = await attempt(
        command: '22 40 00\r',
        parser: (r) => parse61Or62WithMarker(r, 0x62),
      );
      if (fordMileage != null) {
        _cachedMileage = fordMileage;
        _lastMileageReadAt = DateTime.now();
        return fordMileage;
      }
    }

    if (manufacturer == 'toyota') {
      final toyotaMileage = await attempt(
        command: '21 02\r',
        parser: (r) => parse61Or62WithMarker(r, 0x61),
      );
      if (toyotaMileage != null) {
        _cachedMileage = toyotaMileage;
        _lastMileageReadAt = DateTime.now();
        return toyotaMileage;
      }
    }

    if (manufacturer == 'nissan') {
      final nissanMileage = await attempt(
        command: '21 81\r',
        parser: (r) => parse61Or62WithMarker(r, 0x61),
      );
      if (nissanMileage != null) {
        _cachedMileage = nissanMileage;
        _lastMileageReadAt = DateTime.now();
        return nissanMileage;
      }
    }

    if (manufacturer == 'honda') {
      final hondaMileage = await attempt(
        command: '22 13 00\r',
        parser: (r) => parse61Or62WithMarker(r, 0x62),
      );
      if (hondaMileage != null) {
        _cachedMileage = hondaMileage;
        _lastMileageReadAt = DateTime.now();
        return hondaMileage;
      }
    }

    if (manufacturer == 'bmw') {
      final bmwMileage = await attempt(
        command: '22 10 01\r',
        parser: parseBmwResponse,
      );
      if (bmwMileage != null) {
        _cachedMileage = bmwMileage;
        _lastMileageReadAt = DateTime.now();
        return bmwMileage;
      }
    }

    return -1.0;
  }
  
  /// Perform a complete scan and create a snapshot
  Future<ScanSnapshot> performScan(String vehicleId) async {
    final dtcs = await readDiagnosticCodesAsDTC();
    final fuelLevel = await readFuelLevel();
    final batteryStatus = await readBatteryStatus();
    
    // Create live data map
    final liveData = {
      'fuelLevel': fuelLevel,
      'batteryStatus': batteryStatus,
    };

    return ScanSnapshot(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      vehicleId: vehicleId,
      timestamp: DateTime.now(),
      diagnosticCodes: dtcs,
      liveData: liveData,
    );
  }
}
