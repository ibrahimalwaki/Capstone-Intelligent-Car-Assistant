import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:cai_app/core/models/dtc.dart';
import 'package:cai_app/core/models/scan_snapshot.dart';
import 'package:cai_app/core/services/car_service.dart';
import 'package:cai_app/core/services/notification_service.dart';
import 'package:cai_app/core/services/obd_service.dart';
import 'package:cai_app/core/services/bluetooth_service.dart';
import 'package:cai_app/core/services/storage_service.dart';
import 'package:cai_app/core/services/ai_service.dart';
import 'package:cai_app/core/services/vin_lookup_service.dart';
import 'package:cai_app/data/repositories/dtc_repository.dart';
import 'package:cai_app/screens/obd_live_data_screen.dart';
import 'package:cai_app/screens/bluetooth_scan_screen.dart';

class OBDCodesScreen extends StatefulWidget {
  const OBDCodesScreen({super.key});

  @override
  State<OBDCodesScreen> createState() => _OBDCodesScreenState();
}

class _OBDCodesScreenState extends State<OBDCodesScreen> with AutomaticKeepAliveClientMixin {
  static const Duration _kObdWaitBudget = Duration(seconds: 5);
  static const Duration _kStuckGrace = Duration(seconds: 2);
  static const Duration _kHardObdTimeout = Duration(seconds: 15);
  static const Duration _kDescriptionsTimeout = Duration(seconds: 12);

  final OBDService _obdService = OBDService();
  final BluetoothService _bluetoothService = BluetoothService();
  final DTCRepository _dtcRepository = DTCRepository();
  final StorageService _storage = StorageService();
  final AiService _aiService = AiService();
  final VINLookupService _vinLookupService = VINLookupService();

  List<String> _codes = [];
  List<String> _storedCodes = [];
  List<String> _pendingCodes = [];
  List<String> _permanentCodes = [];
  Map<String, List<String>> _sourcesByCode = {};
  Map<String, String> _codeDescriptions = {};
  String? _lastFreezeFrameRaw;
  String? _lastScanVin;
  bool _isLoading = false;
  bool _hasScanned = false;
  bool _codesCleared = false;
  String? _error;
  String? _lastCarId;

  double _scanProgress = 0;
  bool _scanIndeterminate = false;
  String? _scanDetailLine;
  Timer? _scanTimer;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _scanTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final carId = Provider.of<CarService>(context).selectedCar?.id;
    if (carId != _lastCarId) {
      _lastCarId = carId;
      setState(() {
        _codes = [];
        _storedCodes = [];
        _pendingCodes = [];
        _permanentCodes = [];
        _sourcesByCode = {};
        _codeDescriptions = {};
        _lastFreezeFrameRaw = null;
        _lastScanVin = null;
        _hasScanned = false;
        _codesCleared = false;
        _error = null;
      });
    }
  }

  Future<void> _scanCodes() async {
    _scanTimer?.cancel();
    _scanTimer = null;

    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _hasScanned = true;
      _codesCleared = false;
      _error = null;
      _scanProgress = 0.05;
      _scanIndeterminate = false;
      _scanDetailLine = 'Preparing…';
    });

    var obdPhaseComplete = false;

    try {
      if (!_obdService.useMock && !_bluetoothService.isConnected) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _error = 'Connect to an OBD adapter first (tap the Bluetooth icon).';
            _scanProgress = 0;
            _scanDetailLine = null;
          });
        }
        return;
      }

      if (!mounted) return;
      setState(() {
        _scanProgress = 0.10;
        _scanDetailLine = 'Stored codes (03)…';
      });

      final sw = Stopwatch()..start();
      _scanTimer = Timer.periodic(const Duration(milliseconds: 150), (_) {
        if (!mounted || obdPhaseComplete) return;
        final e = sw.elapsed;
        if (e > _kObdWaitBudget + _kStuckGrace) {
          setState(() {
            _scanIndeterminate = true;
            _scanDetailLine = 'Taking longer than expected — check connection';
          });
        } else {
          final ratio =
              (e.inMilliseconds / _kObdWaitBudget.inMilliseconds).clamp(0.0, 0.99);
          final p = (0.10 + 0.75 * ratio).clamp(0.10, 0.84);
          final phase = ratio < 0.25
              ? 'Stored codes (03)…'
              : ratio < 0.50
                  ? 'Pending codes (07)…'
                  : ratio < 0.75
                      ? 'Permanent codes (0A)…'
                      : 'Freeze frame (02) + VIN recheck…';
          setState(() {
            _scanIndeterminate = false;
            _scanProgress = p;
            _scanDetailLine = phase;
          });
        }
      });

      late Map<String, dynamic> result;
      try {
        result = (await _obdService
                .readFullDiagnosticScan()
                .timeout(_kHardObdTimeout))
            ;
      } finally {
        obdPhaseComplete = true;
        _scanTimer?.cancel();
        _scanTimer = null;
      }

      if (!mounted) return;

      final carService = context.read<CarService>();
      final codes = List<String>.from(result['codes'] ?? []);
      final storedCodes = List<String>.from(result['storedCodes'] ?? []);
      final pendingCodes = List<String>.from(result['pendingCodes'] ?? []);
      final permanentCodes = List<String>.from(result['permanentCodes'] ?? []);
      final sourceMapRaw = (result['sourcesByCode'] as Map?) ?? const {};
      final sourcesByCode = <String, List<String>>{};
      sourceMapRaw.forEach((key, value) {
        sourcesByCode[key.toString()] =
            List<String>.from((value as List?) ?? const []);
      });
      final success = result['success'] as bool? ?? true;
      final errorMessage = result['error'] as String?;
      final freezeFrameRaw = result['freezeFrameRaw'] as String?;
      final scanVin = result['vin'] as String?;
      final scanMileage = (result['mileage'] as num?)?.toDouble();

      if (scanVin != null && scanVin.isNotEmpty) {
        await _syncVinToLinkedCar(scanVin);
      }
      final hasValidScanMileage =
          scanMileage != null && scanMileage > 0 && scanMileage <= 2000000;
      if (hasValidScanMileage) {
        await _syncMileageToLinkedCar(scanMileage);
      } else {
        final selectedCar = carService.selectedCar;
        final targetCarId = carService.obdLinkedCarId ?? selectedCar?.id;
        if (targetCarId != null) {
          final firstTimeFallback =
              await carService.triggerManualMileageFallback(targetCarId);
          if (firstTimeFallback && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'OBD mileage unavailable. Please set mileage manually in Service.',
                ),
                duration: Duration(seconds: 5),
              ),
            );
          }
        }
      }

      setState(() {
        _scanIndeterminate = false;
        _scanProgress = 0.92;
        _scanDetailLine = 'Loading code descriptions…';
      });

      final descriptions = await _dtcRepository
          .getDescriptions(codes)
          .timeout(_kDescriptionsTimeout);

      if (!mounted) return;
      setState(() {
        _scanProgress = success ? 0.97 : 0.95;
        _scanDetailLine = 'Saving scan…';
      });

      final car = context.read<CarService>().selectedCar;
      if (car != null) {
        final snapshot = ScanSnapshot(
          id: 'scan_${DateTime.now().millisecondsSinceEpoch}',
          vehicleId: car.id,
          timestamp: DateTime.now(),
          diagnosticCodes: codes
              .map(
                (code) => DTC(
                  code: code,
                  description: descriptions[code] ?? '',
                  status: DTCStatus.active,
                  type: DTCTypeExtension.fromCode(code),
                  firstDetected: DateTime.now(),
                  lastDetected: DateTime.now(),
                ),
              )
              .toList(),
          liveData: const {},
        );
        await _storage.saveScan(snapshot);
      }

      if (codes.isNotEmpty && mounted) {
        final carService = context.read<CarService>();
        final notifService = context.read<NotificationService>();
        final c = carService.selectedCar;
        final label = c != null ? '${c.make} ${c.model}' : 'Vehicle';
        notifService.onDtcScanResult(label, codes);
      }

      if (!mounted) return;
      setState(() {
        _codes = codes;
        _storedCodes = storedCodes;
        _pendingCodes = pendingCodes;
        _permanentCodes = permanentCodes;
        _sourcesByCode = sourcesByCode;
        _codeDescriptions = descriptions;
        _lastFreezeFrameRaw = freezeFrameRaw;
        _lastScanVin = scanVin;
        _isLoading = false;
        _error = success ? null : (errorMessage ?? 'Scan failed');
        _scanProgress = success ? 1.0 : 0.95;
        _scanDetailLine = null;
        _scanIndeterminate = false;
      });
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error =
              'Scan timed out. Check the adapter and vehicle, then try again.';
          _scanIndeterminate = false;
          _scanDetailLine = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Scan timed out. Check the adapter and vehicle, then try again.',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error = 'Error scanning codes: $e';
          _scanIndeterminate = false;
          _scanDetailLine = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error scanning codes: $e')),
        );
      }
    } finally {
      obdPhaseComplete = true;
      _scanTimer?.cancel();
      _scanTimer = null;
    }
  }

  Future<void> _clearCodes() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Diagnostic Codes'),
        content: const Text('Are you sure you want to clear all diagnostic trouble codes?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      try {
        final success = await _obdService.clearCodes();
        if (mounted) {
          if (success) {
            setState(() {
              _codes = [];
              _storedCodes = [];
              _pendingCodes = [];
              _permanentCodes = [];
              _sourcesByCode = {};
              _codesCleared = true;
              _lastFreezeFrameRaw = null;
              _lastScanVin = null;
              _hasScanned = false; // Reset scan state so codes won't show until scanned again
            });
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Diagnostic codes cleared successfully')),
            );
          } else {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Failed to clear codes')),
            );
          }
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error: $e')),
          );
        }
      }
    }
  }

  /// Navigate to Bluetooth scan screen
  Future<void> _navigateToBluetoothScan() async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (context) => const BluetoothScanScreen()),
    );
    
    if (result == true && mounted) {
      // Connection successful, switch to real Bluetooth mode
      _obdService.useMock = false;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Connected! Switched to Bluetooth mode.')),
      );
    }
  }

  /// Toggle between mock and real Bluetooth mode
  void _toggleMode() {
    setState(() {
      _obdService.useMock = !_obdService.useMock;
      _hasScanned = false;
      _codes = [];
      _storedCodes = [];
      _pendingCodes = [];
      _permanentCodes = [];
      _sourcesByCode = {};
      _codeDescriptions = {};
      _lastFreezeFrameRaw = null;
      _lastScanVin = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(_obdService.useMock 
            ? 'Switched to Simulation Mode' 
            : 'Switched to Bluetooth Mode'),
      ),
    );
  }

  String _getCodeDescription(String code) {
    // First try to get from repository
    if (_codeDescriptions.containsKey(code)) {
      return _codeDescriptions[code]!;
    }
    
    // Fallback to common codes if repository hasn't loaded yet
    final fallbackDescriptions = {
      'P0133': 'O2 Sensor Circuit Slow Response (Bank 1 Sensor 1)',
      'P0420': 'Catalyst System Efficiency Below Threshold (Bank 1)',
      'P0300': 'Random/Multiple Cylinder Misfire Detected',
      'P0301': 'Cylinder 1 Misfire Detected',
      'P0171': 'System Too Lean (Bank 1)',
      'P0172': 'System Too Rich (Bank 1)',
      'P0401': 'Exhaust Gas Recirculation Flow Insufficient',
      'P0442': 'Evaporative Emission Control System Leak Detected (Small Leak)',
    };
    return fallbackDescriptions[code] ?? 'No description available';
  }

  Future<void> _syncVinToLinkedCar(String vin) async {
    final carService = context.read<CarService>();
    final selectedCar = carService.selectedCar;
    final targetCarId = carService.obdLinkedCarId ?? selectedCar?.id;
    if (targetCarId == null) return;

    String? make;
    String? model;
    int? year;
    try {
      final info = await _vinLookupService.lookupVIN(vin);
      if (info != null) {
        final m = (info['make'] ?? '').toString();
        final md = (info['model'] ?? '').toString();
        final y = int.tryParse((info['year'] ?? '').toString());
        make = (m.isNotEmpty && m != 'Unknown') ? m : null;
        model = (md.isNotEmpty && md != 'Unknown') ? md : null;
        year = y;
      }
    } catch (_) {}

    await carService.updateCarVehicleInfo(
      targetCarId,
      vin: vin,
      make: make,
      model: model,
      year: year,
    );
  }

  Future<void> _syncMileageToLinkedCar(double mileage) async {
    final carService = context.read<CarService>();
    final selectedCar = carService.selectedCar;
    final targetCarId = carService.obdLinkedCarId ?? selectedCar?.id;
    if (targetCarId == null) return;
    await carService.updateCarMileage(targetCarId, mileage, fromObd: true);
  }

  Color _getCodeColor(String code) {
    // P0xxx = Powertrain, P1xxx = Powertrain (manufacturer), 
    // P2xxx = Powertrain, P3xxx = Powertrain
    // C0xxx = Chassis, B0xxx = Body, U0xxx = Network
    if (code.startsWith('P0') || code.startsWith('P1') || 
        code.startsWith('P2') || code.startsWith('P3')) {
      return Colors.orange;
    } else if (code.startsWith('C')) {
      return Colors.blue;
    } else if (code.startsWith('B')) {
      return Colors.purple;
    } else if (code.startsWith('U')) {
      return Colors.red;
    }
    return Colors.grey;
  }

  String _ts(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  Future<void> _showObdLogsViewer() async {
    final events = _obdService.recentObdDebugEvents;
    final lines = events
        .map((e) => '[${_ts(e.timestamp)}] ${e.category} | ${e.message}')
        .toList();
    final text = lines.isEmpty ? 'No parser logs yet.' : lines.join('\n');

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.8,
          child: Column(
            children: [
              ListTile(
                title: const Text('OBD Parser Logs'),
                subtitle: Text('${events.length} entries'),
                trailing: Wrap(
                  spacing: 6,
                  children: [
                    IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: text));
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Logs copied')),
                          );
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        _obdService.clearObdDebugEvents();
                        Navigator.pop(ctx);
                      },
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    text,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showObdTrafficViewer() async {
    final traffic = _bluetoothService.recentTraffic;
    final lines = traffic
        .map((e) => '[${_ts(e.timestamp)}] ${e.direction} | ${e.payload}')
        .toList();
    final text = lines.isEmpty ? 'No traffic entries yet.' : lines.join('\n');

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.8,
          child: Column(
            children: [
              ListTile(
                title: const Text('OBD Traffic (TX/RX)'),
                subtitle: Text('${traffic.length} entries'),
                trailing: Wrap(
                  spacing: 6,
                  children: [
                    IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: text));
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Traffic copied')),
                          );
                        }
                      },
                    ),
                    IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () {
                        _bluetoothService.clearTraffic();
                        Navigator.pop(ctx);
                      },
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    text,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // Required for AutomaticKeepAliveClientMixin
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('OBD2'),
          bottom: TabBar(
            labelColor: Colors.white,
            unselectedLabelColor: Colors.grey[600],
            labelStyle: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
            unselectedLabelStyle: const TextStyle(
              fontWeight: FontWeight.normal,
              fontSize: 12,
            ),
            indicatorColor: Colors.white,
            tabs: const [
              Tab(icon: Icon(Icons.bug_report), text: 'Codes'),
              Tab(icon: Icon(Icons.speed), text: 'Live Data'),
              Tab(icon: Icon(Icons.history), text: 'History'),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.article_outlined),
              onPressed: _showObdLogsViewer,
              tooltip: 'Logs',
            ),
            IconButton(
              icon: const Icon(Icons.compare_arrows),
              onPressed: _showObdTrafficViewer,
              tooltip: 'Traffic',
            ),
            // Mode toggle button
            IconButton(
              icon: Icon(_obdService.useMock ? Icons.computer : Icons.bluetooth),
              onPressed: _toggleMode,
              tooltip: _obdService.useMock ? 'Using Simulation' : 'Using Bluetooth',
            ),
            // Bluetooth connect button (only show in Bluetooth mode)
            if (!_obdService.useMock)
              IconButton(
                icon: Icon(
                  _bluetoothService.isConnected 
                      ? Icons.bluetooth_connected 
                      : Icons.bluetooth_searching,
                  color: _bluetoothService.isConnected ? Colors.green : null,
                ),
                onPressed: _navigateToBluetoothScan,
                tooltip: 'Connect Adapter',
              ),
            if (_codes.isNotEmpty && _hasScanned)
              IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: _clearCodes,
                tooltip: 'Clear Codes',
              ),
          ],
        ),
        body: TabBarView(
          children: [
            _buildCodesTab(),
            const OBDLiveDataScreen(),
            _ScanHistoryTab(storage: _storage),
          ],
        ),
      ),
    );
  }

  Widget _buildScanProgressState() {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_scanIndeterminate)
              LinearProgressIndicator(
                backgroundColor: Colors.grey[800],
                color: scheme.primary,
              )
            else
              LinearProgressIndicator(
                value: _scanProgress.clamp(0.0, 1.0),
                backgroundColor: Colors.grey[800],
                color: scheme.primary,
              ),
            const SizedBox(height: 20),
            Text(
              'Scanning…',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (_scanDetailLine != null) ...[
              const SizedBox(height: 8),
              Text(
                _scanDetailLine!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: _scanIndeterminate
                          ? Colors.orangeAccent
                          : Colors.grey,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCodesTab() {
    return Column(
      children: [
        // Connection/Mode status banner
        _buildStatusBanner(),
        
        // Results
        Expanded(
          child: _isLoading
              ? _buildScanProgressState()
              : _error != null
                  ? _buildErrorState()
                  : !_hasScanned
                      ? _buildReadyToScanState()
                      : _codes.isEmpty
                          ? _buildNoCodesState()
                          : _buildCodesListState(),
        ),
        
        // Scan button at the bottom
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            children: [
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: _isLoading ? null : _scanCodes,
                  icon: _isLoading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.search),
                  label: Text(
                    _isLoading ? 'Scanning...' : 'Scan for Codes',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.grey[600],
                    disabledForegroundColor: Colors.grey[400],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Full scan runs Stored (03), Pending (07), Permanent (0A), Freeze Frame (02), then VIN recheck.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.grey,
                    ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatusBanner() {
    final isUsingMock = _obdService.useMock;
    final isBluetoothConnected = _bluetoothService.isConnected;
    
    Color bannerColor;
    IconData bannerIcon;
    String bannerText;
    
    if (isUsingMock) {
      bannerColor = Colors.blue;
      bannerIcon = Icons.computer;
      bannerText = 'Simulation Mode - Using mock OBD data';
    } else if (isBluetoothConnected) {
      bannerColor = Colors.green;
      bannerIcon = Icons.bluetooth_connected;
      bannerText = 'Connected to OBD adapter';
    } else {
      bannerColor = Colors.orange;
      bannerIcon = Icons.bluetooth_disabled;
      bannerText = 'Bluetooth Mode - Not connected';
    }
    
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12.0),
      color: bannerColor.withValues(alpha: 0.1),
      child: Row(
        children: [
          Icon(bannerIcon, color: bannerColor),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              bannerText,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: bannerColor,
              ),
            ),
          ),
          if (!isUsingMock && !isBluetoothConnected)
            TextButton(
              onPressed: _navigateToBluetoothScan,
              child: const Text('Connect'),
            ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline, size: 64, color: Colors.red),
          const SizedBox(height: 16),
          Text(
            _error!,
            style: Theme.of(context).textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: _scanCodes,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildReadyToScanState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.scanner,
            size: 64,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 16),
          Text(
            'Ready to Scan',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            'Press the Scan button to check for diagnostic codes',
            style: Theme.of(context).textTheme.bodyMedium,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildNoCodesState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.check_circle_outline,
            size: 64,
            color: Colors.green,
          ),
          const SizedBox(height: 16),
          Text(
            _codesCleared 
                ? 'All diagnostic codes cleared' 
                : 'No diagnostic trouble codes found',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            'Your vehicle is running normally',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }

  Widget _buildCodesListState() {
    return Column(
      children: [
        // Error codes counter
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: 16.0,
            vertical: 12.0,
          ),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.errorContainer,
            borderRadius: const BorderRadius.only(
              bottomLeft: Radius.circular(8),
              bottomRight: Radius.circular(8),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.error_outline,
                color: Theme.of(context).colorScheme.onErrorContainer,
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'Found ${_codes.length} error code${_codes.length == 1 ? '' : 's'}',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onErrorContainer,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Stored ${_storedCodes.length}  Pending ${_pendingCodes.length}  Permanent ${_permanentCodes.length}',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                ),
              ),
            ],
          ),
        ),
        if ((_lastFreezeFrameRaw?.trim().isNotEmpty ?? false))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Row(
              children: [
                const Icon(Icons.ac_unit, size: 14, color: Colors.grey),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Freeze frame data captured for this scan.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.grey,
                        ),
                  ),
                ),
              ],
            ),
          ),
        if ((_lastScanVin?.isNotEmpty ?? false))
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
            child: Row(
              children: [
                const Icon(Icons.directions_car, size: 14, color: Colors.grey),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'VIN refreshed: $_lastScanVin',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Colors.grey,
                        ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        // Codes list
        Expanded(
          child: ListView.builder(
            itemCount: _codes.length,
            itemBuilder: (context, index) {
              final code = _codes[index];
              return Card(
                margin: const EdgeInsets.symmetric(
                  horizontal: 8.0,
                  vertical: 4.0,
                ),
                child: ListTile(
                  leading: Icon(
                    Icons.error_outline,
                    color: _getCodeColor(code),
                  ),
                  title: Text(
                    code,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_getCodeDescription(code)),
                      const SizedBox(height: 4),
                      _buildSourceChips(_sourcesByCode[code] ?? const []),
                    ],
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _showCodeDetails(code),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _showCodeDetails(String code) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('DTC: $code'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Description: ${_getCodeDescription(code)}'),
            const SizedBox(height: 8),
            Text('Type: ${_getCodeType(code)}'),
            Text('Severity: ${_getCodeSeverity(code)}'),
            const SizedBox(height: 8),
            Text(
              'Source: ${(_sourcesByCode[code] ?? const <String>[])
                  .map(_sourceLabel)
                  .join(', ')}',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          FilledButton.icon(
            icon: const Icon(Icons.auto_awesome, size: 16),
            label: const Text('Ask AI'),
            onPressed: () {
              Navigator.pop(context);
              _showAiExplanation(code);
            },
          ),
        ],
      ),
    );
  }

  void _showAiExplanation(String code) {
    final car = context.read<CarService>().selectedCar;
    final description = _getCodeDescription(code);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => _AiExplanationSheet(
        aiService: _aiService,
        code: code,
        description: description,
        make: car?.make ?? 'Unknown',
        model: car?.model ?? 'Vehicle',
        year: car?.year ?? DateTime.now().year,
      ),
    );
  }

  String _getCodeType(String code) {
    if (code.startsWith('P')) return 'Powertrain';
    if (code.startsWith('C')) return 'Chassis';
    if (code.startsWith('B')) return 'Body';
    if (code.startsWith('U')) return 'Network';
    return 'Unknown';
  }

  String _getCodeSeverity(String code) {
    if (code.startsWith('P0')) return 'High - Generic Powertrain';
    if (code.startsWith('P1')) return 'Medium - Manufacturer Specific';
    if (code.startsWith('C')) return 'High - Chassis';
    if (code.startsWith('U')) return 'Low - Network';
    return 'Medium';
  }

  Widget _buildSourceChips(List<String> sources) {
    if (sources.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: sources
          .map(
            (src) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: _sourceColor(src).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _sourceColor(src).withValues(alpha: 0.55)),
              ),
              child: Text(
                _sourceLabel(src),
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: _sourceColor(src),
                ),
              ),
            ),
          )
          .toList(),
    );
  }

  String _sourceLabel(String source) {
    switch (source.toLowerCase()) {
      case 'stored':
        return 'Stored';
      case 'pending':
        return 'Pending';
      case 'permanent':
        return 'Permanent';
      default:
        return source;
    }
  }

  Color _sourceColor(String source) {
    switch (source.toLowerCase()) {
      case 'stored':
        return Colors.orangeAccent;
      case 'pending':
        return Colors.amber;
      case 'permanent':
        return Colors.redAccent;
      default:
        return Colors.grey;
    }
  }
}

class _ScanHistoryTab extends StatefulWidget {
  final StorageService storage;
  const _ScanHistoryTab({required this.storage});

  @override
  State<_ScanHistoryTab> createState() => _ScanHistoryTabState();
}

class _ScanHistoryTabState extends State<_ScanHistoryTab> {
  List<ScanSnapshot> _scans = [];
  bool _loading = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _loadScans();
  }

  Future<void> _loadScans() async {
    final car = context.read<CarService>().selectedCar;
    if (car == null) {
      setState(() { _loading = false; });
      return;
    }
    final scans = await widget.storage.getScansForVehicle(car.id);
    if (mounted) setState(() { _scans = scans; _loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());

    if (_scans.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.history, size: 64, color: Colors.white24),
            SizedBox(height: 16),
            Text('No scan history yet',
                style: TextStyle(color: Colors.white54)),
            SizedBox(height: 8),
            Text('Run a scan to start recording history',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadScans,
      child: ListView.builder(
        padding: const EdgeInsets.all(8),
        itemCount: _scans.length,
        itemBuilder: (context, i) {
          final scan = _scans[i];
          final codeCount = scan.diagnosticCodes.length;
          final dt = scan.timestamp;
          final dateStr =
              '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
          final timeStr =
              '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

          return Card(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor:
                    codeCount > 0 ? Colors.red.shade900 : Colors.green.shade900,
                child: Text(
                  '$codeCount',
                  style: const TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold),
                ),
              ),
              title: Text(
                codeCount > 0
                    ? '$codeCount fault code${codeCount > 1 ? 's' : ''} found'
                    : 'No fault codes',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text('$dateStr  $timeStr'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _showScanDetail(scan),
            ),
          );
        },
      ),
    );
  }

  void _showScanDetail(ScanSnapshot scan) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (_, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'Scan on ${scan.timestamp.toString().substring(0, 16)}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            if (scan.diagnosticCodes.isEmpty)
              const Text('No fault codes found — vehicle was healthy.',
                  style: TextStyle(color: Colors.green))
            else
              ...scan.diagnosticCodes.map((dtc) => ListTile(
                    leading: const Icon(Icons.error_outline, color: Colors.orange),
                    title: Text(dtc.code,
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(dtc.description.isNotEmpty
                        ? dtc.description
                        : 'No description available'),
                  )),
          ],
        ),
      ),
    );
  }
}

class _AiExplanationSheet extends StatefulWidget {
  final AiService aiService;
  final String code;
  final String description;
  final String make;
  final String model;
  final int year;

  const _AiExplanationSheet({
    required this.aiService,
    required this.code,
    required this.description,
    required this.make,
    required this.model,
    required this.year,
  });

  @override
  State<_AiExplanationSheet> createState() => _AiExplanationSheetState();
}

class _AiExplanationSheetState extends State<_AiExplanationSheet> {
  String? _explanation;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final text = await widget.aiService.explainDtc(
        code: widget.code,
        description: widget.description,
        make: widget.make,
        model: widget.model,
        year: widget.year,
      );
      if (mounted) setState(() { _explanation = text; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: 20),
              const SizedBox(width: 8),
              Text(
                'AI Explanation — ${widget.code}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${widget.year} ${widget.make} ${widget.model}',
            style: TextStyle(color: Colors.grey[400], fontSize: 12),
          ),
          const Divider(height: 24),
          if (_loading)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: CircularProgressIndicator(),
              ),
            )
          else if (_error != null)
            Text(
              _error!,
              style: const TextStyle(color: Colors.red),
            )
          else
            Text(_explanation!, style: const TextStyle(height: 1.5)),
        ],
      ),
    );
  }
}
