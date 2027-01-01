import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'ana/ui/theme.dart';
import 'core/di/injection.dart';
import 'core/routing/router.dart';
import 'features/settings/presentation/bloc/settings_bloc.dart';

/// Root app configured with Ana's exact theme (`AnaColors` sage paper, marigold & bottle-green)
/// running VitalAI's hands-free Drugs & Health Conditions companion.
class VitalApp extends StatelessWidget {
  const VitalApp({super.key});

  @override
  Widget build(BuildContext context) {
    return BlocProvider<SettingsBloc>.value(
      value: locator<SettingsBloc>(),
      child: MaterialApp.router(
        title: 'VitalAI',
        debugShowCheckedModeBanner: false,
        theme: anaTheme(Brightness.light),
        darkTheme: anaTheme(Brightness.dark),
        routerConfig: appRouter,
      ),
    );
  }
}
