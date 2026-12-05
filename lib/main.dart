import 'dart:io';
import 'package:intl/intl.dart';

import 'package:flutter/foundation.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'dart:ui';

import 'package:flutter_web_plugins/url_strategy.dart';

import 'package:trueledger/core/theme/theme.dart';
import 'package:trueledger/core/providers/shared_prefs_provider.dart';
import 'package:trueledger/presentation/providers/digest_provider.dart';
import 'package:trueledger/presentation/components/privacy_guard.dart';
import 'package:trueledger/presentation/screens/startup/startup_screen.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:trueledger/l10n/app_localizations.dart';
import 'package:trueledger/core/providers/locale_provider.dart';

Future<void> main() async {
  if (kIsWeb) {
    usePathUrlStrategy();
  }
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('te', null);
  await initializeDateFormatting('en', null);

  // 1. Initial Desktop & Web Setup
  if (kIsWeb) {
    // Web support via sqlite3.wasm
    databaseFactory = databaseFactoryFfiWeb;
  } else if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
    // Desktop: Use sqlite3_flutter_libs (unencrypted)
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  // 2. Load basic config (Shared Prefs)`
  final prefs = await SharedPreferences.getInstance();

  // 3. Set global theme from prefs
  final String? themePref = prefs.getString('theme_mode');
  if (themePref == 'light') {
    themeNotifier.value = ThemeMode.light;
  } else if (themePref == 'dark') {
    themeNotifier.value = ThemeMode.dark;
  }

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: const TrueLedgerApp(),
    ),
  );
}

// Global theme notifier (Keeping for now to avoid breaking existing toggle logic)
final ValueNotifier<ThemeMode> themeNotifier = ValueNotifier(ThemeMode.system);

class TrueLedgerApp extends ConsumerWidget {
  const TrueLedgerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Start the reactive coordinator for daily digest notifications
    ref.watch(dailyDigestCoordinatorProvider);
    final locale = ref.watch(localeProvider);

    // Sync Intl default locale
    Intl.defaultLocale = locale.languageCode;

    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeNotifier,
      builder: (_, mode, __) {
        return MaterialApp(
          title: 'TrueLedger',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: mode,
          locale: locale,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('en', ''),
            Locale('te', ''),
          ],
          onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
          scrollBehavior: const MaterialScrollBehavior().copyWith(
            dragDevices: {
              PointerDeviceKind.mouse,
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.trackpad
            },
          ),
          builder: (context, child) {
            return PrivacyGuard(child: child!);
          },
          home: const StartupScreen(),
        );
      },
    );
  }
}
