import 'package:flutter/material.dart';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Privacy Policy')),
      body: const SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Privacy Policy',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            SizedBox(height: 8),
            Text('Last updated: March 2026',
                style: TextStyle(color: Colors.grey)),
            SizedBox(height: 16),
            _Section(
              title: 'Data We Collect',
              body:
                  'The CAI app collects vehicle data (VIN, mileage, fuel level, diagnostic codes) and stores it locally on your device. No data is transmitted to external servers without your explicit consent.',
            ),
            _Section(
              title: 'Bluetooth Usage',
              body:
                  'The app uses Bluetooth to communicate with your OBD-II adapter. Bluetooth permissions are used solely for connecting to your vehicle\'s diagnostic port. We do not share Bluetooth data with third parties.',
            ),
            _Section(
              title: 'Local Storage',
              body:
                  'All vehicle history, maintenance records, and scan data are stored locally on your device using an encrypted SQLite database. You can delete this data at any time by uninstalling the app.',
            ),
            _Section(
              title: 'Third-Party Services',
              body:
                  'The app uses the NHTSA public API to look up vehicle information by VIN. This request includes only the VIN number and is governed by the NHTSA\'s own privacy policy.',
            ),
            _Section(
              title: 'Contact',
              body:
                  'For privacy-related questions, please contact the development team through the app\'s GitHub repository.',
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(body, style: const TextStyle(height: 1.5)),
        ],
      ),
    );
  }
}
