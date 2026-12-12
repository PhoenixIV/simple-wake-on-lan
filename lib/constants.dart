import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rich_text_controller/rich_text_controller.dart';
import 'package:simple_wake_on_lan/widgets/chip_cards.dart';
import 'package:simple_wake_on_lan/l10n/app_localizations.dart';
import 'services/device_types.dart';

class AppConstants {
  /// Navigation Bar Icons
  static const homeIcon = Icons.home;
  static const settingsIcon = Icons.settings;
  static const aboutIcon = Icons.info;

  /// HomePage Elements
  static const wakeUp = Icons.power_settings_new_outlined;
  static const edit = Icons.mode_edit_outline_outlined;
  static const macText = 'MAC';
  static const ipText = 'IP';
  static const add = Icon(Icons.add);
  static const sort = Icon(Icons.sort);

  // Home status refresh interval.
  static const homeStatusInterval = 12;

  // Wake Up Dialog Elements
  static const errorMessageColor = Colors.red;
  static const successMessageColor = Colors.green;
  static const infoMessageColor = Colors.black;

  // Discover Page Elements
  static const addCustomDeviceType = DeviceTypes.defaultType;

  // Form Elements
  static const formIcon = Icons.done_rounded;
  static const nameValidationRegex = r'^.{1,100}$';
  static const ipValidationRegex =
      r'^((25[0-5]|(2[0-4]|1\d|[1-9]|)\d)\.?\b){4}$';
  static const ipSubStringValidationRegex =
      r'^(?:(?:25[0-5]|2[0-4][0-9]|[01]?[0-9]{1,2})\.){0,3}(?:(?:25[0-5]|2[0-4][0-9]|[01]?[0-9]{1,2}))?$';
  static const macValidationRegex =
      r'^(?:[0-9A-Fa-f]{12}|[0-9A-Fa-f]{2}([-:])(?:[0-9A-Fa-f]{2}\1){4}[0-9A-Fa-f]{2}|[0-9A-Fa-f]{4}(?:\.[0-9A-Fa-f]{4}){2})$';
  static const macSubStringValidationRegex =
      r'^(?:[0-9A-Fa-f]{2}(?:([-:])|$)){0,5}[0-9A-Fa-f]{0,2}$';

  /// SecureOn passwords share the MAC format: six hex pairs.
  static const secureOnValidationRegex = macValidationRegex;
  static const portValidationRegex =
      r'^([0-9]{1,4}|[1-5][0-9]{4}|6[0-4][0-9]{3}|65[0-4][0-9]{2}|655[0-2][0-9]|6553[0-5])$';
  static const formWrongFormatIcon = Icons.assignment_outlined;
  static const formInvalidArgument = Icons.cancel_outlined;

  // replacement patterns for the rich text controllers of mac and ip address
  List<MatchTargetItem> get macPattern => [
        MatchTargetItem(
            regex: RegExp(r"[:-]"),
            style: const TextStyle(
                color: Colors.grey, fontWeight: FontWeight.bold))
      ];

  List<MatchTargetItem> get ipPattern => [
        MatchTargetItem(
            regex: RegExp(r"\."),
            style: const TextStyle(
                color: Colors.grey, fontWeight: FontWeight.bold))
      ];

  // WOL Port Chips
  List<CustomChoiceChip<int>> getChipsWolPorts({BuildContext? context}) {
    final List<CustomChoiceChip<int>> chipsWolPorts = <CustomChoiceChip<int>>[
      const CustomChoiceChip(value: 7),
      const CustomChoiceChip(value: 9),
    ];
    if (context != null) {
      return chipsWolPorts
          .map((e) => CustomChoiceChip<int>(
              label: AppLocalizations.of(context)!.formPort(e.value),
              value: e.value))
          .toList();
    } else {
      return chipsWolPorts;
    }
  }

  // Icon chips
  List<CustomChoiceChip<String>> getChipsDeviceTypes({BuildContext? context}) {
    return <CustomChoiceChip<String>>[
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceGeneric
              : null,
          icon: Icons.device_hub,
          value: DeviceTypes.generic),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceServer
              : null,
          icon: Icons.storage_rounded,
          value: DeviceTypes.server),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceDesktop
              : null,
          icon: Icons.desktop_mac_rounded,
          value: DeviceTypes.desktop),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceLaptop
              : null,
          icon: Icons.laptop_mac,
          value: DeviceTypes.laptop),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoicePrinter
              : null,
          icon: Icons.print_rounded,
          value: DeviceTypes.printer),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceNetwork
              : null,
          icon: Icons.lan_rounded,
          value: DeviceTypes.network),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceRouter
              : null,
          icon: Icons.router_rounded,
          value: DeviceTypes.router),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceIOT
              : null,
          icon: Icons.smart_toy,
          value: DeviceTypes.iot),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceTv
              : null,
          icon: Icons.tv_rounded,
          value: DeviceTypes.tv),
      CustomChoiceChip(
          label: context != null
              ? AppLocalizations.of(context)!.deviceChoiceMobile
              : null,
          icon: Icons.phone_iphone,
          value: DeviceTypes.mobile),
    ];
  }

  // Theme Chips
  List<CustomChoiceChip<AdaptiveThemeMode>> getChipsTheme(
      {required BuildContext context}) {
    return <CustomChoiceChip<AdaptiveThemeMode>>[
      CustomChoiceChip(
          label: AppLocalizations.of(context)!.settingsThemeSelectorSystem,
          icon: Icons.brightness_4_rounded,
          value: AdaptiveThemeMode.system),
      CustomChoiceChip(
          label: AppLocalizations.of(context)!.settingsThemeSelectorLight,
          icon: Icons.brightness_5_rounded,
          value: AdaptiveThemeMode.light),
      CustomChoiceChip(
          label: AppLocalizations.of(context)!.settingsThemeSelectorDark,
          icon: Icons.brightness_2_rounded,
          value: AdaptiveThemeMode.dark)
    ];
  }

  /// SettingsPage Elements
  static const warningIcon = Icons.warning;
  static const checkIcon = Icons.check;
  static const denyIcon = Icons.close;

  /// AboutPage Elements
  static const sourceCodeIcon = Icons.code;
  static const licenseIcon = Icons.article;
  static const sourceCodeLink =
      'https://github.com/herzhenr/simple-wake-on-lan';

  /// Other
  static const screenPadding =
      EdgeInsets.only(left: 20, right: 20, top: 0, bottom: 0);
  static const screenPaddingScrollView =
      EdgeInsets.only(left: 20, right: 20, top: 0, bottom: 80);
  static BorderRadius borderRadius = BorderRadius.circular(10);
}
