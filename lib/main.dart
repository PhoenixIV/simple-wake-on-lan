import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';
import 'package:simple_wake_on_lan/services/database.dart';
import 'package:simple_wake_on_lan/services/home_widget_sync.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'package:simple_wake_on_lan/screens/about/about.dart';
import 'package:simple_wake_on_lan/screens/home/home.dart';
import 'package:simple_wake_on_lan/screens/settings/settings.dart';
import 'package:simple_wake_on_lan/services/theme_settings.dart';
import 'package:simple_wake_on_lan/services/debug_settings.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await loadThemeSettings();

  if (defaultTargetPlatform == TargetPlatform.android) {
    HomeWidget.registerInteractivityCallback(widgetBackgroundCallback);
    // Refresh the widget with whatever is stored (e.g. after an app update).
    DeviceStorage().loadDevices().then(syncDevicesToWidget).catchError((_) {});
  }

  // Get saved theme mode
  final savedThemeMode = await AdaptiveTheme.getThemeMode();

  // Get package info
  PackageInfo packageInfo = await PackageInfo.fromPlatform();

  runApp(MyApp(savedThemeMode: savedThemeMode, packageInfo: packageInfo));
}

class MyApp extends StatelessWidget {
  final AdaptiveThemeMode? savedThemeMode;
  final PackageInfo packageInfo;
  const MyApp(
      {super.key, required this.savedThemeMode, required this.packageInfo});

  @override
  Widget build(BuildContext context) {
    return AdaptiveTheme(
      light: appLightTheme(useWallpaperColors),
      dark: appDarkTheme(useWallpaperColors),
      initial: savedThemeMode ?? AdaptiveThemeMode.system,
      builder: (ThemeData light, ThemeData dark) =>
          ValueListenableBuilder<Locale?>(
        valueListenable: debugLocale,
        builder: (context, locale, _) => MaterialApp(
          navigatorObservers: [homeRouteObserver],
          locale: kDebugMode ? locale : null,
          onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          theme: light,
          darkTheme: dark,
          home: MyHomePage(
            packageInfo: packageInfo,
          ),
        ),
      ),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.packageInfo});
  final PackageInfo packageInfo;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  // current selected navigation index
  int selectedNavigationIndex = 0;

  // values from homePage which should be stored in memory while the app is running
  SortingOrder selectedMenu = SortingOrder.alphabetical;
  late List<bool> deviceTypesValues = List<bool>.filled(
      AppConstants().getChipsDeviceTypes().length, true,
      growable: false);

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surfaceVariant;
    final iconBrightness =
        ThemeData.estimateBrightnessForColor(surface) == Brightness.dark
            ? Brightness.light
            : Brightness.dark;
    final screens = [
      HomePage(
          title: AppLocalizations.of(context)!.homePageTitle,
          onSelectedMenuChange: (SortingOrder order) {
            setState(() {
              selectedMenu = order;
            });
          },
          selectedMenu: selectedMenu,
          onSelectedDeviceTypesChange: (List<bool> values) {
            setState(() {
              deviceTypesValues = values;
            });
          },
          deviceTypesValues: deviceTypesValues),
      SettingsPage(title: AppLocalizations.of(context)!.settingsPageTitle),
      AboutPage(
          title: AppLocalizations.of(context)!.aboutPageTitle,
          packageInfo: widget.packageInfo),
    ];
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: surface,
        statusBarIconBrightness: iconBrightness,
        statusBarBrightness: iconBrightness == Brightness.light
            ? Brightness.dark
            : Brightness.light,
        systemNavigationBarIconBrightness: iconBrightness,
      ),
      child: Scaffold(
        body: screens[selectedNavigationIndex],
        bottomNavigationBar: NavigationBar(
          onDestinationSelected: (int index) {
            setState(() {
              selectedNavigationIndex = index;
            });
          },
          selectedIndex: selectedNavigationIndex,
          labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
          destinations: [
            NavigationDestination(
                icon: const Icon(AppConstants.homeIcon),
                label: AppLocalizations.of(context)!.homePageLabel),
            NavigationDestination(
                icon: const Icon(
                  AppConstants.settingsIcon,
                ),
                label: AppLocalizations.of(context)!.settingsPageTitle),
            NavigationDestination(
                icon: const Icon(
                  AppConstants.aboutIcon,
                ),
                label: AppLocalizations.of(context)!.aboutPageTitle),
          ],
        ),
      ),
    );
  }
}
