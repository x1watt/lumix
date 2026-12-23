import 'package:flutter/material.dart';

import 'app_state.dart';
import 'ui/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.open();
  runApp(LumixApp(state));
}

class LumixApp extends StatelessWidget {
  final AppState state;
  const LumixApp(this.state, {super.key});

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF2E5E8C);
    return MaterialApp(
      title: 'Lumix',
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark, useMaterial3: true),
      home: HomeScreen(state),
    );
  }
}
