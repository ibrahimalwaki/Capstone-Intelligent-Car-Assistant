import 'package:cai_app/core/models/car.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class VehicleRepository {
  final _supabase = Supabase.instance.client;

  Future<void> saveVehicle(Car car, {required String userId}) async {
    await _supabase.from('vehicles').upsert({
      'id': car.id,
      'user_id': userId,
      'make': car.make,
      'model': car.model,
      'year': car.year,
      'vin': car.vin,
      'fuel_level': car.fuelLevel,
      'mileage': car.mileage,
      'scheduled_services':
          car.scheduledServices.map((s) => s.toJson()).toList(),
    });

    await _supabase
        .from('maintenance_records')
        .delete()
        .eq('vehicle_id', car.id);

    for (final record in car.maintenanceRecords) {
      await _insertMaintenanceRecord(car.id, record);
    }
  }

  Future<void> _insertMaintenanceRecord(
      String vehicleId, MaintenanceRecord record) async {
    await _supabase.from('maintenance_records').upsert({
      'id': record.id,
      'vehicle_id': vehicleId,
      'service_type': record.serviceType,
      'date': record.date.toIso8601String(),
      'mileage': record.mileage,
      'notes': record.notes,
    });
  }

  Future<List<Car>> getAllVehicles({required String userId}) async {
    final vehicleRows = await _supabase
        .from('vehicles')
        .select()
        .eq('user_id', userId);

    final cars = <Car>[];
    for (final row in vehicleRows as List<dynamic>) {
      final records = await _supabase
          .from('maintenance_records')
          .select()
          .eq('vehicle_id', row['id'] as String);

      cars.add(Car(
        id: row['id'] as String,
        make: row['make'] as String,
        model: row['model'] as String,
        year: row['year'] as int,
        vin: row['vin'] as String,
        fuelLevel: (row['fuel_level'] as num).toDouble(),
        mileage: (row['mileage'] as num).toDouble(),
        maintenanceRecords: (records as List<dynamic>)
            .map((r) => MaintenanceRecord(
                  id: r['id'] as String,
                  serviceType: r['service_type'] as String,
                  date: DateTime.parse(r['date'] as String),
                  mileage: (r['mileage'] as num).toDouble(),
                  notes: r['notes'] as String,
                ))
            .toList(),
        scheduledServices:
            ((row['scheduled_services'] as List<dynamic>?) ?? [])
                .map((s) =>
                    ScheduledService.fromJson(s as Map<String, dynamic>))
                .toList(),
      ));
    }
    return cars;
  }

  Future<void> updateVehicle(Car car, {required String userId}) =>
      saveVehicle(car, userId: userId);

  Future<void> deleteVehicle(String id) async {
    await _supabase.from('vehicles').delete().eq('id', id);
  }

  Future<void> addMaintenanceRecord(
      String vehicleId, MaintenanceRecord record) async {
    await _insertMaintenanceRecord(vehicleId, record);
  }
}
