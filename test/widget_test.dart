import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:cai_app/core/services/auth_service.dart';
import 'package:cai_app/core/services/car_service.dart';
import 'package:cai_app/core/services/notification_service.dart';
import 'package:cai_app/core/services/settings_service.dart';
import 'package:cai_app/main.dart';

void main() {
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://ioumcthixsorjxeigqci.supabase.co',
      anonKey: 'sb_publishable_vOrfd3xj1pSF_s3YCdNUVg_A-iutdos',
    );
  });

  testWidgets('Login screen shows when not authenticated', (WidgetTester tester) async {
    final settingsService = SettingsService();
    final notificationService = NotificationService(settingsService);
    final authService = AuthService();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: authService),
          ChangeNotifierProvider(create: (_) => CarService()),
          ChangeNotifierProvider.value(value: settingsService),
          ChangeNotifierProvider.value(value: notificationService),
        ],
        child: const MyApp(),
      ),
    );

    await tester.pumpAndSettle();

    // Should show login screen when not authenticated
    expect(find.text('Sign In'), findsAtLeastNWidgets(1));
  });
}
