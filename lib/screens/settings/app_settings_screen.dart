import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cai_app/core/models/user_settings.dart';
import 'package:cai_app/core/services/settings_service.dart';

class AppSettingsScreen extends StatelessWidget {
  const AppSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<SettingsService>();
    final s = svc.settings;

    return Scaffold(
      appBar: AppBar(title: const Text('App Settings')),
      body: ListView(
        children: [
          const _SectionHeader('Units'),
          ListTile(
            title: const Text('Imperial (miles, °F)'),
            leading: Radio<UnitSystem>(
              value: UnitSystem.imperial,
              groupValue: s.unitSystem,
              onChanged: (v) => svc.update(s.copyWith(unitSystem: v)),
            ),
            onTap: () => svc.update(s.copyWith(unitSystem: UnitSystem.imperial)),
          ),
          ListTile(
            title: const Text('Metric (km, °C)'),
            leading: Radio<UnitSystem>(
              value: UnitSystem.metric,
              groupValue: s.unitSystem,
              onChanged: (v) => svc.update(s.copyWith(unitSystem: v)),
            ),
            onTap: () => svc.update(s.copyWith(unitSystem: UnitSystem.metric)),
          ),
          const Divider(),
          const _SectionHeader('OBD2'),
          SwitchListTile(
            title: const Text('Auto-scan on connection'),
            subtitle: const Text(
                'Automatically read codes when OBD adapter connects'),
            value: s.autoScanEnabled,
            onChanged: (v) => svc.update(s.copyWith(autoScanEnabled: v)),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: Theme.of(context).colorScheme.primary,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}
