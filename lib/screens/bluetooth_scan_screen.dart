import 'package:flutter/material.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:bluetooth_classic/models/device.dart';
import 'package:provider/provider.dart';
import 'package:cai_app/core/services/bluetooth_service.dart';
import 'package:cai_app/core/services/obd_service.dart';
import 'package:cai_app/core/services/car_service.dart';
import 'package:cai_app/core/services/vin_lookup_service.dart';
import 'package:cai_app/core/services/settings_service.dart';

/// Screen for scanning and connecting to Bluetooth OBD-II adapters
/// Supports both Classic Bluetooth (SPP) and BLE devices
class BluetoothScanScreen extends StatefulWidget {
  const BluetoothScanScreen({super.key});

  @override
  State<BluetoothScanScreen> createState() => _BluetoothScanScreenState();
}

class _BluetoothScanScreenState extends State<BluetoothScanScreen> {
  final BluetoothService _bluetoothService = BluetoothService();
  final OBDService _obdService = OBDService();
  
  bool _isScanning = false;
  bool _isBluetoothEnabled = false;
  bool _isConnecting = false;
  String? _connectionError;

  @override
  void initState() {
    super.initState();
    _checkBluetoothStatus();
  }

  /// Check if Bluetooth is enabled
  Future<void> _checkBluetoothStatus() async {
    try {
      final enabled = await _bluetoothService.isBluetoothEnabled();
      setState(() {
        _isBluetoothEnabled = enabled;
      });
    } catch (e) {
      setState(() {
        _isBluetoothEnabled = false;
      });
    }
  }

  /// Start scanning for devices
  Future<void> _startScan() async {
    if (!_isBluetoothEnabled) {
      // Request permissions and enable Bluetooth
      final enabled = await _bluetoothService.requestPermissions();
      if (!enabled) {
        _showError('Please enable Bluetooth to scan for devices');
        return;
      }
      await _checkBluetoothStatus();
      if (!_isBluetoothEnabled) return;
    }

    setState(() {
      _isScanning = true;
      _connectionError = null;
    });

    try {
      await _bluetoothService.initialize();
      await _bluetoothService.startScan(timeout: const Duration(seconds: 10));
      
      // Refresh UI periodically during scan
      for (int i = 0; i < 10; i++) {
        await Future.delayed(const Duration(seconds: 1));
        if (mounted) {
          setState(() {}); // Refresh device list
        }
      }
      
      if (mounted) {
        setState(() {
          _isScanning = false;
        });
      }
    } catch (e) {
      setState(() {
        _isScanning = false;
        _connectionError = 'Failed to start scan: $e';
      });
    }
  }

  /// Stop scanning
  void _stopScan() async {
    try {
      await _bluetoothService.stopScan();
      setState(() {
        _isScanning = false;
      });
    } catch (e) {
      setState(() {
        _isScanning = false;
      });
    }
  }

  /// Connect to a device then auto-sync VIN, mileage and fuel
  Future<void> _connectToDevice(dynamic device) async {
    setState(() {
      _isConnecting = true;
      _connectionError = null;
    });

    try {
      await _obdService.connectToDevice(device);

      if (!mounted) return;

      final carService = Provider.of<CarService>(context, listen: false);
      if (carService.selectedCar != null) {
        carService.setObdLinkedCarId(carService.selectedCar!.id);
      }

      // Auto-sync VIN, mileage and fuel in background with progress dialog
      await _syncVehicleData(carService);

      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      setState(() {
        _isConnecting = false;
        _connectionError = 'Failed to connect: $e';
      });
      _showError('Connection failed: $e');
    }
  }

  /// Read VIN, mileage and fuel from the OBD adapter and update the selected car.
  Future<void> _syncVehicleData(CarService carService) async {
    final car = carService.selectedCar;
    if (car == null) return;

    // Show progress dialog
    if (mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const _SyncDialog(),
      );
    }

    String? newVin;
    String? newMake;
    String? newModel;
    int? newYear;
    double? newMileage;
    double? newFuel;

    try {
      // 1. Read VIN
      final vin = await _obdService.readVIN();
      if (vin.isNotEmpty && vin != 'UNKNOWN_VIN') {
        newVin = vin;
        // Decode VIN via NHTSA API
        final info = await VINLookupService().lookupVIN(vin);
        if (info != null) {
          newMake = info['make'];
          newModel = info['model'];
          final yearStr = info['year'];
          if (yearStr != null && yearStr != 'Unknown') {
            newYear = int.tryParse(yearStr);
          }
        }
      } else if (vin.isEmpty && mounted) {
        final reason = _vinErrorMessage(_obdService.lastVinReadError);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('VIN not read: $reason'),
            duration: const Duration(seconds: 6),
            backgroundColor: Colors.orange,
          ),
        );
      }
    } catch (_) {}

    try {
      // 2. Read mileage
      final mileage = await _obdService.readMileage();
      if (mileage > 0) newMileage = mileage;
    } catch (_) {}

    try {
      // 3. Read fuel level from live data
      final liveData = await _obdService.getAllLiveData();
      final fuel = liveData['fuelLevel'];
      if (fuel != null && fuel is num && fuel > 0) {
        newFuel = fuel.toDouble();
      }
    } catch (_) {}

    // Dismiss progress dialog
    if (mounted) Navigator.of(context, rootNavigator: true).pop();

    // Apply updates to CarService
    if (newVin != null || newMake != null || newModel != null || newYear != null) {
      await carService.updateCarVehicleInfo(
        car.id,
        vin: newVin ?? car.vin,
        make: newMake ?? car.make,
        model: newModel ?? car.model,
        year: newYear ?? car.year,
      );
    }
    if (newMileage != null) {
      await carService.updateCarMileage(car.id, newMileage, fromObd: true);
    } else {
      final firstTimeFallback = await carService.triggerManualMileageFallback(car.id);
      if (firstTimeFallback && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('OBD mileage unavailable. Please set mileage manually in Service.'),
            duration: Duration(seconds: 5),
          ),
        );
      }
    }
    if (newFuel != null) {
      await carService.updateCarFuelLevel(car.id, newFuel);
    }

    // Show what was synced
    if (mounted) {
      final synced = <String>[];
      if (newVin != null) synced.add('VIN');
      if (newMake != null) synced.add('$newMake ${newModel ?? ''} ${newYear ?? ''}'.trim());
      if (newMileage != null) {
        final s = context.read<SettingsService>().settings;
        synced.add('${s.convertDistance(newMileage).toStringAsFixed(0)} ${s.distanceUnit}');
      }
      if (newFuel != null) synced.add('Fuel ${newFuel.toStringAsFixed(0)}%');

      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(synced.isEmpty
            ? 'Connected — no data read yet'
            : 'Synced: ${synced.join(' · ')}'),
        backgroundColor: Colors.green,
        duration: const Duration(seconds: 4),
      ));
    }
  }

  /// Disconnect from current device
  Future<void> _disconnect() async {
    try {
      await _obdService.disconnect();
      if (mounted) {
        Provider.of<CarService>(context, listen: false).clearObdLinkedCarId();
      }
      setState(() {});
    } catch (e) {
      _showError('Failed to disconnect: $e');
    }
  }

  /// Get device name (handles both Classic and BLE)
  String _getDeviceName(dynamic device) {
    if (device is Device) {
      return device.name ?? 'Unknown Device';
    } else if (device is fbp.BluetoothDevice) {
      return device.platformName.isNotEmpty ? device.platformName : 'Unknown Device';
    }
    return 'Unknown Device';
  }
  
  /// Get device address/ID (handles both Classic and BLE)
  String _getDeviceAddress(dynamic device) {
    if (device is Device) {
      return '${device.address} (Classic BT)';
    } else if (device is fbp.BluetoothDevice) {
      return '${device.remoteId} (BLE)';
    }
    return 'Unknown';
  }
  
  /// Check if device is Classic Bluetooth
  bool _isClassicDevice(dynamic device) {
    return device is Device;
  }

  /// Show error message
  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.red,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connect OBD-II Adapter'),
        actions: [
          if (_isScanning)
            IconButton(
              icon: const Icon(Icons.stop),
              onPressed: _stopScan,
              tooltip: 'Stop Scanning',
            ),
        ],
      ),
      body: Column(
        children: [
          // Connection status card
          _buildStatusCard(),
          
          // Bluetooth enabled check
          if (!_isBluetoothEnabled)
            _buildBluetoothDisabledCard(),
          
          // Info card about device types
          _buildInfoCard(),
          
          // Scan button
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: _isScanning ? null : _startScan,
                  icon: Icon(_isScanning ? Icons.search : Icons.bluetooth_searching),
                  label: Text(_isScanning ? 'Scanning...' : 'Scan for Devices'),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  ),
                ),
              ],
            ),
          ),
          
          // Device list
          Expanded(
            child: _buildDeviceList(),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard() {
    return Card(
      margin: const EdgeInsets.all(16.0),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          children: [
            Icon(
              _bluetoothService.isConnected
                  ? Icons.bluetooth_connected
                  : Icons.bluetooth_disabled,
              color: _bluetoothService.isConnected ? Colors.green : Colors.grey,
              size: 32,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _bluetoothService.isConnected
                        ? 'Connected'
                        : 'Not Connected',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (_bluetoothService.isConnected)
                    Text(
                      _bluetoothService.connectedDeviceName ?? 'Unknown Device',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (_bluetoothService.isConnected && _bluetoothService.connectionType != null)
                    Text(
                      _bluetoothService.connectionType == BluetoothConnectionType.classic 
                          ? 'Classic Bluetooth (SPP)'
                          : 'Bluetooth Low Energy',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Colors.green,
                      ),
                    ),
                ],
              ),
            ),
            if (_bluetoothService.isConnected)
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: _disconnect,
                tooltip: 'Disconnect',
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBluetoothDisabledCard() {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16.0),
      color: Colors.orange.withValues(alpha: 0.1),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          children: [
            const Icon(Icons.bluetooth_disabled, color: Colors.orange),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Bluetooth is disabled',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(
                    'Please enable Bluetooth to scan for devices',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: _checkBluetoothStatus,
              child: const Text('Check'),
            ),
          ],
        ),
      ),
    );
  }
  
  Widget _buildInfoCard() {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      color: Colors.blue.withValues(alpha: 0.1),
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Row(
          children: [
            const Icon(Icons.info_outline, color: Colors.blue, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Most ELM327 adapters use Classic Bluetooth. Make sure your adapter is paired in Settings first.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeviceList() {
    if (_isConnecting) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Connecting to adapter...'),
            SizedBox(height: 8),
            Text(
              'Initializing ELM327...',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      );
    }

    if (_connectionError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, size: 48, color: Colors.red),
              const SizedBox(height: 16),
              Text(
                _connectionError!,
                style: Theme.of(context).textTheme.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    _connectionError = null;
                  });
                },
                child: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }

    final devices = _bluetoothService.discoveredDevices;

    if (devices.isEmpty && !_isScanning) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.bluetooth_searching,
              size: 64,
              color: Colors.grey[400],
            ),
            const SizedBox(height: 16),
            Text(
              'No OBD-II devices found',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Colors.grey[400],
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              'Make sure your adapter is powered on and paired',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Colors.grey[600],
                  ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      );
    }

    if (devices.isEmpty && _isScanning) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Scanning for devices...'),
            SizedBox(height: 8),
            Text(
              'Looking for paired OBD-II adapters',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      itemCount: devices.length,
      itemBuilder: (context, index) {
        final device = devices[index];
        final deviceName = _getDeviceName(device);
        final deviceAddress = _getDeviceAddress(device);
        final isClassic = _isClassicDevice(device);
        
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
          child: ListTile(
            leading: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isClassic ? Icons.bluetooth : Icons.bluetooth_connected,
                  color: isClassic ? Colors.blue : Colors.cyan,
                ),
                Text(
                  isClassic ? 'SPP' : 'BLE',
                  style: const TextStyle(fontSize: 10),
                ),
              ],
            ),
            title: Text(deviceName),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  deviceAddress,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (isClassic)
                  const Text(
                    'Paired ✓',
                    style: TextStyle(color: Colors.green, fontSize: 11),
                  ),
              ],
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _connectToDevice(device),
          ),
        );
      },
    );
  }

  String _vinErrorMessage(String? error) {
    if (error == null || error.isEmpty) return 'Unknown — adapter may not support VIN reading';
    if (error == 'NO DATA') return 'Vehicle did not respond (NO DATA) — ECU may not support VIN via OBD';
    if (error == 'Timeout') return 'Timed out — try reconnecting the adapter';
    if (error == 'Not connected') return 'Not connected to adapter';
    return 'Error: $error';
  }

  @override
  void dispose() {
    _stopScan();
    super.dispose();
  }
}

class _SyncDialog extends StatelessWidget {
  const _SyncDialog();

  @override
  Widget build(BuildContext context) {
    return const AlertDialog(
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('Reading vehicle data...'),
          SizedBox(height: 4),
          Text(
            'Reading VIN, mileage and fuel level',
            style: TextStyle(fontSize: 12, color: Colors.grey),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
