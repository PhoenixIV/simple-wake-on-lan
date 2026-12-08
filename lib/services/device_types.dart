class DeviceTypes {
  static const server = 'server';
  static const desktop = 'desktop';
  static const laptop = 'laptop';
  static const printer = 'printer';
  static const network = 'network';
  static const iot = 'iot';
  static const tv = 'tv';
  static const mobile = 'mobile';
  static const other = 'other';

  static const defaultType = desktop;
  static const values = {
    server,
    desktop,
    laptop,
    printer,
    network,
    iot,
    tv,
    mobile,
    other,
  };

  static String normalize(String? value) =>
      values.contains(value) ? value! : defaultType;
}
