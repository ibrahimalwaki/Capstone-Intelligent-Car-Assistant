import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:cai_app/core/models/app_user.dart';

class AuthService extends ChangeNotifier {
  final _supabase = Supabase.instance.client;

  AppUser? _currentUser;
  AppUser? get currentUser => _currentUser;
  bool get isLoggedIn => _currentUser != null;

  /// Called on app start — restores session if one exists.
  Future<void> init() async {
    final session = _supabase.auth.currentSession;
    if (session != null) {
      await _loadProfile(session.user);
    }

    _supabase.auth.onAuthStateChange.listen((data) async {
      final event = data.event;
      final user = data.session?.user;
      if (event == AuthChangeEvent.signedIn && user != null) {
        await _loadProfile(user);
      } else if (event == AuthChangeEvent.signedOut) {
        _currentUser = null;
        notifyListeners();
      }
    });
  }

  Future<void> _loadProfile(User user) async {
    try {
      final profile = await _supabase
          .from('profiles')
          .select()
          .eq('id', user.id)
          .single();
      _currentUser = AppUser(
        id: user.id,
        name: profile['name'] as String? ?? '',
        email: profile['email'] as String? ?? user.email ?? '',
        createdAt: DateTime.parse(profile['created_at'] as String),
      );
    } catch (_) {
      // Profile not yet created (trigger may be slightly delayed)
      _currentUser = AppUser(
        id: user.id,
        name: user.userMetadata?['name'] as String? ?? '',
        email: user.email ?? '',
        createdAt: DateTime.now(),
      );
    }
    notifyListeners();
  }

  /// Returns null on success, or an error message string.
  Future<String?> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    if (name.trim().isEmpty) return 'Name is required';
    if (!email.contains('@')) return 'Enter a valid email';
    if (password.length < 6) return 'Password must be at least 6 characters';

    try {
      final res = await _supabase.auth.signUp(
        email: email.toLowerCase().trim(),
        password: password,
        data: {'name': name.trim()},
      );
      if (res.user == null) return 'Sign up failed. Please try again.';
      _currentUser = AppUser(
        id: res.user!.id,
        name: name.trim(),
        email: email.toLowerCase().trim(),
        createdAt: DateTime.now(),
      );
      notifyListeners();
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return 'An error occurred. Please try again.';
    }
  }

  /// Returns null on success, or an error message string.
  Future<String?> login({
    required String email,
    required String password,
  }) async {
    try {
      final res = await _supabase.auth.signInWithPassword(
        email: email.toLowerCase().trim(),
        password: password,
      );
      if (res.user == null) return 'Login failed. Please try again.';
      await _loadProfile(res.user!);
      return null;
    } on AuthException catch (e) {
      return e.message;
    } catch (e) {
      return 'An error occurred. Please try again.';
    }
  }

  /// Returns null on success, or an error message string.
  Future<String?> updateProfile({String? name, String? email}) async {
    if (_currentUser == null) return 'Not logged in';
    final newName = name?.trim() ?? _currentUser!.name;
    final newEmail = email?.trim().toLowerCase() ?? _currentUser!.email;

    if (newName.isEmpty) return 'Name cannot be empty';
    if (!newEmail.contains('@')) return 'Enter a valid email';

    try {
      await _supabase.from('profiles').update({
        'name': newName,
        'email': newEmail,
      }).eq('id', _currentUser!.id);

      _currentUser = AppUser(
        id: _currentUser!.id,
        name: newName,
        email: newEmail,
        createdAt: _currentUser!.createdAt,
      );
      notifyListeners();
      return null;
    } catch (e) {
      return 'Failed to update profile.';
    }
  }

  Future<void> signOut() async {
    await _supabase.auth.signOut();
    _currentUser = null;
    notifyListeners();
  }
}
