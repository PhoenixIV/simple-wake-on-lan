import 'package:flutter/widgets.dart';

/// Debug-only locale override. Kept in memory so it resets when the app closes.
final ValueNotifier<Locale?> debugLocale = ValueNotifier<Locale?>(null);
