import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:cai_app/core/services/auth_service.dart';
import 'package:cai_app/core/services/car_service.dart';
import 'package:cai_app/core/services/notification_service.dart';
import 'package:cai_app/core/services/settings_service.dart';
import 'package:cai_app/theme/app_theme.dart';
import 'package:cai_app/screens/auth/login_screen.dart';
import 'package:cai_app/screens/obd_codes_screen.dart';
import 'package:cai_app/screens/ai_chat_screen.dart';
import 'package:cai_app/screens/dashboard_screen.dart';
import 'package:cai_app/screens/maintenance_screen.dart';
import 'package:cai_app/screens/profile_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(
    url: 'https://ioumcthixsorjxeigqci.supabase.co',
    anonKey: 'sb_publishable_vOrfd3xj1pSF_s3YCdNUVg_A-iutdos',
  );

  final carService = CarService();
  final settingsService = SettingsService();
  await settingsService.init();

  final notificationService = NotificationService(settingsService);
  carService.setNotificationService(notificationService);

  final authService = AuthService();
  await authService.init();

  // If a session exists, load that user's cars
  if (authService.isLoggedIn) {
    await carService.init(userId: authService.currentUser!.id);
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: authService),
        ChangeNotifierProvider.value(value: carService),
        ChangeNotifierProvider.value(value: settingsService),
        ChangeNotifierProvider.value(value: notificationService),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CAI App',
      theme: AppTheme.darkTheme,
      debugShowCheckedModeBanner: false,
      home: const _AuthGate(),
    );
  }
}

/// Shows LoginScreen if not logged in, otherwise the main app.
/// Also initializes CarService with the correct userId on login.
class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  bool _carServiceInitialized = false;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();

    if (auth.isLoggedIn && !_carServiceInitialized) {
      _carServiceInitialized = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        context
            .read<CarService>()
            .init(userId: auth.currentUser!.id);
      });
    } else if (!auth.isLoggedIn) {
      _carServiceInitialized = false;
    }

    return auth.isLoggedIn ? const MainScreen() : const LoginScreen();
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = 2;

  final List<Widget> _screens = const [
    OBDCodesScreen(),
    AIChatScreen(),
    DashboardScreen(),
    MaintenanceScreen(),
    ProfileScreen(),
  ];

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: _screens,
      ),
      bottomNavigationBar: BottomNavigationBar(
        type: BottomNavigationBarType.fixed,
        currentIndex: _selectedIndex,
        onTap: _onItemTapped,
        selectedItemColor: Colors.white,
        unselectedItemColor: Colors.grey[600],
        selectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 13,
        ),
        unselectedLabelStyle: const TextStyle(
          fontWeight: FontWeight.normal,
          fontSize: 12,
        ),
        selectedIconTheme: const IconThemeData(
          color: Colors.white,
          size: 28,
        ),
        unselectedIconTheme: IconThemeData(
          color: Colors.grey[600],
          size: 24,
        ),
        backgroundColor: Theme.of(context).colorScheme.surface,
        items: [
          const BottomNavigationBarItem(
            icon: Icon(Icons.error_outline),
            label: 'OBD2',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.chat),
            label: 'AI Chat',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.build),
            label: 'Service',
          ),
          BottomNavigationBarItem(
            icon: Consumer<NotificationService>(
              builder: (_, notif, __) => _BadgeIcon(
                icon: Icons.person,
                count: notif.unreadCount,
              ),
            ),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

class _BadgeIcon extends StatelessWidget {
  final IconData icon;
  final int count;

  const _BadgeIcon({required this.icon, this.count = 0});

  @override
  Widget build(BuildContext context) {
    if (count == 0) return Icon(icon);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Icon(icon),
        Positioned(
          right: -6,
          top: -4,
          child: Container(
            padding: const EdgeInsets.all(3),
            decoration: const BoxDecoration(
              color: Colors.red,
              shape: BoxShape.circle,
            ),
            constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
            child: Text(
              count > 99 ? '99+' : '$count',
              style: const TextStyle(color: Colors.white, fontSize: 10),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }
}
