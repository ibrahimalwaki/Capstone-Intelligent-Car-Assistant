import 'package:flutter/foundation.dart';
import 'package:cai_app/core/models/car.dart';
import 'package:cai_app/core/services/settings_service.dart';

enum AlertType { maintenance, diagnostic }

class AppAlert {
  final String id;
  final AlertType type;
  final String title;
  final String body;
  final DateTime timestamp;
  bool isRead;

  AppAlert({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.timestamp,
    this.isRead = false,
  });
}

class NotificationService extends ChangeNotifier {
  final SettingsService _settingsService;
  final List<AppAlert> _alerts = [];

  NotificationService(this._settingsService);

  List<AppAlert> get alerts => List.unmodifiable(_alerts);
  int get unreadCount => _alerts.where((a) => !a.isRead).length;

  /// Called whenever a car's mileage changes or on app start.
  /// Fires two separate alerts matching the maintenance screen colour thresholds:
  ///   - Orange (progress >= 0.85): "Due Soon"
  ///   - Red   (overdue):           "Overdue"
  void checkMaintenanceDue(List<Car> cars) {
    if (!_settingsService.settings.notificationsEnabled) return;
    if (!_settingsService.settings.maintenanceRemindersEnabled) return;

    for (final car in cars) {
      for (final svc in car.scheduledServices) {
        final interval = svc.intervalMiles <= 0 ? 1.0 : svc.intervalMiles;
        final driven = car.mileage - svc.lastServiceMileage;
        final progress = (driven / interval).clamp(0.0, 1.0);
        final kmUntilDue = (svc.lastServiceMileage + interval) - car.mileage;
        final isOverdue = kmUntilDue <= 0;

        final settings = _settingsService.settings;
        final unit = settings.distanceUnit;

        if (isOverdue) {
          final overdueId = 'maint_overdue_${car.id}_${svc.id}';
          if (!_alerts.any((a) => a.id == overdueId)) {
            // Replace the "due soon" alert with the overdue one
            _alerts.removeWhere((a) => a.id == 'maint_soon_${car.id}_${svc.id}');
            final overdueBy = settings.convertDistance(-kmUntilDue).toStringAsFixed(0);
            _alerts.insert(0, AppAlert(
              id: overdueId,
              type: AlertType.maintenance,
              title: '${svc.name} Overdue — ${car.make} ${car.model}',
              body: '${svc.name} was due $overdueBy $unit ago.',
              timestamp: DateTime.now(),
            ));
          }
        } else if (progress >= 0.85) {
          final soonId = 'maint_soon_${car.id}_${svc.id}';
          if (!_alerts.any((a) => a.id == soonId)) {
            final remaining = settings.convertDistance(kmUntilDue).toStringAsFixed(0);
            _alerts.insert(0, AppAlert(
              id: soonId,
              type: AlertType.maintenance,
              title: '${svc.name} Due Soon — ${car.make} ${car.model}',
              body: '${svc.name} is due in $remaining $unit.',
              timestamp: DateTime.now(),
            ));
          }
        }
      }
    }
    notifyListeners();
  }

  /// Called after an OBD scan returns DTCs.
  void onDtcScanResult(String carLabel, List<String> codes) {
    if (!_settingsService.settings.notificationsEnabled) return;
    if (!_settingsService.settings.diagnosticAlertsEnabled) return;
    if (codes.isEmpty) return;

    final alertId = 'dtc_${DateTime.now().millisecondsSinceEpoch}';
    _alerts.insert(
      0,
      AppAlert(
        id: alertId,
        type: AlertType.diagnostic,
        title: '${codes.length} Fault Code${codes.length > 1 ? 's' : ''} Detected — $carLabel',
        body: codes.join(', '),
        timestamp: DateTime.now(),
      ),
    );
    notifyListeners();
  }

  void markAllRead() {
    for (final a in _alerts) {
      a.isRead = true;
    }
    notifyListeners();
  }

  void dismiss(String alertId) {
    _alerts.removeWhere((a) => a.id == alertId);
    notifyListeners();
  }

  void clearAll() {
    _alerts.clear();
    notifyListeners();
  }
}
