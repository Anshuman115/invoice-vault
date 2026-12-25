import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'core/app_state.dart';
import 'screens/dashboard_screen.dart';
import 'screens/expense_form_screen.dart';
import 'screens/expenses_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/submissions_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  pdfrxFlutterInitialize();
  final state = AppState();
  runApp(InvoiceVaultApp(state: state));
  state.initialize();
}

class InvoiceVaultApp extends StatelessWidget {
  const InvoiceVaultApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) => MaterialApp(
        title: 'Invoice Vault',
        debugShowCheckedModeBanner: false,
        theme: _lightTheme,
        darkTheme: _darkTheme,
        themeMode: switch (state.themePreference) {
          'light' => ThemeMode.light,
          'dark' => ThemeMode.dark,
          _ => ThemeMode.system,
        },
        home: HomeShell(state: state),
      ),
    );
  }

  static final _lightTheme = _appTheme(Brightness.light);
  static final _darkTheme = _appTheme(Brightness.dark);

  static ThemeData _appTheme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF146B5B),
      brightness: brightness,
    );
    final dark = brightness == Brightness.dark;
    final textTheme = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
    ).textTheme;
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark
          ? const Color(0xFF0D1412)
          : const Color(0xFFF5F7F5),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: scheme.onSurface,
          fontSize: 22,
          fontWeight: FontWeight.w700,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: dark ? const Color(0xFF17201D) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: dark ? const Color(0xFF17201D) : Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 72,
        backgroundColor: dark ? const Color(0xFF111916) : Colors.white,
        indicatorColor: scheme.secondaryContainer,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.state});

  final AppState state;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;
  StreamSubscription<List<SharedMediaFile>>? _sharingSubscription;
  final Set<String> _pendingSharedPaths = {};
  final Set<String> _seenSharedPaths = {};
  bool _openingSharedExpense = false;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_handleStateChange);
    _sharingSubscription = ReceiveSharingIntent.instance
        .getMediaStream()
        .listen(_handleSharedFiles);
    ReceiveSharingIntent.instance.getInitialMedia().then(_handleSharedFiles);
  }

  @override
  void dispose() {
    widget.state.removeListener(_handleStateChange);
    _sharingSubscription?.cancel();
    super.dispose();
  }

  Future<void> _handleSharedFiles(List<SharedMediaFile> files) async {
    final paths = files
        .where(
          (file) =>
              file.type == SharedMediaType.image ||
              file.type == SharedMediaType.file,
        )
        .map((file) => file.path)
        .where(_seenSharedPaths.add)
        .toList();
    if (paths.isEmpty) return;
    _pendingSharedPaths.addAll(paths);
    await ReceiveSharingIntent.instance.reset();
    _drainSharedFiles();
  }

  void _handleStateChange() => _drainSharedFiles();

  void _drainSharedFiles() {
    if (!mounted ||
        widget.state.loading ||
        _openingSharedExpense ||
        _pendingSharedPaths.isEmpty) {
      return;
    }
    final paths = _pendingSharedPaths.toList();
    _pendingSharedPaths.clear();
    _openingSharedExpense = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                ExpenseFormScreen(state: widget.state, initialPaths: paths),
          ),
        );
      } finally {
        _openingSharedExpense = false;
        _seenSharedPaths.removeAll(paths);
        _drainSharedFiles();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.state,
      builder: (context, _) {
        if (widget.state.loading) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (widget.state.error != null && widget.state.benefits.isEmpty) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock_outline, size: 48),
                    const SizedBox(height: 16),
                    const Text(
                      'Invoice Vault could not open its encrypted storage.',
                    ),
                    const SizedBox(height: 8),
                    Text(widget.state.error!, textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: widget.state.initialize,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final screens = [
          DashboardScreen(state: widget.state),
          ExpensesScreen(state: widget.state),
          SubmissionsScreen(state: widget.state),
          SettingsScreen(state: widget.state),
        ];
        return Scaffold(
          appBar: AppBar(
            title: Text(
              ['Overview', 'Expenses', 'Submitted', 'Settings'][_index],
            ),
          ),
          body: Column(
            children: [
              if (widget.state.needsRefresh)
                MaterialBanner(
                  content: Text(
                    widget.state.error ??
                        'Saved records need to be refreshed before another change.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () async {
                        try {
                          await widget.state.refresh();
                        } catch (error) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(error.toString())),
                          );
                        }
                      },
                      child: const Text('Refresh records'),
                    ),
                  ],
                ),
              Expanded(child: screens[_index]),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (value) => setState(() => _index = value),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.space_dashboard_outlined),
                selectedIcon: Icon(Icons.space_dashboard),
                label: 'Overview',
              ),
              NavigationDestination(
                icon: Icon(Icons.receipt_long_outlined),
                selectedIcon: Icon(Icons.receipt_long),
                label: 'Expenses',
              ),
              NavigationDestination(
                icon: Icon(Icons.cloud_upload_outlined),
                selectedIcon: Icon(Icons.cloud_upload),
                label: 'Submitted',
              ),
              NavigationDestination(
                icon: Icon(Icons.settings_outlined),
                selectedIcon: Icon(Icons.settings),
                label: 'Settings',
              ),
            ],
          ),
          floatingActionButton: _index < 2
              ? FloatingActionButton.extended(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ExpenseFormScreen(state: widget.state),
                    ),
                  ),
                  icon: const Icon(Icons.add),
                  label: const Text('Add receipt'),
                )
              : null,
        );
      },
    );
  }
}
