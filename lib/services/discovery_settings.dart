import 'package:shared_preferences/shared_preferences.dart';

class DiscoverySettings {
  static const _thoroughDiscoveryKey = 'thoroughDiscovery';

  static Future<bool> getThoroughDiscovery() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_thoroughDiscoveryKey) ?? false;
  }

  static Future<bool> setThoroughDiscovery(bool value) async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.setBool(_thoroughDiscoveryKey, value);
  }
}
