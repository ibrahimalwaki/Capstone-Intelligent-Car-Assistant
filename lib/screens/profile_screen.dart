import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cai_app/core/models/user_settings.dart';
import 'package:cai_app/core/services/auth_service.dart';
import 'package:cai_app/core/services/car_service.dart';
import 'package:cai_app/core/services/settings_service.dart';
import 'package:cai_app/screens/settings/app_settings_screen.dart';
import 'package:cai_app/screens/settings/notifications_screen.dart';
import 'package:cai_app/screens/settings/privacy_policy_screen.dart';
import 'package:cai_app/screens/settings/about_screen.dart';

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsService>().settings;
    final cars = context.watch<CarService>().cars;
    final user = context.watch<AuthService>().currentUser;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Profile'),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit),
            tooltip: 'Edit profile',
            onPressed: () => _showEditProfileDialog(context),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Avatar + name
          const CircleAvatar(
            radius: 50,
            child: Icon(Icons.person, size: 50),
          ),
          const SizedBox(height: 16),
          Center(
            child: Text(
              user?.name ?? 'Guest',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
          ),
          Center(
            child: Text(
              user?.email ?? '',
              style: const TextStyle(color: Colors.grey),
            ),
          ),
          const SizedBox(height: 24),
          const Divider(),

          // Vehicle summary
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _StatChip(
                  label: 'Vehicles',
                  value: '${cars.length}',
                  icon: Icons.directions_car,
                ),
                _StatChip(
                  label: 'Unit System',
                  value: settings.unitSystem.name[0].toUpperCase() +
                      settings.unitSystem.name.substring(1),
                  icon: Icons.straighten,
                ),
              ],
            ),
          ),
          const Divider(),

          // Menu items
          _MenuItem(
            icon: Icons.directions_car,
            title: 'Vehicle Information',
            subtitle: '${cars.length} vehicle${cars.length != 1 ? 's' : ''} registered',
            onTap: () => _showVehiclesSheet(context),
          ),
          _MenuItem(
            icon: Icons.notifications,
            title: 'Notifications',
            subtitle: settings.notificationsEnabled ? 'Enabled' : 'Disabled',
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const NotificationsScreen())),
          ),
          _MenuItem(
            icon: Icons.settings,
            title: 'App Settings',
            subtitle: settings.unitSystem == UnitSystem.imperial
                ? 'Imperial units'
                : 'Metric units',
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const AppSettingsScreen())),
          ),
          _MenuItem(
            icon: Icons.privacy_tip,
            title: 'Privacy Policy',
            onTap: () => Navigator.push(context,
                MaterialPageRoute(
                    builder: (_) => const PrivacyPolicyScreen())),
          ),
          _MenuItem(
            icon: Icons.info,
            title: 'About',
            subtitle: 'Version 1.0.0',
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const AboutScreen())),
          ),

          const SizedBox(height: 24),
          ElevatedButton.icon(
            icon: const Icon(Icons.logout),
            label: const Text('Sign Out'),
            onPressed: () => _confirmSignOut(context),
            style: ElevatedButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.red,
            ),
          ),
        ],
      ),
    );
  }

  void _showEditProfileDialog(BuildContext context) {
    final user = context.read<AuthService>().currentUser;
    final nameCtrl = TextEditingController(text: user?.name ?? '');
    final emailCtrl = TextEditingController(text: user?.email ?? '');
    String? errorMsg;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Edit Profile'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (errorMsg != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(errorMsg!, style: const TextStyle(color: Colors.red)),
                ),
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Name'),
                textCapitalization: TextCapitalization.words,
              ),
              TextField(
                controller: emailCtrl,
                decoration: const InputDecoration(labelText: 'Email'),
                keyboardType: TextInputType.emailAddress,
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final err = await context.read<AuthService>().updateProfile(
                      name: nameCtrl.text,
                      email: emailCtrl.text,
                    );
                if (err != null) {
                  setState(() => errorMsg = err);
                } else {
                  if (ctx.mounted) Navigator.pop(ctx);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  void _showVehiclesSheet(BuildContext context) {
    final cars = context.read<CarService>().cars;
    final settings = context.read<SettingsService>().settings;
    showModalBottomSheet(
      context: context,
      builder: (ctx) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Registered Vehicles',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 12),
          ...cars.map((car) => ListTile(
                leading: const Icon(Icons.directions_car),
                title: Text('${car.year} ${car.make} ${car.model}'),
                subtitle: car.vin.isNotEmpty ? Text('VIN: ${car.vin}') : null,
                trailing: Text('${settings.convertDistance(car.mileage).toStringAsFixed(0)} ${settings.distanceUnit}'),
              )),
        ],
      ),
    );
  }

  void _confirmSignOut(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign Out'),
        content: const Text('Are you sure you want to sign out?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await context.read<AuthService>().signOut();
            },
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle != null ? Text(subtitle!) : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip(
      {required this.label, required this.value, required this.icon});
  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 4),
        Text(value,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        Text(label, style: const TextStyle(color: Colors.grey, fontSize: 12)),
      ],
    );
  }
}
