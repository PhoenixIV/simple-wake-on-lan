class DeviceTypes {
  static const generic = 'generic';
  static const server = 'server';
  static const desktop = 'desktop';
  static const laptop = 'laptop';
  static const printer = 'printer';
  static const network = 'network';
  static const router = 'router';
  static const iot = 'iot';
  static const tv = 'tv';
  static const mobile = 'mobile';

  static const defaultType = generic;
  static const values = {
    generic,
    server,
    desktop,
    laptop,
    printer,
    network,
    router,
    iot,
    tv,
    mobile,
  };

  static String normalize(String? value) {
    if (value == 'other') return generic;
    return values.contains(value) ? value! : defaultType;
  }
}
