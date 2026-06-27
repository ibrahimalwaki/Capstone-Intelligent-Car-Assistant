import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:provider/provider.dart';
import 'package:cai_app/core/services/obd_service.dart';
import 'package:cai_app/core/services/bluetooth_service.dart';
import 'package:cai_app/core/services/settings_service.dart';
import 'package:cai_app/core/services/car_service.dart';
import 'package:cai_app/screens/bluetooth_scan_screen.dart';
import 'dart:async';

class OBDLiveDataScreen extends StatefulWidget {
  const OBDLiveDataScreen({super.key});

  @override
  State<OBDLiveDataScreen> createState() => _OBDLiveDataScreenState();
}

class _OBDLiveDataScreenState extends State<OBDLiveDataScreen> with SingleTickerProviderStateMixin {
  final OBDService _obdService = OBDService();
  final BluetoothService _bluetoothService = BluetoothService();
  
  // Ticker for forcing UI refresh
  Ticker? _ticker;
  
  // Live data state - these hold the LAST GOOD values
  double _rpm = 0;
  double _speed = 0;
  double _coolantTemp = 0;
  double _throttlePosition = 0;
  double _fuelLevel = 0;
  double _intakeAirTemp = 0;
  double _oilLife = -1;
  String _batteryStatus = 'N/A';
  Map<String, double> _tirePressure = {};
  
  bool _isReading = false;
  int _updateCount = 0;
  DateTime _lastUpdate = DateTime.now();
  bool _isRunning = true;
  String? _lastCarId;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      if (mounted) setState(() {});
    });
    _ticker?.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final car =
          Provider.of<CarService>(context, listen: false).selectedCar;
      // Keep in sync with provider (including null) so _readData's guard cannot
      // stick mismatched after async car load — especially noticeable on phones.
      _lastCarId = car?.id;
      if (car != null) {
        _obdService.applyVehicleMakeHint(car.make);
      }
    });
    _startReading();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final car = Provider.of<CarService>(context).selectedCar;
    final carId = car?.id;
    if (carId != _lastCarId) {
      _lastCarId = carId;
      _obdService.applyVehicleMakeHint(car?.make);
      setState(() {
        _rpm = 0;
        _speed = 0;
        _coolantTemp = 0;
        _throttlePosition = 0;
        _fuelLevel = 0;
        _intakeAirTemp = 0;
        _oilLife = -1;
        _batteryStatus = 'N/A';
        _tirePressure = {};
      });
    }
  }

  void _startReading() async {
    while (_isRunning && mounted) {
      await _readData();
      // Small pause between read cycles
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }
  
  Future<void> _readData() async {
    if (_isReading || !mounted) return;
    // Per-vehicle guard only matters for real Bluetooth; simulation has no bus state.
    if (!_obdService.useMock) {
      final currentCarId =
          Provider.of<CarService>(context, listen: false).selectedCar?.id;
      if (currentCarId != _lastCarId) return;
    }
    _isReading = true;
    
    try {
      // Read RPM - only update if we get valid response (>= 0, since -1 means failed)
      final rpm = await _obdService.readRPM();
      if (rpm >= 0) { // Valid read (including 0 for engine off)
        _rpm = rpm;
        _lastUpdate = DateTime.now();
      }
      _updateCount++;
      
      if (!mounted) return;
      
      // Read Speed - only update if valid (>= 0)
      final speed = await _obdService.readSpeed();
      if (speed >= 0) { // Valid read (including 0 for stopped)
        _speed = speed;
        _lastUpdate = DateTime.now();
      }
      
      // Read other data less frequently
      if (_updateCount % 4 == 0) {
        final coolant = await _obdService.readCoolantTemp();
        if (coolant > -100) _coolantTemp = coolant; // -999 means failed
        
        final throttle = await _obdService.readThrottlePosition();
        if (throttle >= 0) _throttlePosition = throttle; // -1 means failed
      }
      
      if (_updateCount % 4 == 2) {
        final fuel = await _obdService.readFuelLevel();
        if (fuel >= 0) _fuelLevel = fuel; // -1 means failed
        
        final intake = await _obdService.readIntakeAirTemp();
        if (intake > -100) _intakeAirTemp = intake; // -999 means failed
      }
      
      // Read slow data very occasionally
      if (_updateCount % 20 == 0) {
        final oil = await _obdService.readOilLife();
        if (oil >= 0) _oilLife = oil;
        
        final battery = await _obdService.readBatteryStatus();
        if (battery.isNotEmpty && battery != 'Unknown') _batteryStatus = battery;
      }
      
    } catch (e) {
      // Ignore errors, keep last good values
    } finally {
      _isReading = false;
    }
  }

  Future<void> _openBluetoothScan() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (context) => const BluetoothScanScreen()),
    );
    
    if (result == true && mounted) {
      setState(() {
        _obdService.useMock = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connected to OBD adapter!')),
      );
    }
  }

  @override
  void dispose() {
    _isRunning = false;
    _ticker?.dispose();
    _obdService.stopStreaming();
    super.dispose();
  }

  Widget _buildDataCard(BuildContext context, String title, String value, IconData icon, {Color? color}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 24, color: color ?? Theme.of(context).colorScheme.primary),
            const SizedBox(height: 4),
            Text(
              title,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatTirePressure(Map<String, double> pressure) {
    if (pressure.isEmpty || pressure.values.any((p) => p < 0)) return 'N/A';
    
    final frontLeft = pressure['frontLeft'] ?? 0.0;
    final frontRight = pressure['frontRight'] ?? 0.0;
    final rearLeft = pressure['rearLeft'] ?? 0.0;
    final rearRight = pressure['rearRight'] ?? 0.0;
    
    return 'FL: ${frontLeft.toStringAsFixed(0)} | FR: ${frontRight.toStringAsFixed(0)}\n'
           'RL: ${rearLeft.toStringAsFixed(0)} | RR: ${rearRight.toStringAsFixed(0)} PSI';
  }

  @override
  Widget build(BuildContext context) {
    final secondsSinceUpdate = DateTime.now().difference(_lastUpdate).inSeconds;
    
    return Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Mode and status indicator
            Card(
              color: _obdService.useMock 
                  ? Colors.blue.withOpacity(0.1) 
                  : (_bluetoothService.isConnected ? Colors.green.withOpacity(0.1) : Colors.orange.withOpacity(0.1)),
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Row(
                  children: [
                    Icon(
                      _obdService.useMock ? Icons.computer : Icons.bluetooth,
                      color: _obdService.useMock 
                          ? Colors.blue 
                          : (_bluetoothService.isConnected ? Colors.green : Colors.orange),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _obdService.useMock ? 'Simulation Mode' : 'Bluetooth Mode',
                            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            _obdService.useMock 
                                ? 'Using simulated data' 
                                : (_bluetoothService.isConnected 
                                    ? '${_bluetoothService.connectedDeviceName ?? "OBD"}'
                                    : 'Not connected'),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(_obdService.useMock ? Icons.bluetooth : Icons.computer),
                      onPressed: () {
                        if (!_obdService.useMock && !_bluetoothService.isConnected) {
                          _openBluetoothScan();
                        } else {
                          setState(() {
                            _obdService.useMock = !_obdService.useMock;
                          });
                        }
                      },
                      tooltip: _obdService.useMock ? 'Switch to Bluetooth' : 'Switch to Simulation',
                    ),
                    if (!_obdService.useMock && !_bluetoothService.isConnected)
                      IconButton(
                        icon: const Icon(Icons.bluetooth_searching),
                        onPressed: _openBluetoothScan,
                        tooltip: 'Connect',
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            // Live update indicator
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: secondsSinceUpdate < 5 ? Colors.green : (secondsSinceUpdate < 10 ? Colors.orange : Colors.red),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${secondsSinceUpdate}s ago | Reads: $_updateCount',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.grey,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Engine Data
            Text(
              'Engine',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 8),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              mainAxisSpacing: 10.0,
              crossAxisSpacing: 10.0,
              childAspectRatio: 1.3,
              children: [
                _buildDataCard(context, 'RPM', '${_rpm.toStringAsFixed(0)}', Icons.speed, color: Colors.orange),
                _buildDataCard(context, 'Throttle', '${_throttlePosition.toStringAsFixed(1)}%', Icons.trending_up, color: Colors.blue),
                _buildDataCard(context, 'Coolant', '${_coolantTemp.toStringAsFixed(1)}°C', Icons.thermostat, color: Colors.red),
                _buildDataCard(context, 'Intake Air', '${_intakeAirTemp.toStringAsFixed(1)}°C', Icons.ac_unit, color: Colors.cyan),
              ],
            ),
            const SizedBox(height: 24),
            // Vehicle Data
            Text(
              'Vehicle',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              mainAxisSpacing: 10.0,
              crossAxisSpacing: 10.0,
              childAspectRatio: 1.3,
              children: [
                _buildDataCard(context, 'Speed', () { final s = context.watch<SettingsService>().settings; return '${s.convertDistanceFromKm(_speed).toStringAsFixed(0)} ${s.speedUnit}'; }(), Icons.directions_car, color: Colors.green),
                _buildDataCard(context, 'Fuel', '${_fuelLevel.toStringAsFixed(0)}%', Icons.local_gas_station, color: Colors.amber),
              ],
            ),
            const SizedBox(height: 24),
            // Maintenance Data
            Text(
              'Maintenance',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              mainAxisSpacing: 10.0,
              crossAxisSpacing: 10.0,
              childAspectRatio: 1.3,
              children: [
                _buildDataCard(context, 'Oil Life', _oilLife < 0 ? 'N/A' : '${_oilLife.toStringAsFixed(0)}%', Icons.oil_barrel, color: Colors.brown),
                _buildDataCard(context, 'Battery', _batteryStatus, Icons.battery_full, color: Colors.green),
              ],
            ),
            const SizedBox(height: 24),
            // Tire Pressure
            Text(
              'Tire Pressure',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                    Icon(Icons.tire_repair, size: 32, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(height: 8),
                    Text(
                      _formatTirePressure(_tirePressure),
                      style: Theme.of(context).textTheme.bodyLarge,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
