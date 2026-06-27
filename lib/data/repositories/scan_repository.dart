import 'package:cai_app/core/models/scan_snapshot.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ScanRepository {
  final _supabase = Supabase.instance.client;

  Future<void> saveScan(ScanSnapshot scan) async {
    await _supabase.from('scan_snapshots').upsert({
      'id': scan.id,
      'vehicle_id': scan.vehicleId,
      'timestamp': scan.timestamp.toIso8601String(),
      'diagnostic_codes':
          scan.diagnosticCodes.map((d) => d.toJson()).toList(),
      'live_data': scan.liveData,
      'freeze_frames': scan.freezeFrames,
      'notes': scan.notes ?? '',
      'is_cleared': scan.isCleared,
    });
  }

  Future<ScanSnapshot?> getScan(String id) async {
    final rows = await _supabase
        .from('scan_snapshots')
        .select()
        .eq('id', id);
    final list = rows as List<dynamic>;
    if (list.isEmpty) return null;
    return _rowToSnapshot(list.first as Map<String, dynamic>);
  }

  Future<List<ScanSnapshot>> getScansForVehicle(String vehicleId) async {
    final rows = await _supabase
        .from('scan_snapshots')
        .select()
        .eq('vehicle_id', vehicleId)
        .order('timestamp', ascending: false);
    return (rows as List<dynamic>)
        .map((r) => _rowToSnapshot(r as Map<String, dynamic>))
        .toList();
  }

  Future<void> deleteScan(String id) async {
    await _supabase.from('scan_snapshots').delete().eq('id', id);
  }

  ScanSnapshot _rowToSnapshot(Map<String, dynamic> row) {
    return ScanSnapshot.fromJson({
      'id': row['id'],
      'vehicleId': row['vehicle_id'],
      'timestamp': row['timestamp'],
      'diagnosticCodes': row['diagnostic_codes'],
      'liveData': row['live_data'],
      'freezeFrames': row['freeze_frames'],
      'notes': row['notes'],
      'isCleared': row['is_cleared'],
    });
  }
}
