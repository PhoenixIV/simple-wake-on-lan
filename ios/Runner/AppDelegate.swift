import UIKit
import Flutter
import Darwin
import CoreFoundation

@UIApplicationMain
@objc class AppDelegate: FlutterAppDelegate {
  private var ipv4ProbeChannel: IPv4ProbeChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    if let controller = window?.rootViewController as? FlutterViewController {
      ipv4ProbeChannel = IPv4ProbeChannel(messenger: controller.binaryMessenger)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

// All probe state and Flutter callbacks are confined to the main queue.
private final class IPv4ProbeChannel {
  private enum WiFiDecision {
    case allowed(UInt32)
    case excluded
    case failure(FlutterError)
  }

  private final class Probe {
    let result: FlutterResult
    let socket: Int32
    let destination: in_addr
    let payload: [UInt8]
    let reader: DispatchSourceRead
    let timer: DispatchSourceTimer

    init(result: @escaping FlutterResult, socket: Int32, destination: in_addr,
         payload: [UInt8], reader: DispatchSourceRead, timer: DispatchSourceTimer) {
      self.result = result
      self.socket = socket
      self.destination = destination
      self.payload = payload
      self.reader = reader
      self.timer = timer
    }
  }

  private let channel: FlutterMethodChannel
  private var probes: [Int64: Probe] = [:]
  private var pendingCancellations: Set<Int64> = []
  private var recentlyFinished: Set<Int64> = []
  private var finishedOrder: [Int64] = []
  private let maxProbes = 64
  private let maxPendingCancellations = 4096
  private let timeoutMilliseconds = 3000

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "simple_wake_on_lan/icmp", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      DispatchQueue.main.async {
        guard let self = self else {
          result(FlutterError(code: "unavailable", message: "ICMP service is unavailable", details: nil))
          return
        }
        self.handle(call, result: result)
      }
    }
  }

  deinit {
    let active = Array(probes.values)
    let methodChannel = channel
    DispatchQueue.main.async {
      methodChannel.setMethodCallHandler(nil)
      for probe in active {
        probe.timer.cancel()
        probe.reader.cancel()
        probe.result(false)
      }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "probe" || call.method == "cancel" else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard let args = call.arguments as? [String: Any],
          let number = args["id"] as? NSNumber,
          CFGetTypeID(number) != CFBooleanGetTypeID(),
          !["f", "d"].contains(String(cString: number.objCType)) else {
      result(FlutterError(code: "invalid_arguments", message: "id must be an integer", details: nil))
      return
    }
    let id = number.int64Value
    if call.method == "cancel" {
      if probes[id] != nil {
        finish(id, value: false)
      } else if !recentlyFinished.contains(id) && !pendingCancellations.contains(id) {
        guard pendingCancellations.count < maxPendingCancellations else {
          result(FlutterError(code: "capacity", message: "Too many cancellations awaiting probes", details: nil))
          return
        }
        pendingCancellations.insert(id)
      }
      result(true)
      return
    }
    guard let address = args["address"] as? String, address.utf8.count <= 15,
          !address.utf8.contains(0) else {
      result(FlutterError(code: "invalid_arguments", message: "address must be a numeric IPv4 address", details: nil))
      return
    }
    var destination = in_addr()
    guard address.withCString({ inet_pton(AF_INET, $0, &destination) }) == 1 else {
      result(FlutterError(code: "invalid_arguments", message: "address must be a numeric IPv4 address", details: nil))
      return
    }
    let hostAddress = UInt32(bigEndian: destination.s_addr)
    guard probes[id] == nil, !recentlyFinished.contains(id) else {
      result(FlutterError(code: "duplicate_request", message: "id has already been used", details: nil))
      return
    }
    if pendingCancellations.remove(id) != nil {
      recordFinished(id)
      result(false)
      return
    }
    guard probes.count < maxProbes else {
      result(FlutterError(code: "capacity", message: "Too many active ICMP probes", details: nil))
      return
    }
    switch wifiDecision(destination: hostAddress) {
    case .allowed(let interfaceIndex):
      start(id: id, destination: destination, interfaceIndex: interfaceIndex, result: result)
    case .excluded:
      recordFinished(id)
      result(false)
    case .failure(let error):
      recordFinished(id)
      result(error)
    }
  }

  private func wifiDecision(destination: UInt32) -> WiFiDecision {
    var interfaces: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&interfaces) == 0 else {
      return .failure(systemError("getifaddrs", errno))
    }
    defer { if let interfaces = interfaces { freeifaddrs(interfaces) } }

    var found = false
    var local = false
    var reserved = false
    var current = interfaces
    while let item = current {
      let interface = item.pointee
      current = interface.ifa_next
      guard let name = interface.ifa_name, String(cString: name) == "en0",
            let address = interface.ifa_addr,
            address.pointee.sa_family == sa_family_t(AF_INET),
            interface.ifa_flags & UInt32(IFF_UP) != 0,
            interface.ifa_flags & UInt32(IFF_RUNNING) != 0 else { continue }
      guard address.pointee.sa_len >= 8, let mask = interface.ifa_netmask,
            mask.pointee.sa_len >= 4,
            mask.pointee.sa_family == 0 || mask.pointee.sa_family == sa_family_t(AF_INET) else {
        return .failure(networkUnavailable())
      }

      // BSD netmasks can be shorter than sockaddr_in; omitted trailing bytes are zero.
      func ipv4Bytes(_ pointer: UnsafeMutablePointer<sockaddr>, length: Int) -> UInt32 {
        let raw = UnsafeRawPointer(pointer)
        var value: UInt32 = 0
        for offset in 4..<8 {
          value = (value << 8) | (offset < length ? UInt32(raw.load(fromByteOffset: offset, as: UInt8.self)) : 0)
        }
        return value
      }
      let localAddress = ipv4Bytes(address, length: Int(address.pointee.sa_len))
      let netmask = ipv4Bytes(mask, length: Int(mask.pointee.sa_len))
      let hostMask = ~netmask
      guard netmask != 0, hostMask & (hostMask &+ 1) == 0 else {
        return .failure(networkUnavailable())
      }
      found = true
      let network = localAddress & netmask
      if destination & netmask == network {
        local = true
        // /31 has two point-to-point hosts; /32 has one host and no broadcast.
        if hostMask >= 3 && (destination == network || destination == (network | hostMask)) {
          reserved = true
        }
      }
    }
    guard found else { return .failure(networkUnavailable()) }
    let index = if_nametoindex("en0")
    guard index != 0 else { return .failure(networkUnavailable()) }
    guard local && !reserved, destination >> 24 != 0, destination >> 28 < 0xE else {
      return .excluded
    }
    return .allowed(index)
  }

  private func networkUnavailable() -> FlutterError {
    return FlutterError(code: "network_unavailable",
                        message: "An active Wi-Fi IPv4 interface and valid netmask are required", details: nil)
  }

  private func start(id: Int64, destination: in_addr, interfaceIndex: UInt32,
                     result: @escaping FlutterResult) {
    let fd = socket(AF_INET, SOCK_DGRAM, Int32(IPPROTO_ICMP))
    guard fd >= 0 else {
      let error = errno
      recordFinished(id)
      result(systemError("socket", error))
      return
    }
    let flags = fcntl(fd, F_GETFL, 0)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) >= 0 else {
      let error = errno
      close(fd)
      recordFinished(id)
      result(systemError("fcntl", error))
      return
    }
    var noSigPipe: Int32 = 1
    guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe,
                     socklen_t(MemoryLayout<Int32>.size)) == 0 else {
      let error = errno
      close(fd)
      recordFinished(id)
      result(systemError("setsockopt", error))
      return
    }
    var boundIndex = interfaceIndex
    guard setsockopt(fd, Int32(IPPROTO_IP), Int32(IP_BOUND_IF), &boundIndex,
                     socklen_t(MemoryLayout<UInt32>.size)) == 0 else {
      let error = errno
      close(fd)
      recordFinished(id)
      result(systemError("setsockopt IP_BOUND_IF", error))
      return
    }

    var uuid = UUID().uuid
    let payload = withUnsafeBytes(of: &uuid) { Array($0) }
    // Darwin's datagram ICMP socket may replace the identifier; the random
    // payload is the per-probe token and is checked in full on receipt.
    var packet: [UInt8] = [8, 0, 0, 0, 0, 0, 0, 1] + payload
    let sum = checksum(packet)
    packet[2] = UInt8(sum >> 8)
    packet[3] = UInt8(sum & 0xff)
    var target = sockaddr_in()
    target.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    target.sin_family = sa_family_t(AF_INET)
    target.sin_addr = destination
    let sent = packet.withUnsafeBytes { bytes in
      withUnsafePointer(to: &target) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          sendto(fd, bytes.baseAddress, bytes.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
      }
    }
    guard sent == packet.count else {
      let error = sent < 0 ? errno : EIO
      close(fd)
      recordFinished(id)
      result(probeFailure("sendto", error))
      return
    }

    let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    let timer = DispatchSource.makeTimerSource(queue: .main)
    probes[id] = Probe(result: result, socket: fd, destination: destination,
                       payload: payload, reader: reader, timer: timer)
    reader.setEventHandler { [weak self] in self?.receive(id) }
    reader.setCancelHandler { close(fd) }
    timer.setEventHandler { [weak self] in self?.finish(id, value: false) }
    timer.schedule(deadline: .now() + .milliseconds(timeoutMilliseconds))
    reader.resume()
    timer.resume()
  }

  private func receive(_ id: Int64) {
    guard let probe = probes[id] else { return }
    // Bound work per event so unrelated probes and cancellation remain responsive.
    for _ in 0..<32 {
      var bytes = [UInt8](repeating: 0, count: 65535)
      var source = sockaddr_in()
      var sourceLength = socklen_t(MemoryLayout<sockaddr_in>.size)
      let count = bytes.withUnsafeMutableBytes { buffer in
        withUnsafeMutablePointer(to: &source) { pointer in
          pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            recvfrom(probe.socket, buffer.baseAddress, buffer.count, 0, $0, &sourceLength)
          }
        }
      }
      if count < 0 {
        let error = errno
        if error == EAGAIN || error == EWOULDBLOCK { return }
        if error == EINTR { continue }
        finish(id, value: probeFailure("recvfrom", error))
        return
      }
      guard sourceLength >= socklen_t(MemoryLayout<sockaddr_in>.size),
            source.sin_family == sa_family_t(AF_INET),
            source.sin_addr.s_addr == probe.destination.s_addr else { continue }
      bytes.removeSubrange(Int(count)..<bytes.count)
      if validReply(bytes, destination: probe.destination, payload: probe.payload) {
        finish(id, value: true)
        return
      }
    }
  }

  private func validReply(_ packet: [UInt8], destination: in_addr, payload: [UInt8]) -> Bool {
    var offset = 0
    if let first = packet.first, first >> 4 == 4 {
      guard packet.count >= 20 else { return false }
      offset = Int(first & 0x0f) * 4
      guard offset >= 20, offset <= packet.count, packet[9] == UInt8(IPPROTO_ICMP),
            packet[6] & 0x3f == 0, packet[7] == 0 else { return false }
      let ip = UInt32(packet[12]) << 24 | UInt32(packet[13]) << 16 |
               UInt32(packet[14]) << 8 | UInt32(packet[15])
      guard ip == UInt32(bigEndian: destination.s_addr) else { return false }
    }
    guard packet.count - offset == 8 + payload.count else { return false }
    let icmp = Array(packet[offset...])
    return icmp[0] == 0 && icmp[1] == 0 && icmp[6] == 0 && icmp[7] == 1 &&
      Array(icmp[8...]) == payload && checksum(icmp) == 0
  }

  private func checksum(_ bytes: [UInt8]) -> UInt16 {
    var sum: UInt32 = 0
    var index = 0
    while index + 1 < bytes.count {
      sum += UInt32(bytes[index]) << 8 | UInt32(bytes[index + 1])
      index += 2
    }
    if index < bytes.count { sum += UInt32(bytes[index]) << 8 }
    while sum >> 16 != 0 { sum = (sum & 0xffff) + (sum >> 16) }
    return ~UInt16(sum)
  }

  private func finish(_ id: Int64, value: Any) {
    guard let probe = probes.removeValue(forKey: id) else { return }
    recordFinished(id)
    probe.timer.cancel()
    probe.reader.cancel()
    probe.result(value)
  }

  private func recordFinished(_ id: Int64) {
    guard recentlyFinished.insert(id).inserted else { return }
    finishedOrder.append(id)
    if finishedOrder.count > 4096 {
      recentlyFinished.remove(finishedOrder.removeFirst())
    }
  }

  private func systemError(_ operation: String, _ error: Int32) -> FlutterError {
    return FlutterError(code: "io_error", message: "\(operation) failed: \(String(cString: strerror(error)))",
                        details: ["operation": operation, "errno": Int(error)])
  }

  private func probeFailure(_ operation: String, _ error: Int32) -> Any {
    if error == ENETUNREACH || error == EHOSTUNREACH { return false }
    return systemError(operation, error)
  }
}
