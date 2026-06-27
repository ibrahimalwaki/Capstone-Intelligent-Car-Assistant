import 'package:cai_app/core/models/car.dart';
import 'package:cai_app/core/models/scan_snapshot.dart';
import 'package:cai_app/data/repositories/vehicle_repository.dart';
import 'package:cai_app/data/repositories/scan_repository.dart';

class StorageService {
  final VehicleRepository _vehicleRepo;
  final ScanRepository _scanRepo;

  StorageService({
    VehicleRepository? vehicleRepo,
    ScanRepository? scanRepo,
  })  : _vehicleRepo = vehicleRepo ?? VehicleRepository(),
        _scanRepo = scanRepo ?? ScanRepository();

  // --- Vehicle ---

  Future<void> saveVehicle(Car car, {required String userId}) =>
      _vehicleRepo.saveVehicle(car, userId: userId);

  Future<List<Car>> getAllVehicles({required String userId}) =>
      _vehicleRepo.getAllVehicles(userId: userId);

  Future<void> deleteVehicle(String id) => _vehicleRepo.deleteVehicle(id);

  Future<void> addMaintenanceRecord(
          String vehicleId, MaintenanceRecord record) =>
      _vehicleRepo.addMaintenanceRecord(vehicleId, record);

  // --- Scans ---

  Future<void> saveScan(ScanSnapshot scan) => _scanRepo.saveScan(scan);

  Future<ScanSnapshot?> getScan(String id) => _scanRepo.getScan(id);

  Future<List<ScanSnapshot>> getScansForVehicle(String vehicleId) =>
      _scanRepo.getScansForVehicle(vehicleId);

  Future<void> deleteScan(String id) => _scanRepo.deleteScan(id);
}
