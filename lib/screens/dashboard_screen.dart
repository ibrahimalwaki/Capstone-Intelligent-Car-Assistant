import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cai_app/core/models/car.dart';
import 'package:cai_app/core/services/car_service.dart';
import 'package:cai_app/core/services/obd_service.dart';
import 'package:cai_app/core/services/vin_lookup_service.dart';
import 'package:cai_app/core/services/vehicle_image_service.dart';
import 'package:cai_app/core/services/bluetooth_service.dart';
import 'package:cai_app/core/services/settings_service.dart';
import 'dart:async';
import 'dart:math' as math;

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final VINLookupService _vinLookupService = VINLookupService();
  final VehicleImageService _vehicleImageService = VehicleImageService();
  final OBDService _obdService = OBDService();
  StreamSubscription? _liveDataSubscription;

  String _vehicleInfo = ''; // e.g., "2020 Nissan Altima"
  Map<String, String>? _fullVehicleInfo; // Full vehicle details from VIN lookup
  String _brandName = ''; // Brand name for OBD manufacturer hint
  bool _isLoadingVehicleInfo = false;
  bool _isInitialized = false;
  String? _lastObservedCarVin;
  PageController? _pageController;
  /// Cancels stale async work when user swipes before prior _loadCarData finishes.
  int _loadSeq = 0;

  // OBD data
  double _fuelLevel = 0;
  double _oilLife = -1;
  String _batteryStatus = 'N/A';
  String _vin = '';

  static final RegExp _validVin = RegExp(r'^[A-HJ-NPR-Z0-9]{17}$', caseSensitive: false);

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final carService = Provider.of<CarService>(context);
    final observedVin = carService.selectedCar?.vin;
    if (!_isInitialized) {
      _isInitialized = true;
      _lastObservedCarVin = observedVin;
      final cars = carService.cars;
      final idx = cars.indexWhere((c) => c.id == carService.selectedCar?.id);
      _pageController = PageController(initialPage: idx >= 0 ? idx : 0);
      _loadCarData(showFullScreenLoader: true);
    } else if (observedVin != _lastObservedCarVin) {
      _lastObservedCarVin = observedVin;
      _loadCarData();
    }
  }

  bool _stillCurrentLoad(int seq, String carId) {
    if (!mounted || seq != _loadSeq) return false;
    final current = Provider.of<CarService>(context, listen: false).selectedCar?.id;
    return current == carId;
  }

  Future<void> _loadCarData({bool showFullScreenLoader = false}) async {
    final seq = ++_loadSeq;
    final carService = Provider.of<CarService>(context, listen: false);
    final selectedCar = carService.selectedCar;

    if (selectedCar == null) {
      if (mounted) {
        setState(() => _isLoadingVehicleInfo = false);
      }
      return;
    }

    final carId = selectedCar.id;

    if (showFullScreenLoader && mounted) {
      setState(() => _isLoadingVehicleInfo = true);
    }

    try {
      await _loadInitialData().timeout(const Duration(seconds: 12));

      if (!_stillCurrentLoad(seq, carId)) return;

      final btConnected = !_obdService.useMock && BluetoothService().isConnected;
      final linkedId = carService.obdLinkedCarId;

      String? obdVin;
      if (btConnected) {
        try {
          final v = await _obdService.readVIN().timeout(const Duration(seconds: 10));
          if (v.isNotEmpty && _validVin.hasMatch(v)) {
            obdVin = v;
          } else if (v.isEmpty && mounted) {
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
      }

      if (!_stillCurrentLoad(seq, carId)) return;

      if (btConnected &&
          obdVin != null &&
          linkedId != null &&
          selectedCar.id != linkedId) {
        await _persistVinLookup(obdVin, carId: linkedId, updateDisplay: false);
      }

      if (!_stillCurrentLoad(seq, carId)) return;

      final sameId = carService.cars.where((c) => c.id == carId).toList();
      final car = sameId.isNotEmpty ? sameId.first : selectedCar;

      if (linkedId != null &&
          car.id == linkedId &&
          btConnected &&
          obdVin != null) {
        final vinStr = obdVin;
        await _lookupVehicleInfo(vinStr, carId: linkedId, loadSeq: seq, expectedCarId: carId)
            .timeout(const Duration(seconds: 10));
        if (_stillCurrentLoad(seq, carId) && mounted) {
          setState(() => _vin = vinStr);
        }
      } else if (linkedId != null &&
          car.id == linkedId &&
          _validVin.hasMatch(car.vin)) {
        await _lookupVehicleInfo(
          car.vin,
          carId: linkedId,
          loadSeq: seq,
          expectedCarId: carId,
        ).timeout(const Duration(seconds: 10));
      } else {
        if (_stillCurrentLoad(seq, carId)) {
          _applyManualVehicleDisplay(car);
        }
        if (_stillCurrentLoad(seq, carId) && _validVin.hasMatch(car.vin)) {
          await _lookupVehicleInfo(
            car.vin,
            carId: car.id,
            loadSeq: seq,
            expectedCarId: carId,
          ).timeout(const Duration(seconds: 10));
        } else if (_stillCurrentLoad(seq, carId) && mounted) {
          setState(() => _isLoadingVehicleInfo = false);
        }
      }
    } catch (_) {
      // Fail-safe: never leave dashboard stuck in loading state.
    } finally {
      if (_stillCurrentLoad(seq, carId) && mounted) {
        setState(() => _isLoadingVehicleInfo = false);
      }
    }
  }

  void _applyManualVehicleDisplay(Car car) {
    final parts = <String>[];
    if (car.year > 0) parts.add(car.year.toString());
    if (car.make.isNotEmpty) parts.add(car.make);
    if (car.model.isNotEmpty) parts.add(car.model);
    if (mounted) {
      setState(() {
        _vehicleInfo = parts.join(' ');
        _brandName = _vehicleImageService.getBrandName(car.make);
        _vin = car.vin;
        _fullVehicleInfo = {
          'make': car.make,
          'model': car.model,
          'year': car.year.toString(),
        };
        _isLoadingVehicleInfo = false;
      });
    }
    if (car.make.isNotEmpty) {
      _setManufacturerFromMake(car.make);
    }
  }

  Future<void> _persistVinLookup(String vin, {required String carId, required bool updateDisplay}) async {
    final carService = Provider.of<CarService>(context, listen: false);
    final fallbackYear = carService.cars.firstWhere((c) => c.id == carId).year;
    try {
      final fullInfo = await _vinLookupService.lookupVIN(vin);
      final description =
          updateDisplay ? await _vinLookupService.getVehicleDescription(vin) : null;
      if (fullInfo != null) {
        final make = fullInfo['make'] ?? '';
        final model = fullInfo['model'] ?? '';
        final yearStr = fullInfo['year'] ?? '';
        final year = int.tryParse(yearStr) ?? fallbackYear;
        carService.updateCarVehicleInfo(
          carId,
          vin: vin,
          make: make.isNotEmpty && make != 'Unknown' ? make : null,
          model: model.isNotEmpty && model != 'Unknown' ? model : null,
          year: year,
        );
        if (make.isNotEmpty && make != 'Unknown') {
          _setManufacturerFromMake(make);
        }
      }
      if (updateDisplay && mounted && fullInfo != null) {
        final m = fullInfo['make'] ?? '';
        setState(() {
          _vehicleInfo = description ?? '';
          _fullVehicleInfo = fullInfo;
          _isLoadingVehicleInfo = false;
          if (m.isNotEmpty) {
            _brandName = _vehicleImageService.getBrandName(m);
          }
        });
      }
    } catch (_) {
      if (updateDisplay && mounted) {
        setState(() => _isLoadingVehicleInfo = false);
      }
    }
  }
  
  Future<void> _loadInitialData() async {
    try {
      final carService = Provider.of<CarService>(context, listen: false);
      final selectedCar = carService.selectedCar;
      final linkedCarId = carService.obdLinkedCarId;
      final oilLife = await _obdService.readOilLife();
      await _obdService.readTirePressure();
      final batteryStatus = await _obdService.readBatteryStatus();
      final fuelLevel = await _obdService.readFuelLevel();
      final mileage = await _obdService.readMileage();

      final hasValidObdMileage = mileage > 0 && mileage <= 2000000;
      if (selectedCar != null && hasValidObdMileage) {
        await carService.updateCarMileage(selectedCar.id, mileage, fromObd: true);
      } else if (selectedCar != null &&
          linkedCarId == selectedCar.id &&
          !hasValidObdMileage) {
        final firstTimeFallback =
            await carService.triggerManualMileageFallback(selectedCar.id);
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
      
      if (mounted) {
        setState(() {
          _fuelLevel = fuelLevel >= 0 ? fuelLevel : 0;
          _oilLife = oilLife;
          _batteryStatus = batteryStatus;
        });
      }
    } catch (e) {
      // Set default values on error
      if (mounted) {
        setState(() {
          _oilLife = -1;
          _batteryStatus = 'N/A';
        });
      }
    }
  }
  
  Future<void> _lookupVehicleInfo(
    String vin, {
    required String carId,
    int? loadSeq,
    String? expectedCarId,
  }) async {
    final carService = Provider.of<CarService>(context, listen: false);
    final carForYear =
        carService.cars.where((c) => c.id == carId).toList();
    final fallbackYear = carForYear.isNotEmpty
        ? carForYear.first.year
        : (carService.selectedCar?.year ?? DateTime.now().year);

    bool allowDisplay() {
      if (loadSeq == null || expectedCarId == null) return true;
      return _stillCurrentLoad(loadSeq, expectedCarId);
    }

    try {
      final fullInfo = await _vinLookupService.lookupVIN(vin);
      final description = await _vinLookupService.getVehicleDescription(vin);

      if (!allowDisplay()) return;

      if (fullInfo != null) {
        final make = fullInfo['make'] ?? '';
        final model = fullInfo['model'] ?? '';
        final yearStr = fullInfo['year'] ?? '';
        final year = int.tryParse(yearStr) ?? fallbackYear;

        carService.updateCarVehicleInfo(
          carId,
          vin: vin,
          make: make.isNotEmpty && make != 'Unknown' ? make : null,
          model: model.isNotEmpty && model != 'Unknown' ? model : null,
          year: year,
        );

        if (make.isNotEmpty && make != 'Unknown' && allowDisplay()) {
          _loadBrandLogo(fullInfo);
        }
      }

      if (mounted && allowDisplay()) {
        setState(() {
          _vehicleInfo = description ?? '';
          _fullVehicleInfo = fullInfo;
          _isLoadingVehicleInfo = false;
        });
      }
    } catch (e) {
      if (mounted && allowDisplay()) {
        setState(() => _isLoadingVehicleInfo = false);
      }
    }
  }
  
  void _loadBrandLogo(Map<String, String> vehicleInfo) {
    final make = vehicleInfo['make'] ?? '';
    
    if (make.isNotEmpty) {
      setState(() {
        _brandName = _vehicleImageService.getBrandName(make);
      });
      
      // Set manufacturer for OBD service
      _setManufacturerFromMake(make);
    }
  }
  
  void _setManufacturerFromMake(String make) {
    final manufacturerMap = {
      'Chevrolet': 'gm', 'GMC': 'gm', 'Buick': 'gm', 'Cadillac': 'gm',
      'Ford': 'ford', 'Lincoln': 'ford',
      'Toyota': 'toyota', 'Lexus': 'toyota',
      'Honda': 'honda', 'Acura': 'honda',
      'Nissan': 'nissan', 'Infiniti': 'nissan',
      'Dodge': 'chrysler', 'Jeep': 'chrysler', 'Ram': 'chrysler', 'Chrysler': 'chrysler',
      'Hyundai': 'hyundai', 'Kia': 'hyundai',
      'Volkswagen': 'vw', 'Audi': 'vw',
      'BMW': 'bmw',
      'Mercedes-Benz': 'mercedes',
      'Mazda': 'mazda', 'Subaru': 'subaru', 'Volvo': 'volvo', 'Tesla': 'tesla',
    };
    
    _obdService.setManufacturer(manufacturerMap[make] ?? 'unknown');
  }
  
  void _syncPageControllerToCars(CarService carService) {
    final cars = carService.cars;
    if (cars.isEmpty) return;
    final idx = cars.indexWhere((c) => c.id == carService.selectedCar?.id);
    final page = idx >= 0 ? idx : 0;
    _pageController?.dispose();
    _pageController = PageController(initialPage: math.min(page, cars.length - 1));
  }

  void _showAddVehicleDialog() {
    final makeCtrl = TextEditingController();
    final modelCtrl = TextEditingController();
    final yearCtrl = TextEditingController(
      text: DateTime.now().year.toString(),
    );
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add vehicle'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: makeCtrl,
                decoration: const InputDecoration(labelText: 'Make'),
                textCapitalization: TextCapitalization.words,
              ),
              TextField(
                controller: modelCtrl,
                decoration: const InputDecoration(labelText: 'Model'),
                textCapitalization: TextCapitalization.words,
              ),
              TextField(
                controller: yearCtrl,
                decoration: const InputDecoration(labelText: 'Year'),
                keyboardType: TextInputType.number,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              final make = makeCtrl.text.trim();
              final model = modelCtrl.text.trim();
              final year = int.tryParse(yearCtrl.text.trim()) ?? DateTime.now().year;
              if (make.isEmpty || model.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Enter make and model')),
                );
                return;
              }
              Navigator.pop(ctx);
              final carService = Provider.of<CarService>(context, listen: false);
              await carService.addCar(make: make, model: model, year: year);
              if (!mounted) return;
              _setManufacturerFromMake(make);
              setState(() {
                _syncPageControllerToCars(carService);
                _brandName = make;
              });
              _loadCarData();
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  void _showRemoveVehicleDialog() {
    final carService = Provider.of<CarService>(context, listen: false);
    final cars = carService.cars;
    final linkedId = carService.obdLinkedCarId;
    final btConnected = BluetoothService().isConnected;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove vehicle'),
        content: SizedBox(
          width: double.maxFinite,
          child: cars.length <= 1
              ? const Text('You need at least one vehicle. Add another before removing this one.')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: cars.length,
                  itemBuilder: (_, i) {
                    final car = cars[i];
                    final blocked = btConnected && linkedId == car.id;
                    return ListTile(
                      title: Text(_buildVehicleName(car)),
                      subtitle: blocked
                          ? const Text(
                              'Linked to OBD while connected — disconnect first',
                              style: TextStyle(fontSize: 12),
                            )
                          : null,
                      enabled: !blocked && cars.length > 1,
                      onTap: blocked || cars.length <= 1
                          ? null
                          : () async {
                              Navigator.pop(ctx);
                              final ok = await carService.removeCar(car.id);
                              if (!ok && mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Cannot remove the vehicle linked to the adapter while connected.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              if (mounted) {
                                setState(() => _syncPageControllerToCars(carService));
                                _loadCarData();
                              }
                            },
                    );
                  },
                ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }
  
  void _showVehicleInfo() {
    final carService = Provider.of<CarService>(context, listen: false);
    final selectedCar = carService.selectedCar;
    final vinToShow = _vin.isNotEmpty ? _vin : selectedCar?.vin ?? '';

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Vehicle Information'),
        content: SingleChildScrollView(
          child: vinToShow.isEmpty && _fullVehicleInfo == null
              ? const Text('No vehicle information available.')
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_vehicleInfo.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 16.0),
                        child: Text(
                          _vehicleInfo,
                          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    if (vinToShow.isNotEmpty)
                      _buildInfoRow('VIN', vinToShow, monospace: true),
                    if (_fullVehicleInfo != null) ...[
                      const Divider(),
                      _buildInfoRow('Manufacturer', _fullVehicleInfo!['manufacturer'] ?? 'Unknown'),
                      _buildInfoRow('Vehicle Type', _fullVehicleInfo!['vehicleType'] ?? 'Unknown'),
                      _buildInfoRow('Body Class', _fullVehicleInfo!['bodyClass'] ?? 'Unknown'),
                      _buildInfoRow('Engine Cylinders', _fullVehicleInfo!['engineCylinders'] ?? 'Unknown'),
                      _buildInfoRow('Displacement', _fullVehicleInfo!['displacement'] ?? 'Unknown'),
                      _buildInfoRow('Fuel Type', _fullVehicleInfo!['fuelType'] ?? 'Unknown'),
                    ] else if (_isLoadingVehicleInfo)
                      const Padding(
                        padding: EdgeInsets.all(16.0),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                  ],
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
  
  Widget _buildBrandDisplay(BuildContext context, {String? make}) {
    final brandToShow = make ?? _brandName;

    if (brandToShow.isNotEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.directions_car,
              size: 80,
              color: Theme.of(context).colorScheme.primary.withOpacity(0.2),
            ),
            const SizedBox(height: 8),
            Text(
              brandToShow,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: Theme.of(context).colorScheme.primary.withOpacity(0.4),
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.2,
                  ),
            ),
          ],
        ),
      );
    }

    // Fallback if no brand name
    return Center(
      child: Icon(
        Icons.directions_car,
        size: 100,
        color: Theme.of(context).colorScheme.primary.withOpacity(0.15),
      ),
    );
  }
  
  Widget _buildInfoRow(String label, String value, {bool monospace = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              '$label:',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.7),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontFamily: monospace ? 'monospace' : null,
                fontWeight: monospace ? FontWeight.bold : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatWholeNumber(double value) {
    final raw = value.toStringAsFixed(0);
    return raw.replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (m) => ',',
    );
  }
  
  String _buildVehicleName(Car car) {
    final parts = <String>[];
    if (car.year > 0) parts.add(car.year.toString());
    if (car.make.isNotEmpty && car.make != 'Unknown') parts.add(car.make);
    if (car.model.isNotEmpty && car.model != 'Unknown') parts.add(car.model);
    return parts.join(' ');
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
    _liveDataSubscription?.cancel();
    _pageController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard'),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert),
            onSelected: (value) {
              if (value == 'vehicle_info') {
                _showVehicleInfo();
              } else if (value == 'add_vehicle') {
                _showAddVehicleDialog();
              } else if (value == 'remove_vehicle') {
                _showRemoveVehicleDialog();
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(
                value: 'add_vehicle',
                child: Row(
                  children: [
                    Icon(Icons.add_circle_outline, size: 20),
                    SizedBox(width: 8),
                    Text('Add vehicle'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'remove_vehicle',
                child: Row(
                  children: [
                    Icon(Icons.remove_circle_outline, size: 20),
                    SizedBox(width: 8),
                    Text('Remove vehicle'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'vehicle_info',
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 20),
                    SizedBox(width: 8),
                    Text('Show more information'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Consumer<CarService>(
        builder: (context, carService, child) {
          final cars = carService.cars;
          if (cars.isEmpty) {
            return const Center(child: Text('No vehicles'));
          }
          if (_pageController == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (_isLoadingVehicleInfo) {
            return const Center(child: CircularProgressIndicator());
          }

          return Column(
            children: [
              Expanded(
                child: ScrollConfiguration(
                  behavior: const _MousePageScrollBehavior(),
                  child: PageView.builder(
                  controller: _pageController!,
                  itemCount: cars.length,
                  onPageChanged: (index) {
                    carService.selectCar(cars[index].id);
                    _loadCarData(showFullScreenLoader: false);
                  },
                  itemBuilder: (context, index) {
                    final car = cars[index];
                    final logoPath = _vehicleImageService.getBrandLogoAsset(car.make);
                    return SingleChildScrollView(
                      child: Column(
                        children: [
                          Container(
                            height: 180,
                            margin: const EdgeInsets.all(16.0),
                            decoration: BoxDecoration(
                              color: Theme.of(context).colorScheme.surface,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: logoPath != null
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(20.0),
                                      child: Image.asset(
                                        logoPath,
                                        fit: BoxFit.contain,
                                        errorBuilder: (context, error, stackTrace) {
                                          return _buildBrandDisplay(context, make: car.make);
                                        },
                                      ),
                                    ),
                                  )
                                : _buildBrandDisplay(context, make: car.make),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16.0),
                            child: Text(
                              _buildVehicleName(car),
                              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Padding(
                            padding: const EdgeInsets.all(16.0),
                            child: GridView.count(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              crossAxisCount: 2,
                              mainAxisSpacing: 16.0,
                              crossAxisSpacing: 16.0,
                              childAspectRatio: 1.3,
                              children: [
                                _buildInfoCard(
                                  context,
                                  'Fuel Level',
                                  '${_fuelLevel.toStringAsFixed(0)}%',
                                  Icons.local_gas_station,
                                ),
                                _buildInfoCard(
                                  context,
                                  'Mileage',
                                  () {
                                    final s = context.watch<SettingsService>().settings;
                                    if (car.mileage <= 0) return 'N/A';
                                    return '${_formatWholeNumber(s.convertDistance(car.mileage))} ${s.distanceUnit}';
                                  }(),
                                  Icons.speed,
                                ),
                                _buildInfoCard(
                                  context,
                                  'Oil Life',
                                  _oilLife < 0 ? 'N/A' : '${_oilLife.toStringAsFixed(0)}%',
                                  Icons.oil_barrel,
                                ),
                                _buildInfoCard(
                                  context,
                                  'Battery',
                                  _batteryStatus,
                                  Icons.battery_full,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                ),
              ),
              if (cars.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12.0, top: 8.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: 'Previous vehicle',
                        onPressed: () {
                          final i = cars.indexWhere(
                              (c) => c.id == carService.selectedCar?.id);
                          if (i > 0) {
                            _pageController!.previousPage(
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeOutCubic,
                            );
                          }
                        },
                        icon: const Icon(Icons.chevron_left),
                      ),
                      ...List.generate(cars.length, (i) {
                        final active =
                            carService.selectedCar?.id == cars[i].id;
                        return Container(
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          width: active ? 10 : 6,
                          height: active ? 10 : 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: active
                                ? Theme.of(context).colorScheme.primary
                                : Colors.grey[600],
                          ),
                        );
                      }),
                      IconButton(
                        tooltip: 'Next vehicle',
                        onPressed: () {
                          final i = cars.indexWhere(
                              (c) => c.id == carService.selectedCar?.id);
                          if (i >= 0 && i < cars.length - 1) {
                            _pageController!.nextPage(
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeOutCubic,
                            );
                          }
                        },
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildInfoCard(BuildContext context, String title, String value, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 8.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22),
            const SizedBox(height: 2),
            Text(
              title,
              style: Theme.of(context).textTheme.bodySmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 1),
            Text(
              value,
              style: Theme.of(context).textTheme.titleSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          
        ),
      ),
    );
  }
}

/// Lets PageView respond to mouse/trackpad drag on desktop (default is touch-only).
class _MousePageScrollBehavior extends MaterialScrollBehavior {
  const _MousePageScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.stylus,
        PointerDeviceKind.trackpad,
      };
}
