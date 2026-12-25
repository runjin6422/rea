import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import 'screens/auth_screen.dart';
import 'screens/main_shell.dart';
import 'services/app_state.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  runApp(const ReaPlayerApp());
}

class ReaPlayerApp extends StatefulWidget {
  final AppState? appState;

  const ReaPlayerApp({super.key, this.appState});

  @override
  State<ReaPlayerApp> createState() => _ReaPlayerAppState();
}

class _ReaPlayerAppState extends State<ReaPlayerApp> {
  late final AppState _appState;
  late final bool _ownsAppState;

  @override
  void initState() {
    super.initState();
    if (widget.appState != null) {
      _appState = widget.appState!;
      _ownsAppState = false;
    } else {
      _appState = AppState();
      _ownsAppState = true;
    }
    _appState.initialize();
  }

  @override
  void dispose() {
    if (_ownsAppState) {
      _appState.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'REA Player',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: ListenableBuilder(
        listenable: _appState,
        builder: (context, _) {
          if (!_appState.isInitialized) {
            return const Scaffold(
              body: Center(
                child: CircularProgressIndicator(color: AppTheme.accent),
              ),
            );
          }
          if (!_appState.isAuthenticated) {
            return AuthScreen(appState: _appState);
          }
          return MainShell(appState: _appState);
        },
      ),
    );
  }
}
