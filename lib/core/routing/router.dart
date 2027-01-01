import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../ana/ana_startup_page.dart';

/// Root navigator key kept for notifications and service references.
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

/// Kept for compatibility with existing auth bloc/tests.
class AuthChangeNotifier extends ChangeNotifier {
  AuthChangeNotifier._();
  static final AuthChangeNotifier instance = AuthChangeNotifier._();
  void notify() => notifyListeners();
}

/// Single-feature hands-free Drugs & Health Conditions router using Ana's exact UI & package.
/// All routes redirect directly to `/` (`AnaStartupPage`).
final GoRouter appRouter = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: '/',
  redirect: (context, state) {
    if (state.matchedLocation != '/') {
      return '/';
    }
    return null;
  },
  routes: [
    GoRoute(
      path: '/',
      name: 'voice_ai',
      builder: (context, state) => const AnaStartupPage(),
    ),
  ],
);
