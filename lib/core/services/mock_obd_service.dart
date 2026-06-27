import 'dart:async';
import 'dart:math';

/// Mock OBD2 service that simulates a real OBD2 scanner and vehicle ECU
/// 
/// This mock behaves exactly like a real OBD2 scanner:
/// - Accepts real OBD2 protocol commands (e.g., "01 0C\r", "03\r")
/// - Returns protocol-compliant hex responses
/// - Simulates an ECU that stores DTCs until cleared
/// - Simulates live sensor data that changes over time
/// 
/// To change which DTCs are returned, modify the _ecuStoredDTCs list below.
/// The codes persist in the simulated ECU until cleared (just like a real vehicle).
class MockOBDService {
  // Simulated ECU state - DTCs stored in the vehicle's ECU
  // Modify this list to change which codes the "vehicle" has
  // These codes persist until cleared via Mode 04 (just like a real ECU)
  // Using a getter instead of const to ensure hot reload picks up changes
  static List<String> get _ecuStoredDTCs => ['P0013', 'P0420'];
  
  // Current state of the simulated ECU
  List<String> _currentDTCs = [];
  bool _codesCleared = false;
  final Random _random = Random();
  
  // Simulated live data (changes over time)
  double _rpm = 800.0;
  double _speed = 0.0;
  double _coolantTemp = 90.0;
  double _throttlePosition = 0.0;
  double _fuelLevel = 75.0;
  double _intakeAirTemp = 25.0;
  double _oilLife = 65.0;
  double _mileage = 5000.0; // Current vehicle mileage in miles
  
  bool _isStreaming = false;
  bool _initialized = false;
  
  MockOBDService() {
    // Initialize ECU with default DTCs (simulates a vehicle with stored codes)
    _currentDTCs = List<String>.from(_ecuStoredDTCs);
  }
  
  /// Send OBD2 command and get protocol-compliant response
  /// 
  /// This method simulates exactly how a real OBD2 scanner communicates.
  /// Commands should be in format: "01 0C\r" (mode + PID + carriage return)
  /// 
  /// Supported commands:
  /// - AT commands: ATZ, ATE0, ATL0, ATH0, ATSP0, ATRV, ATI
  /// - Mode 01: Show current data (live sensor readings)
  /// - Mode 03: Show stored DTCs (reads from simulated ECU)
  /// - Mode 04: Clear DTCs (clears simulated ECU)
  /// - Mode 07: Show pending DTCs
  /// - Mode 09: Vehicle information (VIN, etc.)
  Future<String> sendCommand(String command) async {
    // Remove whitespace and carriage return/line feed
    final cleanCommand = command.trim().replaceAll(RegExp(r'[\r\n]'), '').toUpperCase();
    
    // Simulate response delay (real OBD2 scanners have ~100-300ms delay)
    await Future.delayed(Duration(milliseconds: 100 + _random.nextInt(200)));
    
    // Handle AT commands (ELM327 initialization)
    if (cleanCommand.startsWith('AT')) {
      return _handleATCommand(cleanCommand);
    }
    
    // Handle OBD2 mode commands
    if (cleanCommand.length >= 2) {
      final mode = cleanCommand.substring(0, 2);
      
      switch (mode) {
        case '01': // Show current data
          return _handleMode01(cleanCommand);
        case '03': // Show stored DTCs
          return _handleMode03();
        case '04': // Clear DTCs
          return _handleMode04();
        case '07': // Show pending DTCs
          return _handleMode07();
        case '09': // Vehicle information
          return _handleMode09(cleanCommand);
        default:
          return 'NO DATA\r';
      }
    }
    
    return '?\r'; // Unknown command
  }
  
  /// Handle AT commands (ELM327 adapter commands)
  String _handleATCommand(String command) {
    switch (command) {
      case 'ATZ':
        // Reset scanner (like a real ELM327 adapter)
        _initialized = false;
        // Note: Real scanners don't reset ECU DTCs on ATZ, but for hot reload
        // we reinitialize from defaults if ECU is empty
        if (_currentDTCs.isEmpty && !_codesCleared) {
          _currentDTCs = List<String>.from(_ecuStoredDTCs);
        }
        return 'ELM327 v1.5\r>\r';
      case 'ATE0':
        return 'OK\r>\r';
      case 'ATL0':
        return 'OK\r>\r';
      case 'ATH0':
        return 'OK\r>\r';
      case 'ATSP0':
        _initialized = true;
        return 'OK\r>\r';
      case 'ATRV':
        // Read voltage
        final voltage = 12.4 + _random.nextDouble() * 0.8;
        return '${voltage.toStringAsFixed(1)}V\r>\r';
      case 'ATI':
        return 'ELM327 v1.5\r>\r';
      default:
        return 'OK\r>\r';
    }
  }
  
  /// Handle Mode 01: Show current data (live sensor data)
  String _handleMode01(String command) {
    if (command.length < 5) {
      return 'NO DATA\r';
    }
    
    final pid = command.substring(3, 5); // Extract PID (e.g., "0C" from "01 0C")
    
    // Update simulated values
    _updateSimulatedValues();
    
    switch (pid) {
      case '0C': // Engine RPM
        final rpm = _rpm.toInt();
        final byteA = (rpm * 4) ~/ 256;
        final byteB = (rpm * 4) % 256;
        return '41 0C ${byteA.toRadixString(16).padLeft(2, '0').toUpperCase()} ${byteB.toRadixString(16).padLeft(2, '0').toUpperCase()}\r>\r';
      
      case '0D': // Vehicle Speed
        final speed = _speed.toInt();
        return '41 0D ${speed.toRadixString(16).padLeft(2, '0').toUpperCase()}\r>\r';
      
      case '05': // Engine Coolant Temperature
        final temp = (_coolantTemp + 40).toInt();
        return '41 05 ${temp.toRadixString(16).padLeft(2, '0').toUpperCase()}\r>\r';
      
      case '0F': // Intake Air Temperature
        final temp = (_intakeAirTemp + 40).toInt();
        return '41 0F ${temp.toRadixString(16).padLeft(2, '0').toUpperCase()}\r>\r';
      
      case '11': // Throttle Position
        final throttle = ((_throttlePosition / 100) * 255).toInt();
        return '41 11 ${throttle.toRadixString(16).padLeft(2, '0').toUpperCase()}\r>\r';
      
      case '2F': // Fuel Tank Level Input
        final fuel = ((_fuelLevel / 100) * 255).toInt();
        return '41 2F ${fuel.toRadixString(16).padLeft(2, '0').toUpperCase()}\r>\r';
      
      case '00': // PIDs supported [01-20]
        return '41 00 BE 1F A8 13\r>\r'; // Example: supports many PIDs
      
      default:
        return 'NO DATA\r';
    }
  }
  
  /// Handle Mode 03: Show stored DTCs
  /// 
  /// This simulates reading DTCs from the vehicle's ECU.
  /// In a real vehicle, DTCs are stored in the ECU until cleared.
  /// 
  /// For development: Always sync with current defaults on each scan (for hot reload convenience).
  /// This allows changing _ecuStoredDTCs and seeing changes immediately after hot reload.
  /// In production with a real scanner, codes would persist as-is until cleared.
  String _handleMode03() {
    // Get current defaults (getter ensures we always read the latest value after hot reload)
    final currentDefaults = _ecuStoredDTCs;
    
    // If codes were cleared, reinitialize from current defaults
    // This simulates a vehicle that has codes - after clearing, new codes can appear
    if (_codesCleared) {
      _currentDTCs = List<String>.from(currentDefaults);
      _codesCleared = false; // Reset flag so codes persist until next clear
    }
    
    // Reinitialize from defaults if ECU is empty
    if (_currentDTCs.isEmpty) {
      _currentDTCs = List<String>.from(currentDefaults);
    }
    
    // For development: Always sync with defaults on each scan (for hot reload convenience)
    // This ensures any changes to _ecuStoredDTCs are immediately reflected
    // In a real vehicle, this wouldn't happen - codes would persist until cleared
    // But for development/testing, this makes it easy to change codes and see them instantly
    final defaultsSet = currentDefaults.toSet();
    final currentSet = _currentDTCs.toSet();
    
    // If defaults differ from current, sync to match defaults exactly
    // This way changes to the list (add/remove codes) are immediately visible
    if (defaultsSet != currentSet) {
      _currentDTCs = List<String>.from(currentDefaults);
    }
    
    // Return no codes if empty (just like a real ECU)
    if (_currentDTCs.isEmpty) {
      return '43 00\r>\r'; // No codes
    }
    
    // Convert DTCs to hex format (OBD2 protocol)
    // Format: 43 [count] [DTC1 byte1] [DTC1 byte2] [DTC2 byte1] [DTC2 byte2] ...
    final count = _currentDTCs.length;
    final hexBytes = <String>['43', count.toRadixString(16).padLeft(2, '0').toUpperCase()];
    
    for (final dtc in _currentDTCs) {
      final bytes = _dtcToHex(dtc);
      hexBytes.addAll(bytes);
    }
    
    // Pad to even number of bytes (each DTC is 2 bytes)
    if (hexBytes.length % 2 != 0) {
      hexBytes.add('00');
    }
    
    return '${hexBytes.join(' ')}\r>\r';
  }
  
  /// Handle Mode 04: Clear DTCs
  /// 
  /// This simulates clearing DTCs from the vehicle's ECU.
  /// In a real vehicle, this command clears all stored codes in the ECU.
  String _handleMode04() {
    _currentDTCs.clear();
    _codesCleared = true;
    return '44\r>\r'; // Success response (OBD2 protocol)
  }
  
  /// Handle Mode 07: Show pending DTCs
  String _handleMode07() {
    // For mock, return empty (no pending codes)
    return '47 00\r>\r';
  }
  
  /// Handle Mode 09: Vehicle information
  String _handleMode09(String command) {
    if (command.length < 5) {
      return 'NO DATA\r';
    }
    
    final pid = command.substring(3, 5);
    
    switch (pid) {
      case '02': // VIN
        // VIN: 5N1AT2MK4FC824170 (17 characters)
        // Response: 49 02 01 [VIN bytes]
        final vin = '5N1AT2MK4FC824170';
        final vinBytes = vin.codeUnits.map((c) => c.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ');
        return '49 02 01 $vinBytes\r>\r';
      
      case '04': // Calibration ID
        return '49 04 01 45 43 4D 2D 35 34 30 39\r>\r'; // Example: ECM-5409
      
      case '0A': // Odometer (miles) - Custom PID for mileage reading
        // Response: 49 0A [mileage as 4-byte hex, high byte first]
        // Convert mileage to 4-byte hex (big-endian)
        final mileageInt = _mileage.toInt();
        final byte1 = (mileageInt >> 24) & 0xFF;
        final byte2 = (mileageInt >> 16) & 0xFF;
        final byte3 = (mileageInt >> 8) & 0xFF;
        final byte4 = mileageInt & 0xFF;
        return '49 0A ${byte1.toRadixString(16).padLeft(2, '0').toUpperCase()} ${byte2.toRadixString(16).padLeft(2, '0').toUpperCase()} ${byte3.toRadixString(16).padLeft(2, '0').toUpperCase()} ${byte4.toRadixString(16).padLeft(2, '0').toUpperCase()}\r>\r';
      
      default:
        return 'NO DATA\r';
    }
  }
  
  /// Convert DTC code (e.g., "P0133") to hex bytes
  List<String> _dtcToHex(String dtc) {
    // DTC format: P0133
    // First char: P=0, C=1, B=2, U=3
    // Next 4 digits: hex value
    
    final system = dtc[0];
    final codeStr = dtc.substring(1);
    
    int systemValue = 0;
    switch (system) {
      case 'P':
        systemValue = 0;
        break;
      case 'C':
        systemValue = 1;
        break;
      case 'B':
        systemValue = 2;
        break;
      case 'U':
        systemValue = 3;
        break;
    }
    
    final codeValue = int.parse(codeStr, radix: 16);
    
    // First byte: system (2 bits) + high 6 bits of code
    final byte1 = (systemValue << 6) | ((codeValue >> 8) & 0x3F);
    // Second byte: low 8 bits of code
    final byte2 = codeValue & 0xFF;
    
    return [
      byte1.toRadixString(16).padLeft(2, '0').toUpperCase(),
      byte2.toRadixString(16).padLeft(2, '0').toUpperCase(),
    ];
  }
  
  /// Update simulated values (called before reading)
  void _updateSimulatedValues() {
    // Update speed (gradual changes)
    if (_random.nextDouble() > 0.7) {
      if (_speed < 60) {
        _speed += _random.nextDouble() * 5;
      } else if (_speed > 0) {
        _speed -= _random.nextDouble() * 3;
      }
      _speed = _speed.clamp(0, 120);
    }
    
    // Update RPM based on speed
    if (_speed == 0) {
      _rpm = 700 + _random.nextDouble() * 200; // Idle
    } else {
      _rpm = 1500 + (_speed * 50) + _random.nextDouble() * 500;
      _rpm = _rpm.clamp(800, 6000);
    }
    
    // Update coolant temp
    _coolantTemp = 85 + _random.nextDouble() * 15;
    _coolantTemp = _coolantTemp.clamp(70, 110);
    
    // Update throttle
    if (_speed == 0) {
      _throttlePosition = 0 + _random.nextDouble() * 5;
    } else {
      _throttlePosition = (_speed / 120) * 80 + _random.nextDouble() * 10;
    }
    _throttlePosition = _throttlePosition.clamp(0, 100);
    
    // Update intake air temp
    _intakeAirTemp = 20 + (_coolantTemp - 85) * 0.3 + _random.nextDouble() * 5;
    _intakeAirTemp = _intakeAirTemp.clamp(10, 50);
    
    // Slowly decrease fuel
    if (_random.nextDouble() > 0.95) {
      _fuelLevel -= 0.1;
      _fuelLevel = _fuelLevel.clamp(0, 100);
    }
  }
  
  /// Initialize connection (sends AT commands)
  Future<bool> initialize() async {
    try {
      await sendCommand('ATZ\r');
      await Future.delayed(const Duration(milliseconds: 100));
      await sendCommand('ATE0\r');
      await sendCommand('ATL0\r');
      await sendCommand('ATH0\r');
      await sendCommand('ATSP0\r');
      _initialized = true;
      return true;
    } catch (e) {
      return false;
    }
  }
  
  void dispose() {
    stopStreaming();
  }
  
  void stopStreaming() {
    _isStreaming = false;
  }
}


