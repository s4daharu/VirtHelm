import 'models.dart';

final _reviewedVersion = RegExp(r'^(?:8\.4|9\.2)(?:\.\d+)?(?:-\d+)?$');
final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,126}$');

bool supportsGuestFirewallVersion(String? version) =>
    version != null && _reviewedVersion.hasMatch(version);

bool isGuestFirewallTarget(Guest guest) =>
    (guest.kind == 'qemu' || guest.kind == 'lxc') &&
    !guest.isTemplate &&
    guest.vmid >= 100 &&
    guest.vmid <= 999999999 &&
    _nodeName.hasMatch(guest.node);

bool isGuestFirewallRulesTarget(Guest guest) =>
    isGuestFirewallTarget(guest) && Node.isExactTargetName(guest.node);

enum GuestFirewallOption {
  enabled('Guest firewall', 'enable'),
  input('Input policy', 'policy_in', isPolicy: true),
  output('Output policy', 'policy_out', isPolicy: true),
  macFilter('MAC address filtering', 'macfilter'),
  ipFilter('IP address filtering', 'ipfilter'),
  dhcp('DHCP allowance', 'dhcp'),
  ndp('IPv6 neighbor discovery', 'ndp'),
  radv('Router advertisements', 'radv');

  const GuestFirewallOption(this.label, this._key, {this.isPolicy = false});
  final String label;
  final String _key;
  final bool isPolicy;
}

enum GuestFirewallValue {
  enabled('Enabled'),
  disabled('Disabled'),
  accept('Accept'),
  drop('Drop'),
  reject('Reject'),
  notReported('Not reported'),
  unrecognized('Unrecognized value');

  const GuestFirewallValue(this.label);
  final String label;
}

final class GuestFirewall {
  const GuestFirewall._(this.options);
  final Map<GuestFirewallOption, GuestFirewallValue> options;

  static GuestFirewallValue _read(
    Map<Object?, Object?> data,
    GuestFirewallOption option,
  ) {
    final key = option._key;
    if (!data.containsKey(key)) return GuestFirewallValue.notReported;
    final value = data[key];
    if (option.isPolicy) {
      return switch (value) {
        'ACCEPT' => GuestFirewallValue.accept,
        'DROP' => GuestFirewallValue.drop,
        'REJECT' => GuestFirewallValue.reject,
        _ => GuestFirewallValue.unrecognized,
      };
    }
    return switch (value) {
      bool v => v ? GuestFirewallValue.enabled : GuestFirewallValue.disabled,
      int v when v == 1 => GuestFirewallValue.enabled,
      int v when v == 0 => GuestFirewallValue.disabled,
      _ => GuestFirewallValue.unrecognized,
    };
  }

  factory GuestFirewall.fromOptions(Map<Object?, Object?> data) =>
      GuestFirewall._(
        Map.unmodifiable({
          for (final option in GuestFirewallOption.values)
            option: _read(data, option),
        }),
      );
}
