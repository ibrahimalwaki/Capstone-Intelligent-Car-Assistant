import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cai_app/core/services/notification_service.dart';
import 'package:cai_app/core/services/settings_service.dart';

class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<SettingsService>();
    final s = svc.settings;
    final notif = context.watch<NotificationService>();
    final alerts = notif.alerts;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          if (alerts.isNotEmpty)
            TextButton(
              onPressed: notif.clearAll,
              child: const Text('Clear All',
                  style: TextStyle(color: Colors.white70)),
            ),
        ],
      ),
      body: Column(
        children: [
          // Settings toggles
          SwitchListTile(
            title: const Text('Enable Notifications'),
            subtitle: const Text('Master switch for all notifications'),
            value: s.notificationsEnabled,
            onChanged: (v) => svc.update(s.copyWith(notificationsEnabled: v)),
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Maintenance Reminders'),
            subtitle: const Text('Alert when a service is due soon'),
            value: s.maintenanceRemindersEnabled && s.notificationsEnabled,
            onChanged: s.notificationsEnabled
                ? (v) => svc.update(s.copyWith(maintenanceRemindersEnabled: v))
                : null,
          ),
          if (s.maintenanceRemindersEnabled && s.notificationsEnabled)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  const Text('Remind me'),
                  const SizedBox(width: 12),
                  DropdownButton<int>(
                    value: s.maintenanceReminderDaysBefore,
                    items: [3, 7, 14, 30]
                        .map((d) => DropdownMenuItem(
                              value: d,
                              child: Text('$d days before'),
                            ))
                        .toList(),
                    onChanged: (v) => svc.update(
                        s.copyWith(maintenanceReminderDaysBefore: v)),
                  ),
                ],
              ),
            ),
          const Divider(),
          SwitchListTile(
            title: const Text('Diagnostic Alerts'),
            subtitle: const Text('Alert when new fault codes are detected'),
            value: s.diagnosticAlertsEnabled && s.notificationsEnabled,
            onChanged: s.notificationsEnabled
                ? (v) => svc.update(s.copyWith(diagnosticAlertsEnabled: v))
                : null,
          ),
          const Divider(),

          // Alert list
          Expanded(
            child: alerts.isEmpty
                ? const Center(
                    child: Text('No alerts',
                        style: TextStyle(color: Colors.white54)),
                  )
                : ListView.builder(
                    itemCount: alerts.length,
                    itemBuilder: (context, i) {
                      final alert = alerts[i];
                      final isMaintenace =
                          alert.type == AlertType.maintenance;
                      return Dismissible(
                        key: Key(alert.id),
                        direction: DismissDirection.endToStart,
                        onDismissed: (_) => notif.dismiss(alert.id),
                        background: Container(
                          color: Colors.red,
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 16),
                          child: const Icon(Icons.delete, color: Colors.white),
                        ),
                        child: ListTile(
                          leading: Icon(
                            isMaintenace ? Icons.build : Icons.warning_amber,
                            color: isMaintenace
                                ? Colors.orange
                                : Colors.redAccent,
                          ),
                          title: Text(alert.title,
                              style: TextStyle(
                                fontWeight: alert.isRead
                                    ? FontWeight.normal
                                    : FontWeight.bold,
                              )),
                          subtitle: Text(alert.body),
                          trailing: Text(
                            _formatTime(alert.timestamp),
                            style: const TextStyle(
                                fontSize: 11, color: Colors.white54),
                          ),
                          onTap: () {
                            notif.markAllRead();
                          },
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}
