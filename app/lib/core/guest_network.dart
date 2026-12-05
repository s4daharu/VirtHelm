import 'dart:io';

import 'models.dart';

final _reviewedVersion = RegExp(r'^(?:8\.4|9\.2)(?:\.\d+)?(?:-\d+)?$');
final _guestNode = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,126}$');
final _interfaceName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_. :()#@-]{0,63}$');

bool supportsGuestNetworkVersion(String? version) =>
    version != null && _reviewedVersion.hasMatch(version);

bool isGuestNetworkTarget(Guest guest) =>
    (guest.kind == 'qemu' || guest.kind == 'lxc') &&
    guest.isRunning &&
    !guest.isTemplate &&
    guest.vmid >= 100 &&
    guest.vmid <= 999999999 &&
    _guestNode.hasMatch(guest.node);

const maxGuestInterfaces = 48;
const maxAddressesPerGuestInterface = 24;
const maxGuestAddresses = 96;

class GuestNetworkAddress {
  const GuestNetworkAddress({
    required this.interface,
    required this.address,
    required this.prefix,
    required this.isIpv6,
    required this.isLinkLocal,
  });

  final String interface;
  final String address;
  final int prefix;
  final bool isIpv6;
  final bool isLinkLocal;
}

class GuestNetworkInventory {
  const GuestNetworkInventory._({
    required this.addresses,
    required this.malformedRecords,
    required this.truncated,
  });

  final List<GuestNetworkAddress> addresses;
  final int malformedRecords;
  final bool truncated;

  factory GuestNetworkInventory.fromApi(Object? raw) =>
      _fromRows(raw is Map ? raw['result'] : null, requiredAddressList: false);

  factory GuestNetworkInventory.fromLxcApi(Object? raw) =>
      _fromRows(raw, requiredAddressList: true);

  static GuestNetworkInventory _fromRows(
    Object? rows, {
    required bool requiredAddressList,
  }) {
    if (rows is! List) {
      throw const FormatException('Unexpected guest network response.');
    }

    final addresses = <GuestNetworkAddress>[];
    final seen = <(String, String, int)>{};
    var malformed = 0;
    var truncated = rows.length > maxGuestInterfaces;
    for (final row in rows.take(maxGuestInterfaces)) {
      final name = row is Map ? row['name'] : null;
      if (row is! Map ||
          name is! String ||
          name.length > 64 ||
          name != name.trim() ||
          !_interfaceName.hasMatch(name)) {
        malformed++;
        continue;
      }
      final entries = row['ip-addresses'];
      if (!requiredAddressList && !row.containsKey('ip-addresses')) continue;
      if (entries is! List) {
        malformed++;
        continue;
      }
      if (entries.length > maxAddressesPerGuestInterface) truncated = true;
      for (final entry in entries.take(maxAddressesPerGuestInterface)) {
        final value = entry is Map ? entry['ip-address'] : null;
        final family = entry is Map ? entry['ip-address-type'] : null;
        final prefix = entry is Map ? entry['prefix'] : null;
        final parsed =
            value is String &&
                value.length <= 45 &&
                !value.contains('%') &&
                value == value.trim()
            ? InternetAddress.tryParse(value)
            : null;
        final ipv6 = parsed?.type == InternetAddressType.IPv6;
        final expectedFamily = requiredAddressList
            ? (ipv6 ? 'inet6' : 'inet')
            : (ipv6 ? 'ipv6' : 'ipv4');
        if (parsed == null ||
            family != expectedFamily ||
            prefix is! int ||
            prefix < 0 ||
            prefix > (ipv6 ? 128 : 32)) {
          malformed++;
          continue;
        }
        final bytes = parsed.rawAddress;
        final mappedIpv4 =
            ipv6 &&
            bytes.take(10).every((byte) => byte == 0) &&
            bytes[10] == 255 &&
            bytes[11] == 255;
        final mappedLoopback = mappedIpv4 && bytes[12] == 127;
        final effectiveBytes = mappedIpv4 ? bytes.skip(12) : bytes;
        if (parsed.isLoopback ||
            mappedLoopback ||
            effectiveBytes.every((byte) => byte == 0)) {
          continue;
        }
        if (!seen.add((name, bytes.join('.'), prefix))) continue;
        if (addresses.length >= maxGuestAddresses) {
          truncated = true;
          continue;
        }
        addresses.add(
          GuestNetworkAddress(
            interface: name,
            address: parsed.address,
            prefix: prefix,
            isIpv6: ipv6,
            isLinkLocal: parsed.isLinkLocal,
          ),
        );
      }
    }
    return GuestNetworkInventory._(
      addresses: List.unmodifiable(addresses),
      malformedRecords: malformed,
      truncated: truncated,
    );
  }
}

class GuestNetworkAgentUnavailable extends PveFailure {
  const GuestNetworkAgentUnavailable()
    : super(
        'Proxmox reported that the QEMU guest agent is unavailable.',
        status: 500,
      );
}
