import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:bluetooth_classic/bluetooth_classic.dart';
import 'package:bluetooth_classic/models/device.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;

/// Bluetooth connection type
enum BluetoothConnectionType {
  ble,      // Bluetooth Low Energy (newer adapters)
  classic,  // Classic Bluetooth SPP (most ELM327 adapters)
}

class ObdTrafficEntry {
  ObdTrafficEntry({
    required this.timestamp,
    required this.direction,
    required this.payload,
  });

  final DateTime timestamp;
  final String direction; // TX or RX
  final String payload;
}

/// Service for Bluetooth device scanning, connection, and communication
/// Specifically designed for OBD-II ELM327 adapters
/// 
/// Based on flutter_blue_plus best practices:
/// - MTU negotiation for better throughput
/// - Proper subscription management
/// - Connection state handling with reconnection
class BluetoothService {
  static final BluetoothService _instance = BluetoothService._internal();
  factory BluetoothService() => _instance;
  BluetoothService._internal();

  BluetoothConnectionType? _connectionType;
  BluetoothConnectionType? get connectionType => _connectionType;

  // ===== CLASSIC BLUETOOTH =====
  final BluetoothClassic _bluetoothClassic = BluetoothClassic();
  Device? _classicDevice;
  StreamSubscription<Uint8List>? _classicDataSubscription;
  bool _classicConnected = false;
  
  // ===== BLE =====
  fbp.BluetoothDevice? _bleDevice;
  fbp.BluetoothCharacteristic? _writeCharacteristic;
  fbp.BluetoothCharacteristic? _readCharacteristic;
  StreamSubscription<List<int>>? _notifySubscription;
  StreamSubscription<fbp.BluetoothConnectionState>? _connectionStateSubscription;
  StreamSubscription<List<fbp.ScanResult>>? _scanSubscription;
  int _mtu = 23; // Default MTU

  // Raw data stream for external listeners (e.g. OBDService)
  final StreamController<List<int>> _dataStreamController =
      StreamController<List<int>>.broadcast();
  Stream<List<int>> get dataStream => _dataStreamController.stream;

  // Common OBD device name patterns
  static const List<String> _obdNamePatterns = [
    'obd', 'elm327', 'elm', 'vlink', 'veepeak', 'bafx', 'carista', 
    'obdlink', 'konnwei', 'ancel', 'vgate', 'icar', 'scanner', 'diagnostic'
  ];

  // Standard SPP UUID for ELM327
  static const String _sppUuid = '00001101-0000-1000-8000-00805f9b34fb';
  
  // Common OBD BLE service UUIDs
  static const List<String> _obdServiceUuids = [
    '0000fff0-0000-1000-8000-00805f9b34fb',
    '0000ffe0-0000-1000-8000-00805f9b34fb',
    '000018f0-0000-1000-8000-00805f9b34fb',
  ];

  bool _isScanning = false;
  final List<dynamic> _discoveredDevices = [];
  
  // Shared response handling
  final StringBuffer _responseBuffer = StringBuffer();
  Completer<String>? _responseCompleter;
  DateTime? _lastCommandAt;
  static const int _kMaxTrafficEntries = 400;
  final List<ObdTrafficEntry> _trafficBuffer = [];

  /// Serializes ELM327 command/response so concurrent callers (live PIDs + DTC/VIN)
  /// never cancel or steal each other's completer.
  Future<dynamic> _transportChain = Future.value();
  
  // Callbacks
  void Function()? onDisconnected;

  String? get connectedDeviceName {
    if (_connectionType == BluetoothConnectionType.classic) {
      return _classicDevice?.name;
    } else if (_connectionType == BluetoothConnectionType.ble) {
      return _bleDevice?.platformName;
    }
    return null;
  }
  
  bool get isConnected {
    if (_connectionType == BluetoothConnectionType.classic) {
      return _classicConnected;
    } else if (_connectionType == BluetoothConnectionType.ble) {
      return _bleDevice?.isConnected ?? false;
    }
    return false;
  }
  
  bool get isScanning => _isScanning;
  List<dynamic> get discoveredDevices => List.unmodifiable(_discoveredDevices);
  int get mtu => _mtu;

  Future<void> initialize() async {
    // Set log level for debugging (can be changed to LogLevel.none in production)
    // fbp.FlutterBluePlus.setLogLevel(fbp.LogLevel.warning, color: false);
  }

  List<ObdTrafficEntry> get recentTraffic => List.unmodifiable(_trafficBuffer);

  void clearTraffic() => _trafficBuffer.clear();

  void _recordTraffic(String direction, String payload) {
    final sanitized = payload
        .replaceAll('\r', r'\r')
        .replaceAll('\n', r'\n')
        .trim();
    _trafficBuffer.add(
      ObdTrafficEntry(
        timestamp: DateTime.now(),
        direction: direction,
        payload: sanitized,
      ),
    );
    if (_trafficBuffer.length > _kMaxTrafficEntries) {
      _trafficBuffer.removeAt(0);
    }
  }

  Future<bool> isBluetoothEnabled() async {
    try {
      final adapterState = await fbp.FlutterBluePlus.adapterState.first;
      return adapterState == fbp.BluetoothAdapterState.on;
    } catch (e) {
      return false;
    }
  }

  Future<bool> requestPermissions() async {
    try {
      if (!kIsWeb && Platform.isAndroid) {
        await fbp.FlutterBluePlus.turnOn();
      }
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<void> startScan({Duration timeout = const Duration(seconds: 10)}) async {
    if (_isScanning) return;
    _discoveredDevices.clear();
    _isScanning = true;

    try {
      // ===== CLASSIC BLUETOOTH (most ELM327 adapters) =====
      try {
        final bondedDevices = await _bluetoothClassic.getPairedDevices();
        for (var device in bondedDevices) {
          if (_isOBDDevice(device.name ?? '')) {
            _discoveredDevices.add(device);
          }
        }
      } catch (e) {
        print('Classic BT scan error: $e');
      }
      
      // ===== BLE SCAN =====
      try {
        // Wait for Bluetooth to be enabled
        final adapterState = await fbp.FlutterBluePlus.adapterState
            .where((val) => val == fbp.BluetoothAdapterState.on)
            .first
            .timeout(const Duration(seconds: 3), onTimeout: () => fbp.BluetoothAdapterState.off);
            
        if (adapterState == fbp.BluetoothAdapterState.on) {
          // Cancel any previous scan subscription
          await _scanSubscription?.cancel();
          
          // Listen to scan results (use onScanResults for better performance)
          _scanSubscription = fbp.FlutterBluePlus.onScanResults.listen(
            (results) {
              for (fbp.ScanResult result in results) {
                final device = result.device;
                final name = device.platformName.isNotEmpty 
                    ? device.platformName 
                    : result.advertisementData.advName;
                    
                if (_isOBDDevice(name)) {
                  // Avoid duplicates
                  if (!_discoveredDevices.any((d) => 
                      d is fbp.BluetoothDevice && d.remoteId == device.remoteId)) {
                    _discoveredDevices.add(device);
                  }
                }
              }
            },
            onError: (e) => print('BLE scan error: $e'),
          );
          
          // Cancel subscription when scan completes
          fbp.FlutterBluePlus.cancelWhenScanComplete(_scanSubscription!);
          
          // Start scan with filters for OBD service UUIDs (reduces main thread usage)
          await fbp.FlutterBluePlus.startScan(
            withServices: _obdServiceUuids.map((u) => fbp.Guid(u)).toList(),
            timeout: timeout,
            androidUsesFineLocation: true,
          );
          
          // Also do a general scan for name-based matching
          await fbp.FlutterBluePlus.startScan(
            timeout: timeout,
            androidUsesFineLocation: true,
          );
        }
      } catch (e) {
        print('BLE scan error: $e');
      }
      
      // Wait for scan to complete
      await fbp.FlutterBluePlus.isScanning
          .where((val) => val == false)
          .first
          .timeout(timeout + const Duration(seconds: 1), onTimeout: () => false);
          
    } finally {
      _isScanning = false;
    }
  }

  bool _isOBDDevice(String name) {
    if (name.isEmpty) return false;
    final lower = name.toLowerCase();
    return _obdNamePatterns.any((p) => lower.contains(p));
  }

  Future<void> stopScan() async {
    try { 
      await fbp.FlutterBluePlus.stopScan();
      await _scanSubscription?.cancel();
    } catch (e) {}
    _isScanning = false;
  }

  Future<void> connect(dynamic device, {int retries = 3}) async {
    Exception? lastError;
    
    for (int i = 0; i < retries; i++) {
      try {
        if (device is Device) {
          await _connectClassic(device);
          return;
        } else if (device is fbp.BluetoothDevice) {
          await _connectBLE(device);
          return;
        } else {
          throw Exception('Unknown device type');
        }
      } catch (e) {
        lastError = Exception('Attempt ${i + 1} failed: $e');
        print(lastError);
        
        // Wait before retry with exponential backoff
        if (i < retries - 1) {
          await Future.delayed(Duration(milliseconds: 500 * (i + 1)));
          await _cleanupConnection();
        }
      }
    }
    
    throw lastError ?? Exception('Failed to connect after $retries attempts');
  }
  
  Future<void> _connectClassic(Device device) async {
    if (isConnected) await disconnect();

    try {
      _classicDevice = device;
      _connectionType = BluetoothConnectionType.classic;
      
      // Connect with standard SPP UUID
      await _bluetoothClassic.connect(device.address, _sppUuid);
      
      // Set up data listener
      _classicDataSubscription = _bluetoothClassic.onDeviceDataReceived().listen(
        (Uint8List data) => _onDataReceived(data),
        onError: (e) {
          print('Classic BT data error: $e');
          _handleDisconnection();
        },
        onDone: () => _handleDisconnection(),
      );
      
      _classicConnected = true;
      _responseBuffer.clear();
      
      // Initialize ELM327
      await _initializeELM327();
      
    } catch (e) {
      await _cleanupConnection();
      rethrow;
    }
  }
  
  Future<void> _connectBLE(fbp.BluetoothDevice device) async {
    if (isConnected) await disconnect();

    try {
      _bleDevice = device;
      _connectionType = BluetoothConnectionType.ble;
      
      // Connect with autoConnect: false for faster initial connection
      await device.connect(
        timeout: const Duration(seconds: 10),
        autoConnect: false,
        mtu: null, // Will request MTU after connection
      );
      
      // Listen for disconnection
      _connectionStateSubscription = device.connectionState.listen((state) {
        if (state == fbp.BluetoothConnectionState.disconnected) {
          print('BLE disconnected: ${device.disconnectReason?.code} ${device.disconnectReason?.description}');
          _handleDisconnection();
        }
      });
      
      // Request larger MTU for better throughput (max 512 on Android, 251 on iOS)
      if (!kIsWeb && Platform.isAndroid) {
        try {
          _mtu = await device.requestMtu(512);
          print('MTU set to: $_mtu');
        } catch (e) {
          print('MTU request failed: $e');
        }
      }

      // Discover services
      final services = await device.discoverServices();
      await _findCharacteristics(services, device);

      if (_writeCharacteristic == null) {
        throw Exception('No write characteristic found - device may use Classic Bluetooth');
      }

      _responseBuffer.clear();
      
      // Initialize ELM327
      await _initializeELM327();
      
    } catch (e) {
      await _cleanupConnection();
      rethrow;
    }
  }
  
  /// True if response looks like a valid Mode 01 reply (contains 0x41).
  bool _isValidMode01ProbeResponse(String response) {
    final r = response.trim().toUpperCase();
    if (r.isEmpty || r.contains('NO DATA') || r.contains('NODATA')) return false;
    return r.contains('41'); // Mode 01 response byte in hex
  }

  Future<void> _initializeELM327() async {
    try {
      // Reset - allow more time for adapter initialization
      await sendCommandWithResponse('ATZ', timeout: const Duration(seconds: 3));
      await Future.delayed(const Duration(milliseconds: 300));
      
      // Basic setup commands for faster communication
      await sendCommandWithResponse('ATE0', timeout: const Duration(seconds: 1)); // Echo off
      await sendCommandWithResponse('ATL0', timeout: const Duration(seconds: 1)); // Linefeeds off  
      await sendCommandWithResponse('ATH0', timeout: const Duration(seconds: 1)); // Headers off
      await sendCommandWithResponse('ATS0', timeout: const Duration(seconds: 1)); // Spaces off (faster)
      // Helps ISO-TP multi-frame responses (e.g. Mode 09 VIN) on some adapters
      try {
        await sendCommandWithResponse('ATCAF1', timeout: const Duration(seconds: 1));
      } catch (_) {}
      await sendCommandWithResponse('ATSP0', timeout: const Duration(seconds: 1)); // Auto protocol
      await sendCommandWithResponse('ATAT1', timeout: const Duration(seconds: 1)); // Adaptive timing on
      await sendCommandWithResponse('ATST32', timeout: const Duration(seconds: 1)); // Timeout 200ms (32 * 4ms)

      // Protocol probe: if auto fails, try CAN 11bit then 29bit (e.g. modern BMW)
      try {
        final r = await sendCommandWithResponse('01 00', timeout: const Duration(seconds: 2));
        if (_isValidMode01ProbeResponse(r)) return;
      } on TimeoutException {
        // fall through
      } catch (e) {
        // empty or other
      }
      await sendCommandWithResponse('ATSP6', timeout: const Duration(seconds: 1)); // CAN 11 bit 500 kbps
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        final r = await sendCommandWithResponse('01 00', timeout: const Duration(seconds: 2));
        if (_isValidMode01ProbeResponse(r)) return;
      } on TimeoutException {
        // fall through
      } catch (e) {}
      await sendCommandWithResponse('ATSP7', timeout: const Duration(seconds: 1)); // CAN 29 bit 500 kbps
      await Future.delayed(const Duration(milliseconds: 200));
      try {
        await sendCommandWithResponse('01 00', timeout: const Duration(seconds: 2));
      } on TimeoutException {
        // leave at ATSP7; app can still try later
      } catch (e) {}
      
    } catch (e) {
      throw Exception('Failed to initialize ELM327: $e');
    }
  }
  
  Future<void> _findCharacteristics(List<fbp.BluetoothService> services, fbp.BluetoothDevice device) async {
    // Look for OBD-specific services first
    for (var service in services) {
      final serviceUuid = service.uuid.str.toLowerCase();
      
      // Check if this is a known OBD service
      final isOBDService = _obdServiceUuids.any((uuid) => serviceUuid.contains(uuid.substring(4, 8)));
      
      for (var char in service.characteristics) {
        // Prefer characteristics from OBD services
        if (_writeCharacteristic == null && 
            (char.properties.write || char.properties.writeWithoutResponse)) {
          _writeCharacteristic = char;
        }
        if (_readCharacteristic == null && char.properties.notify) {
          _readCharacteristic = char;
        }
        
        // If we found both in an OBD service, we're done
        if (isOBDService && _writeCharacteristic != null && _readCharacteristic != null) {
          break;
        }
      }
    }
    
    // Set up notifications on the read characteristic
    if (_readCharacteristic != null) {
      await _readCharacteristic!.setNotifyValue(true);
      
      _notifySubscription = _readCharacteristic!.onValueReceived.listen((data) {
        _onDataReceived(Uint8List.fromList(data));
      });
      
      // Auto-cancel subscription on disconnect
      device.cancelWhenDisconnected(_notifySubscription!);
    }
  }
  
  /// Handle incoming data from either Classic BT or BLE
  void _onDataReceived(Uint8List data) {
    _dataStreamController.add(List<int>.from(data));
    try {
      final text = utf8.decode(data, allowMalformed: true);
      _recordTraffic('RX', text);
      _responseBuffer.write(text);
      
      // Check for ELM327 prompt '>'
      final response = _responseBuffer.toString();
      if (response.contains('>')) {
        final endIdx = response.indexOf('>');
        final result = response.substring(0, endIdx)
            .replaceAll('\r', ' ')
            .replaceAll('\n', ' ')
            .trim();
        
        _responseBuffer.clear();
        
        if (_responseCompleter != null && !_responseCompleter!.isCompleted) {
          _responseCompleter!.complete(result);
        }
      }
    } catch (e) {
      // Just accumulate raw data
      final fallback = String.fromCharCodes(data);
      _recordTraffic('RX', fallback);
      _responseBuffer.write(fallback);
    }
  }
  
  void _handleDisconnection() {
    _classicConnected = false;
    _responseCompleter?.completeError(Exception('Disconnected'));
    _responseCompleter = null;
    onDisconnected?.call();
  }
  
  Future<void> _cleanupConnection() async {
    // Classic BT cleanup
    _classicDataSubscription?.cancel();
    _classicDataSubscription = null;
    try { await _bluetoothClassic.disconnect(); } catch (e) {}
    _classicDevice = null;
    _classicConnected = false;
    
    // BLE cleanup
    _notifySubscription?.cancel();
    _notifySubscription = null;
    _connectionStateSubscription?.cancel();
    _connectionStateSubscription = null;
    try { await _bleDevice?.disconnect(); } catch (e) {}
    _bleDevice = null;
    _writeCharacteristic = null;
    _readCharacteristic = null;
    
    _connectionType = null;
    _responseBuffer.clear();
    _responseCompleter = null;
    _mtu = 23;
    _transportChain = Future.value();
  }

  Future<void> disconnect() async {
    try {
      if (_connectionType == BluetoothConnectionType.classic) {
        await _bluetoothClassic.disconnect();
      } else if (_bleDevice != null) {
        await _bleDevice!.disconnect();
      }
    } catch (e) {}
    await _cleanupConnection();
  }

  /// Send OBD command and wait for response (queued — one transaction at a time).
  Future<String> sendCommandWithResponse(String command, {
    Duration timeout = const Duration(milliseconds: 500),
  }) {
    if (!isConnected) return Future.value('');

    final taskCompleter = Completer<String>();
    _transportChain = _transportChain
        .catchError((_) {})
        .then((_) async {
      try {
        final result = await _sendCommandWithResponseUnqueued(command, timeout);
        if (!taskCompleter.isCompleted) taskCompleter.complete(result);
      } on TimeoutException catch (e) {
        if (!taskCompleter.isCompleted) taskCompleter.completeError(e);
      } catch (_) {
        if (!taskCompleter.isCompleted) taskCompleter.complete('');
      }
    });
    return taskCompleter.future;
  }

  Future<String> _sendCommandWithResponseUnqueued(String command, Duration timeout) async {
    if (_responseCompleter != null && !_responseCompleter!.isCompleted) {
      _responseCompleter!.completeError(Exception('Cancelled'));
    }

    try {
      _responseBuffer.clear();
      _responseCompleter = Completer<String>();

      final cmdWithCR = '$command\r';
      _recordTraffic('TX', command);
      const minGap = Duration(milliseconds: 80);
      final now = DateTime.now();
      if (_lastCommandAt != null) {
        final elapsed = now.difference(_lastCommandAt!);
        if (elapsed < minGap) {
          await Future.delayed(minGap - elapsed);
        }
      }

      if (_connectionType == BluetoothConnectionType.classic) {
        await _bluetoothClassic.write(cmdWithCR);
      } else if (_writeCharacteristic != null) {
        final bytes = utf8.encode(cmdWithCR);

        if (_writeCharacteristic!.properties.write) {
          await _writeCharacteristic!.write(bytes);
        } else if (_writeCharacteristic!.properties.writeWithoutResponse) {
          await _writeCharacteristic!.write(bytes, withoutResponse: true);
        }
      }
      _lastCommandAt = DateTime.now();

      final result = await _responseCompleter!.future.timeout(
        timeout,
        onTimeout: () {
          _responseBuffer.clear();
          throw TimeoutException('Response timeout', timeout);
        },
      );

      return result;
    } on TimeoutException {
      rethrow;
    } catch (e) {
      return '';
    } finally {
      _responseCompleter = null;
    }
  }

  /// Dispose all resources
  void dispose() {
    _scanSubscription?.cancel();
    _classicDataSubscription?.cancel();
    _notifySubscription?.cancel();
    _connectionStateSubscription?.cancel();
    _dataStreamController.close();
    disconnect();
  }
}
