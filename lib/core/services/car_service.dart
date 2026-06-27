import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:cai_app/core/models/car.dart';
import 'package:cai_app/core/services/bluetooth_service.dart';
import 'package:cai_app/core/services/notification_service.dart';
import 'package:cai_app/core/services/storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CarService extends ChangeNotifier {
  List<Car> _cars = [];
  Car? _selectedCar;
  String? _obdLinkedCarId;
  String _userId = 'local_user';
  final StorageService _storage;
  NotificationService? _notificationService;
  Map<String, bool> _manualMileageOverrideByCar = {};

  static const _kManualMileageOverridePrefix = 'manual_mileage_override_';
  static const List<MapEntry<String, double>> _kDefaultServiceIntervalsKm = [
    MapEntry('Oil Change', 10000),
    MapEntry('Transmission Fluid', 80000),
    MapEntry('Brake Pads', 20000),
    MapEntry('Brake Discs', 60000),
    MapEntry('Engine Air Filter', 50000),
    MapEntry('Cabin Air Filter', 30000),
  ];

  List<Car> get cars => _cars;
  Car? get selectedCar => _selectedCar;
  String? get obdLinkedCarId => _obdLinkedCarId;

  CarService({StorageService? storage})
      : _storage = storage ?? StorageService();

  void setNotificationService(NotificationService svc) {
    _notificationService = svc;
  }

  Future<void> init({String userId = 'local_user'}) async {
    _userId = userId;
    _cars = [];
    _selectedCar = null;
    await _loadManualMileageOverrides();
    final saved = await _storage.getAllVehicles(userId: _userId);
    if (saved.isEmpty) {
      await _seedDefaultCars();
    } else {
      _cars = saved;
      await _migrateDistancesToKmIfNeeded();
      await _ensureDefaultServicesForExistingCars();
      _selectedCar = _cars.first;
      notifyListeners();
    }
    _notificationService?.checkMaintenanceDue(_cars);
  }

  Future<void> _ensureDefaultServicesForExistingCars() async {
    for (var i = 0; i < _cars.length; i++) {
      final car = _cars[i];
      final existingNames =
          car.scheduledServices.map((s) => s.name.trim().toLowerCase()).toSet();
      final list = List<ScheduledService>.from(car.scheduledServices);
      var changed = false;

      for (final def in _kDefaultServiceIntervalsKm) {
        if (existingNames.contains(def.key.toLowerCase())) continue;
        list.add(
          ScheduledService(
            id: 'ss_${car.id}_${def.key.toLowerCase().replaceAll(' ', '_')}',
            name: def.key,
            intervalMiles: def.value,
            lastServiceMileage: car.mileage,
            lastServiceDate: DateTime.now(),
            valuesInKm: true,
          ),
        );
        changed = true;
      }

      if (!changed) continue;
      final updated = car.copyWith(scheduledServices: list);
      _cars[i] = updated;
      if (_selectedCar?.id == updated.id) _selectedCar = updated;
      await _storage.saveVehicle(updated, userId: _userId);
    }
  }

  String get _manualOverrideStorageKey =>
      '$_kManualMileageOverridePrefix$_userId';

  Future<void> _loadManualMileageOverrides() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_manualOverrideStorageKey);
    if (raw == null || raw.isEmpty) {
      _manualMileageOverrideByCar = {};
      return;
    }
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      _manualMileageOverrideByCar = {};
      return;
    }
    _manualMileageOverrideByCar = decoded.map(
      (k, v) => MapEntry(k, v == true),
    );
  }

  Future<void> _persistManualMileageOverrides() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _manualOverrideStorageKey,
      jsonEncode(_manualMileageOverrideByCar),
    );
  }

  bool isManualMileageOverrideEnabled(String carId) {
    return _manualMileageOverrideByCar[carId] == true;
  }

  Future<void> setManualMileageOverride(
    String carId,
    bool enabled, {
    double? mileageKm,
  }) async {
    if (enabled) {
      _manualMileageOverrideByCar[carId] = true;
      if (mileageKm != null) {
        await updateCarMileage(carId, mileageKm, fromObd: false);
        await _persistManualMileageOverrides();
      } else {
        await _persistManualMileageOverrides();
        notifyListeners();
      }
    } else {
      _manualMileageOverrideByCar.remove(carId);
      await _persistManualMileageOverrides();
      notifyListeners();
    }
  }

  Future<bool> triggerManualMileageFallback(String carId) async {
    final alreadyManual = isManualMileageOverrideEnabled(carId);
    if (!alreadyManual) {
      _manualMileageOverrideByCar[carId] = true;
    }
    final index = _cars.indexWhere((car) => car.id == carId);
    if (index != -1 && _cars[index].mileage > 0) {
      _cars[index].mileage = 0;
      await _storage.saveVehicle(_cars[index], userId: _userId);
      if (_selectedCar?.id == carId) _selectedCar = _cars[index];
    }
    await _persistManualMileageOverrides();
    notifyListeners();
    return !alreadyManual;
  }

  Future<void> _migrateDistancesToKmIfNeeded() async {
    for (var i = 0; i < _cars.length; i++) {
      final car = _cars[i];
      final hasServices = car.scheduledServices.isNotEmpty;
      final migrationMarked =
          hasServices && car.scheduledServices.every((s) => s.valuesInKm);
      if (migrationMarked) continue;

      final migratedServices = car.scheduledServices
          .map(
            (s) => s.copyWith(
              intervalMiles: s.intervalMiles * 1.60934,
              lastServiceMileage: s.lastServiceMileage * 1.60934,
              valuesInKm: true,
            ),
          )
          .toList();

      final migratedRecords = car.maintenanceRecords
          .map(
            (r) => MaintenanceRecord(
              id: r.id,
              serviceType: r.serviceType,
              date: r.date,
              mileage: r.mileage * 1.60934,
              notes: r.notes,
            ),
          )
          .toList();

      final migratedCar = car.copyWith(
        mileage: car.mileage * 1.60934,
        scheduledServices: migratedServices,
        maintenanceRecords: migratedRecords,
      );
      _cars[i] = migratedCar;
      await _storage.saveVehicle(migratedCar, userId: _userId);
      if (_selectedCar?.id == migratedCar.id) {
        _selectedCar = migratedCar;
      }
    }
  }

  Future<void> _seedDefaultCars() async {
    List<ScheduledService> buildDefaultServices(
      String carId, {
      required double lastServiceMileageKm,
      required DateTime lastServiceDate,
    }) {
      return _kDefaultServiceIntervalsKm
          .map(
            (def) => ScheduledService(
              id: '${carId}_svc_${def.key.toLowerCase().replaceAll(' ', '_')}',
              name: def.key,
              intervalMiles: def.value,
              lastServiceMileage: lastServiceMileageKm,
              lastServiceDate: lastServiceDate,
              valuesInKm: true,
            ),
          )
          .toList();
    }

    final defaults = [
      Car(
        id: '${_userId}_car1',
        make: 'Nissan',
        model: 'Altima',
        year: 2018,
        vin: '',
        fuelLevel: 75.0,
        mileage: 80467.0,
        maintenanceRecords: [
          MaintenanceRecord(
            id: '${_userId}_maint1',
            serviceType: 'Oil Change',
            date: DateTime(2025, 1, 15),
            mileage: 77250.0,
            notes: 'Used synthetic oil',
          ),
        ],
        scheduledServices: buildDefaultServices(
          '${_userId}_car1',
          lastServiceMileageKm: 77250.0,
          lastServiceDate: DateTime(2025, 1, 15),
        ),
      ),
      Car(
        id: '${_userId}_car2',
        make: 'Honda',
        model: 'Civic',
        year: 2020,
        vin: '',
        fuelLevel: 90.0,
        mileage: 40234.0,
        maintenanceRecords: [
          MaintenanceRecord(
            id: '${_userId}_maint2',
            serviceType: 'Tire Rotation',
            date: DateTime(2025, 3, 10),
            mileage: 37015.0,
            notes: 'Rotated all four tires',
          ),
        ],
        scheduledServices: buildDefaultServices(
          '${_userId}_car2',
          lastServiceMileageKm: 37015.0,
          lastServiceDate: DateTime(2025, 3, 10),
        ),
      ),
    ];

    for (final car in defaults) {
      await _storage.saveVehicle(car, userId: _userId);
    }
    _cars = defaults;
    _selectedCar = _cars.first;
    notifyListeners();
  }

  void selectCar(String carId) {
    _selectedCar = _cars.firstWhere((car) => car.id == carId);
    notifyListeners();
  }

  void setObdLinkedCarId(String? id) {
    _obdLinkedCarId = id;
    notifyListeners();
  }

  void clearObdLinkedCarId() {
    _obdLinkedCarId = null;
    notifyListeners();
  }

  Future<void> addCar({
    required String make,
    required String model,
    required int year,
  }) async {
    final id = '${_userId}_car_${DateTime.now().millisecondsSinceEpoch}';
    final defaultDate = DateTime.now();
    final car = Car(
      id: id,
      make: make.trim(),
      model: model.trim(),
      year: year,
      vin: '',
      fuelLevel: 0,
      mileage: 0,
      maintenanceRecords: [],
      scheduledServices: _kDefaultServiceIntervalsKm
          .map(
            (def) => ScheduledService(
              id: 'ss_${id}_${def.key.toLowerCase().replaceAll(' ', '_')}',
              name: def.key,
              intervalMiles: def.value,
              lastServiceMileage: 0,
              lastServiceDate: defaultDate,
              valuesInKm: true,
            ),
          )
          .toList(),
    );
    await _storage.saveVehicle(car, userId: _userId);
    _cars = List<Car>.from(_cars)..add(car);
    _selectedCar = car;
    notifyListeners();
  }

  Future<bool> removeCar(String carId) async {
    if (carId == _obdLinkedCarId && BluetoothService().isConnected) {
      return false;
    }
    final idx = _cars.indexWhere((c) => c.id == carId);
    if (idx == -1) return false;
    if (_cars.length <= 1) return false;
    await _storage.deleteVehicle(carId);
    _cars = List<Car>.from(_cars)..removeAt(idx);
    if (_obdLinkedCarId == carId) _obdLinkedCarId = null;
    _manualMileageOverrideByCar.remove(carId);
    await _persistManualMileageOverrides();
    if (_selectedCar?.id == carId) {
      _selectedCar = _cars.isNotEmpty ? _cars.first : null;
    }
    notifyListeners();
    return true;
  }

  Future<void> updateCarVehicleInfo(
    String carId, {
    String? vin,
    String? make,
    String? model,
    int? year,
  }) async {
    final carIndex = _cars.indexWhere((car) => car.id == carId);
    if (carIndex == -1) return;
    final updated = _cars[carIndex].copyWith(
      vin: vin,
      make: make,
      model: model,
      year: year,
    );
    _cars = List<Car>.from(_cars);
    _cars[carIndex] = updated;
    if (_selectedCar?.id == carId) _selectedCar = updated;
    await _storage.saveVehicle(updated, userId: _userId);
    notifyListeners();
  }

  Future<void> updateCarFuelLevel(String carId, double newFuelLevel) async {
    final index = _cars.indexWhere((car) => car.id == carId);
    if (index != -1) {
      _cars[index].fuelLevel = newFuelLevel;
      await _storage.saveVehicle(_cars[index], userId: _userId);
      notifyListeners();
    }
  }

  Future<void> updateCarMileage(
    String carId,
    double newMileage, {
    bool fromObd = false,
  }) async {
    final index = _cars.indexWhere((car) => car.id == carId);
    if (index != -1) {
      if (fromObd && isManualMileageOverrideEnabled(carId)) return;
      _cars[index].mileage = newMileage;
      await _storage.saveVehicle(_cars[index], userId: _userId);
      _notificationService?.checkMaintenanceDue(_cars);
      notifyListeners();
    }
  }

  Future<void> addMaintenanceRecord(
      String carId, MaintenanceRecord record) async {
    final index = _cars.indexWhere((car) => car.id == carId);
    if (index != -1) {
      _cars[index].maintenanceRecords.add(record);
      await _storage.addMaintenanceRecord(carId, record);
      notifyListeners();
    }
  }

  Future<void> addScheduledService(
    String carId, {
    required String name,
    required double intervalMiles,
    required double lastServiceMileage,
    DateTime? lastServiceDate,
  }) async {
    final carIndex = _cars.indexWhere((car) => car.id == carId);
    if (carIndex == -1) return;
    final car = _cars[carIndex];
    final id = 'ss_${carId}_${DateTime.now().millisecondsSinceEpoch}';
    final list = List<ScheduledService>.from(car.scheduledServices)
      ..add(ScheduledService(
        id: id,
        name: name.trim(),
        intervalMiles: intervalMiles <= 0 ? 1000 : intervalMiles,
        lastServiceMileage: lastServiceMileage,
        lastServiceDate: lastServiceDate ?? DateTime.now(),
        valuesInKm: true,
      ));
    _cars[carIndex] = car.copyWith(scheduledServices: list);
    if (_selectedCar?.id == carId) _selectedCar = _cars[carIndex];
    await _storage.saveVehicle(_cars[carIndex], userId: _userId);
    notifyListeners();
  }

  Future<void> removeScheduledService(String carId, String serviceId) async {
    final carIndex = _cars.indexWhere((car) => car.id == carId);
    if (carIndex == -1) return;
    final car = _cars[carIndex];
    final list =
        car.scheduledServices.where((s) => s.id != serviceId).toList();
    _cars[carIndex] = car.copyWith(scheduledServices: list);
    if (_selectedCar?.id == carId) _selectedCar = _cars[carIndex];
    await _storage.saveVehicle(_cars[carIndex], userId: _userId);
    notifyListeners();
  }

  Future<void> completeScheduledService(
      String carId, String serviceId) async {
    final carIndex = _cars.indexWhere((car) => car.id == carId);
    if (carIndex == -1) return;
    final car = _cars[carIndex];
    final mileage = car.mileage;
    final list = car.scheduledServices.map((s) {
      if (s.id != serviceId) return s;
      return s.copyWith(
        lastServiceMileage: mileage,
        lastServiceDate: DateTime.now(),
      );
    }).toList();
    final svc = car.scheduledServices.firstWhere((s) => s.id == serviceId);
    _cars[carIndex] = car.copyWith(
      scheduledServices: list,
      maintenanceRecords: [
        ...car.maintenanceRecords,
        MaintenanceRecord(
          id: 'mr_${DateTime.now().millisecondsSinceEpoch}',
          serviceType: svc.name,
          date: DateTime.now(),
          mileage: mileage,
          notes: 'Marked complete from Service',
        ),
      ],
    );
    if (_selectedCar?.id == carId) _selectedCar = _cars[carIndex];
    await _storage.saveVehicle(_cars[carIndex], userId: _userId);
    notifyListeners();
  }

  Future<void> updateScheduledService(
    String carId,
    String serviceId, {
    String? name,
    double? intervalKm,
    double? lastServiceMileageKm,
    DateTime? lastServiceDate,
  }) async {
    final carIndex = _cars.indexWhere((car) => car.id == carId);
    if (carIndex == -1) return;

    final car = _cars[carIndex];
    final updatedServices = car.scheduledServices.map((s) {
      if (s.id != serviceId) return s;
      return s.copyWith(
        name: name?.trim().isNotEmpty == true ? name!.trim() : null,
        intervalMiles: intervalKm,
        lastServiceMileage: lastServiceMileageKm,
        lastServiceDate: lastServiceDate,
        valuesInKm: true,
      );
    }).toList();

    _cars[carIndex] = car.copyWith(scheduledServices: updatedServices);
    if (_selectedCar?.id == carId) _selectedCar = _cars[carIndex];
    await _storage.saveVehicle(_cars[carIndex], userId: _userId);
    notifyListeners();
  }
}
