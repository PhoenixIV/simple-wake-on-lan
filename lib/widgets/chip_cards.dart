import 'package:adaptive_theme/adaptive_theme.dart';
import 'package:material_ui/material_ui.dart';
import '../constants.dart';

class CustomChoiceChip<T> {
  const CustomChoiceChip({this.label, this.icon, required this.value});

  final String? label;
  final IconData? icon;
  final T value;
}

class ThemeSwitcher extends StatelessWidget {
  const ThemeSwitcher({super.key});

  @override
  Widget build(BuildContext context) {
    List<CustomChoiceChip<AdaptiveThemeMode>> chipsTheme =
        AppConstants().getChipsTheme(context: context);
    return ValueListenableBuilder(
      valueListenable: AdaptiveTheme.of(context).modeChangeNotifier,
      builder: (_, mode, child) {
        return SizedBox(
          width: double.infinity,
          child: SegmentedButton<AdaptiveThemeMode>(
            showSelectedIcon: false,
            segments: [
              for (final chip in chipsTheme)
                ButtonSegment<AdaptiveThemeMode>(
                  value: chip.value,
                  icon: chip.icon != null ? Icon(chip.icon) : null,
                  label: chip.label != null
                      ? Text(chip.label!, overflow: TextOverflow.ellipsis)
                      : null,
                ),
            ],
            selected: {mode},
            onSelectionChanged: (selection) =>
                AdaptiveTheme.of(context).setThemeMode(selection.first),
          ),
        );
      },
    );
  }
}

Widget getIconChip({dynamic name = String}) {
  return IntrinsicWidth(
    child: Row(
      children: [
        Text(name),
        const SizedBox(width: 10.0),
        const Icon(Icons.check_circle_outline)
      ],
    ),
  );
}
