import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';
import 'package:simple_wake_on_lan/services/mac_mdns.dart';
import 'package:simple_wake_on_lan/services/mac_netlink.dart';
import 'package:simple_wake_on_lan/services/mac_snmp.dart';
import 'package:test/test.dart';

class FakeMdnsClient extends MDnsClient {
  bool stopped = false;

  @override
  Future<void> start(
      {InternetAddress? listenAddress,
      NetworkInterfacesFactory? interfacesFactory,
      int mDnsPort = 5353,
      InternetAddress? mDnsAddress}) async {}

  @override
  void stop() => stopped = true;

  @override
  Stream<T> lookup<T extends ResourceRecord>(ResourceRecordQuery query,
      {Duration timeout = const Duration(seconds: 5)}) {
    final name = query.fullyQualifiedName;
    final now = DateTime.now().millisecondsSinceEpoch + 10000;
    final records = <ResourceRecord>[];
    if (name == '_airplay._tcp.local' && T == PtrResourceRecord) {
      records.add(PtrResourceRecord(name, now,
          domainName: 'Living room._airplay._tcp.local'));
    } else if (name == 'Living room._airplay._tcp.local' &&
        T == SrvResourceRecord) {
      records.add(SrvResourceRecord(name, now,
          target: 'speaker.local', port: 7000, priority: 0, weight: 0));
    } else if (name == 'Living room._airplay._tcp.local' &&
        T == TxtResourceRecord) {
      records.add(
          TxtResourceRecord(name, now, text: 'deviceid=12:34:56:78:9A:BC\n'));
    } else if (name == 'speaker.local' && T == IPAddressResourceRecord) {
      records.add(IPAddressResourceRecord(name, now,
          address: InternetAddress('192.168.1.48')));
    }
    return Stream.fromIterable(records.cast<T>());
  }
}

List<int> snmpResponse(List<int> request, List<int> value) {
  final reply = List<int>.from(request);
  final pdu = reply.indexOf(0xa0);
  reply[pdu] = 0xa2;
  var offset = pdu + 2;
  for (var i = 0; i < 3; i++) {
    offset += 2 + reply[offset + 1];
  }
  final list = offset;
  final binding = list + 2;
  final extra = value.length - 2;
  reply[1] += extra;
  reply[pdu + 1] += extra;
  reply[list + 1] += extra;
  reply[binding + 1] += extra;
  reply.replaceRange(reply.length - 2, reply.length, value);
  return reply;
}

void main() {
  test('mDNS extracts only valid advertised identifiers', () {
    expect(macFromAirplayRecord('model=tv\ndeviceid=12:34:56:78:9A:BC\n'),
        '12:34:56:78:9a:bc');
    expect(macFromRaopName('123456789ABC@Speaker._raop._tcp.local'),
        '12:34:56:78:9a:bc');
    expect(macFromAirplayRecord('deviceid=00:00:00:00:00:00'), isNull);
    expect(macFromAirplayRecord('deviceid=ff:ff:ff:ff:ff:ff'), isNull);
    expect(macFromRaopName('not-a-mac@Speaker'), isNull);
  });

  test('mDNS resolves advertised service to its address and cleans up',
      () async {
    final client = FakeMdnsClient();
    final devices =
        await findMdnsMacs('192.168.1.1', mdnsClient: client).toList();
    expect(devices.single.ipAddress, '192.168.1.48');
    expect(devices.single.macAddress, '12:34:56:78:9a:bc');
    expect(client.stopped, isTrue);
  });

  test('SNMP maps IP to interface before obtaining MAC', () async {
    final responder =
        await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    var count = 0;
    responder.listen((event) {
      if (event != RawSocketEvent.read) return;
      final packet = responder.receive();
      if (packet == null) return;
      count++;
      final value =
          count == 1 ? [2, 1, 7] : [4, 6, 0x12, 0x34, 0x56, 0x78, 0x9a, 0xbc];
      responder.send(
          snmpResponse(packet.data, value), packet.address, packet.port);
    });
    try {
      final devices = await findSnmpMacs('127.0.0.1', ['127.0.0.1'],
              port: responder.port, wait: const Duration(milliseconds: 300))
          .toList();
      expect(count, 2);
      expect(devices.single.macAddress, '12:34:56:78:9a:bc');
    } finally {
      responder.close();
    }
  });

  test('SNMP rejects wrong request IDs, OIDs and truncated replies', () {
    final oid = [1, 3, 6, 1, 2, 1, 4, 20, 1, 2, 192, 168, 1, 1];
    final reply = snmpResponse(buildSnmpGet(123, oid), [2, 1, 7]);
    expect(parseSnmpReply(reply, 123, oid, 2), [7]);
    expect(parseSnmpReply(reply, 124, oid, 2), isNull);
    expect(parseSnmpReply(reply, 123, [...oid.take(oid.length - 1), 2], 2),
        isNull);
    expect(parseSnmpReply(reply.sublist(0, reply.length - 1), 123, oid, 2),
        isNull);
  });

  test('native neighbor probe completes with explicit status', () async {
    final result = await readNetlinkNeighbors();
    expect(result.status, isNotEmpty);
    if (Platform.isLinux) {
      expect(result.status, 'available');
    }
  });
}
