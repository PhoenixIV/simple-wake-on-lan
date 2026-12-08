// import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:simple_wake_on_lan/constants.dart';
import 'dart:io';
import '../../services/database.dart';
import '../../services/data.dart';
import '../../services/debug_settings.dart';
import '../../services/discovery_settings.dart';
import '../../services/theme_settings.dart';
import '../../widgets/chip_cards.dart';
import '../../widgets/layout_elements.dart';
import '../../widgets/universal_ui_components.dart';
import 'data_ops.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.title});

  final String title;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int? themeValue = 1;
  bool colors = true;
  bool? thoroughDiscovery;
  bool savingThoroughDiscovery = false;

  DeviceStorage deviceStorage = DeviceStorage();

  bool get supportsThoroughDiscovery =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  @override
  void initState() {
    super.initState();
    if (supportsThoroughDiscovery) {
      loadThoroughDiscovery();
    }
  }

  Future<void> loadThoroughDiscovery() async {
    try {
      final value = await DiscoverySettings.getThoroughDiscovery();
      if (mounted) setState(() => thoroughDiscovery = value);
    } catch (_) {
      if (mounted) {
        showDataError(AppLocalizations.of(context)!.settingsDataReadErrorText);
      }
    }
  }

  Future<void> updateThoroughDiscovery(bool value) async {
    setState(() => savingThoroughDiscovery = true);
    try {
      final saved = await DiscoverySettings.setThoroughDiscovery(value);
      if (!saved) throw StateError('Could not save setting');
      if (mounted) setState(() => thoroughDiscovery = value);
    } catch (_) {
      if (mounted) {
        showDataError(AppLocalizations.of(context)!.settingsDataWriteErrorText);
      }
    } finally {
      if (mounted) setState(() => savingThoroughDiscovery = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
      ),
      body: ListView(
        padding: AppConstants.screenPadding,
        children: [
          TextTitle(
            title: AppLocalizations.of(context)!.settingsAppearanceTitle,
            children: [
              // TextSubtitle can't be used as it is a Stateless widget and getThemeSelector() is Stateful when the theme changes
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(AppLocalizations.of(context)!.settingsThemeSelectorTitle,
                      style: Theme.of(context).textTheme.titleMedium),
                  const ThemeSwitcher() //getThemeSelector()
                ],
              ),

              if (wallpaperColorsSupported)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                      AppLocalizations.of(context)!.settingsWallpaperColors),
                  subtitle: Text(AppLocalizations.of(context)!
                      .settingsWallpaperColorsDescription),
                  value: useWallpaperColors,
                  onChanged: (bool value) async {
                    await saveUseWallpaperColors(value);
                    if (!mounted) return;
                    AdaptiveTheme.of(context).setTheme(
                      light: appLightTheme(value),
                      dark: appDarkTheme(value),
                    );
                    setState(() {});
                  },
                ),
            ],
          ),
          if (supportsThoroughDiscovery)
            TextTitle(
              title: AppLocalizations.of(context)!.settingsDiscoveryTitle,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                      AppLocalizations.of(context)!.settingsThoroughDiscovery),
                  subtitle: Text(AppLocalizations.of(context)!
                      .settingsThoroughDiscoveryDescription),
                  value: thoroughDiscovery ?? false,
                  onChanged:
                      thoroughDiscovery == null || savingThoroughDiscovery
                          ? null
                          : updateThoroughDiscovery,
                ),
              ],
            ),
          if (kDebugMode)
            TextTitle(
              title: 'Debug',
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Language (resets on app close)',
                        style: Theme.of(context).textTheme.titleMedium),
                    ValueListenableBuilder<Locale?>(
                      valueListenable: debugLocale,
                      builder: (context, locale, _) => DropdownButton<Locale?>(
                        value: locale,
                        items: [
                          const DropdownMenuItem<Locale?>(
                              value: null, child: Text('System default')),
                          for (final l in AppLocalizations.supportedLocales)
                            DropdownMenuItem<Locale?>(
                                value: l, child: Text(l.toLanguageTag())),
                        ],
                        onChanged: (value) => debugLocale.value = value,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          TextTitle(
              title: AppLocalizations.of(context)!.settingsAppDataTitle,
              children: [
                SpacedRow(
                  children: [
                    IconTextButton(
                      text: AppLocalizations.of(context)!.settingsExport,
                      icon: Icons.arrow_upward_outlined,
                      onPressed: exportJsonFile,
                    ),
                    IconTextButton(
                      text: AppLocalizations.of(context)!.settingsImport,
                      icon: Icons.arrow_downward_outlined,
                      onPressed: importJsonFile,
                    ),
                  ],
                ),
                Row(
                  children: [
                    IconTextButton(
                        text: AppLocalizations.of(context)!.settingsReset,
                        icon: Icons.delete_forever_outlined,
                        onPressed: () {
                          buildResetDialog(context);
                        }),
                  ],
                ),
              ]),
        ],
      ),
    );
    // This trailing comma makes auto-formatting nicer for build methods.
  }

  Future<dynamic> buildResetDialog(BuildContext context) {
    return showDialog(
        context: context,
        builder: (BuildContext context) {
          return customDualChoiceAlertdialog(
              title: AppLocalizations.of(context)!.settingsReset,
              icon: AppConstants.warningIcon,
              iconColor: Theme.of(context).colorScheme.error,
              child:
                  Text(AppLocalizations.of(context)!.settingsResetDialogText),
              leftText: AppLocalizations.of(context)!.cancel,
              leftOnPressed: () => Navigator.pop(context),
              rightText:
                  AppLocalizations.of(context)!.settingsResetDialogButton,
              rightOnPressed: () async {
                Navigator.pop(context);
                try {
                  await deviceStorage.deleteAllDevices();
                } catch (_) {
                  if (mounted) {
                    showDataError(AppLocalizations.of(this.context)!
                        .settingsDataWriteErrorText);
                  }
                }
              },
              rightColor: Theme.of(context).colorScheme.error);
        });
  }

  void showDataError(String message) {
    if (!mounted) return;
    showDialog(
        context: context,
        builder: (BuildContext context) {
          return customDualChoiceAlertdialog(
            title:
                AppLocalizations.of(context)!.settingsDataOperationErrorTitle,
            iconColor: Theme.of(context).colorScheme.error,
            child: Text(message),
            icon: AppConstants.warningIcon,
            rightText: AppLocalizations.of(context)!.ok,
            rightOnPressed: () => Navigator.pop(context),
          );
        });
  }

  Future<void> exportJsonFile() async {
    try {
      await shareJsonFile();
    } catch (_) {
      if (mounted) {
        showDataError(
            AppLocalizations.of(context)!.settingsDataExportErrorText);
      }
    }
  }

  // get the file form the user and show an alert dialog
  Future<void> importJsonFile() async {
    File? file;
    try {
      file = await getJsonFile();
    } catch (_) {
      if (mounted) {
        showDataError(AppLocalizations.of(context)!.settingsDataReadErrorText);
      }
      return;
    }
    late List<StorageDevice> importedDevices;
    if (file != null) {
      String fileExt = file.path.split('.').last;
      if (fileExt != 'json') {
        if (!mounted) return;
        showDialog(
            context: context,
            builder: (BuildContext context) {
              return customDualChoiceAlertdialog(
                title: AppLocalizations.of(context)!
                    .settingsResetDialogWrongFormatTitle,
                iconColor: Theme.of(context).colorScheme.error,
                child: Text(AppLocalizations.of(context)!
                    .settingsResetDialogWrongFormatText(fileExt)),
                icon: AppConstants.warningIcon,
                rightText: AppLocalizations.of(context)!.ok,
                rightOnPressed: () => Navigator.pop(context),
              );
            });
        return;
      }
      try {
        final fileContents = await file.readAsString();
        importedDevices = DeviceStorage.parseDevices(fileContents);
      } on FormatException {
        if (context.mounted) {
          showDialog(
              context: context,
              builder: (BuildContext context) {
                return customDualChoiceAlertdialog(
                  title: AppLocalizations.of(context)!
                      .settingsResetDialogWrongJsonFormatTitle,
                  iconColor: Theme.of(context).colorScheme.error,
                  child: Text(AppLocalizations.of(context)!
                      .settingsResetDialogWrongJsonFormatText),
                  icon: AppConstants.warningIcon,
                  rightText: AppLocalizations.of(context)!.ok,
                  rightOnPressed: () => Navigator.pop(context),
                );
              });
        }
        return;
      } catch (_) {
        if (mounted) {
          showDataError(
              AppLocalizations.of(context)!.settingsDataReadErrorText);
        }
        return;
      }
      if (context.mounted) {
        showDialog(
            context: context,
            builder: (BuildContext context) {
              return customDualChoiceAlertdialog(
                title: AppLocalizations.of(context)!.genericWarning,
                icon: AppConstants.warningIcon,
                iconColor: Theme.of(context).colorScheme.error,
                child: Text(AppLocalizations.of(context)!
                    .settingsResetDialogConfirmText),
                leftText: AppLocalizations.of(context)!.cancel,
                leftOnPressed: () => Navigator.pop(context),
                rightText: AppLocalizations.of(context)!
                    .settingsResetDialogConfirmButton,
                rightOnPressed: () async {
                  Navigator.pop(context);
                  try {
                    await deviceStorage.saveDevices(importedDevices);
                  } catch (_) {
                    if (mounted) {
                      showDataError(AppLocalizations.of(this.context)!
                          .settingsDataWriteErrorText);
                    }
                  }
                },
              );
            });
      }
    }
  }

  // Widget getThemeSelector() {
  //   List<CustomChoiceChip<AdaptiveThemeMode>> chipsTheme =
  //       AppConstants().getChipsTheme(context: context);
  //
  //   return ValueListenableBuilder(
  //     valueListenable: AdaptiveTheme.of(context).modeChangeNotifier,
  //     builder: (_, mode, child) {
  //       // update your UI
  //       return Wrap(
  //           spacing: 5.0,
  //           children: List<Widget>.generate(chipsTheme.length, (index) {
  //             String? label = chipsTheme[index].label;
  //             return ChoiceChip(
  //               label: Row(
  //                 children: [
  //                   if (label != null) Text(label),
  //                   //if (icon != null) const SizedBox(width: 10.0),
  //                   //if (icon != null) Icon(icon),
  //                 ],
  //               ),
  //               selected: mode == chipsTheme[index].value,
  //               onSelected: (bool selected) {
  //                 // setState(() {
  //                 //   themeValue = index; //selected ? index : null;
  //                 // });
  //                 AdaptiveTheme.of(context)
  //                     .setThemeMode(chipsTheme[index].value);
  //               },
  //             );
  //           }));
  //     },
  //   );
  // }

  // final MaterialStateProperty<Icon?> thumbIcon =
  //     MaterialStateProperty.resolveWith<Icon?>(
  //   (Set<MaterialState> states) {
  //     // Thumb icon when the switch is selected.
  //     if (states.contains(MaterialState.selected)) {
  //       return const Icon(AppConstants.checkIcon);
  //     }
  //     return const Icon(AppConstants.denyIcon);
  //   },
  // );
}
