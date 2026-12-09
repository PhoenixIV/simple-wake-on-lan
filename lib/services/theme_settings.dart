import 'package:dynamic_color/dynamic_color.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _useWallpaperColorsKey = 'useWallpaperColors';

/// The wallpaper-derived schemes, resolved once before the first frame; null
/// on devices without Material You (before Android 12).
ColorScheme? lightWallpaperScheme;
ColorScheme? darkWallpaperScheme;

bool useWallpaperColors = true;

/// Settings hides the switch when there is nothing to switch to.
bool get wallpaperColorsSupported => lightWallpaperScheme != null;

Future<void> loadThemeSettings() async {
  final preferences = await SharedPreferences.getInstance();
  useWallpaperColors = preferences.getBool(_useWallpaperColorsKey) ?? true;

  try {
    final palette = await DynamicColorPlugin.getCorePalette();
    lightWallpaperScheme = palette?.toColorScheme();
    darkWallpaperScheme = palette?.toColorScheme(brightness: Brightness.dark);
  } catch (_) {
    // No plugin (tests, desktop) or no palette: the default theme applies.
  }
}

Future<void> saveUseWallpaperColors(bool value) async {
  useWallpaperColors = value;
  final preferences = await SharedPreferences.getInstance();
  await preferences.setBool(_useWallpaperColorsKey, value);
}

/// The themes the app runs with: the wallpaper palette when available and
/// enabled, Flutter's default Material 3 palette otherwise.
ThemeData appLightTheme(bool wallpaperOn) => ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: wallpaperOn ? lightWallpaperScheme : null,
    );

ThemeData appDarkTheme(bool wallpaperOn) => ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: wallpaperOn ? darkWallpaperScheme : null,
    );
