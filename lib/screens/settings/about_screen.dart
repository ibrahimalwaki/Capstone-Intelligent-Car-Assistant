import 'package:flutter/material.dart';
import 'package:cai_app/theme/app_theme.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListView(
        children: [
          const SizedBox(height: 32),
          Center(
            child: CircleAvatar(
              radius: 44,
              backgroundColor: AppTheme.accentBlue,
              child: const Icon(Icons.directions_car, size: 44, color: Colors.white),
            ),
          ),
          const SizedBox(height: 16),
          const Center(
            child: Text('CAI — Intelligent Car Assistant',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ),
          const Center(
            child: Text('Version 1.0.0',
                style: TextStyle(color: Colors.grey)),
          ),
          const SizedBox(height: 32),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('What is CAI?'),
            subtitle: const Text(
                'CAI connects to your vehicle\'s OBD-II port via Bluetooth to read diagnostic codes, monitor live data, and track maintenance history — all from your phone.'),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.bluetooth),
            title: const Text('Compatible Adapters'),
            subtitle: const Text(
                'Works with any ELM327-based OBD-II adapter (Classic Bluetooth or BLE). Popular brands: Veepeak, OBDLink, BAFX, Carista.'),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.code),
            title: const Text('Open Source'),
            subtitle: const Text(
                'This project is a university capstone project. Source code is available on GitHub.'),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.school),
            title: const Text('Developed by'),
            subtitle: const Text('Capstone Team — 2026'),
          ),
        ],
      ),
    );
  }
}
