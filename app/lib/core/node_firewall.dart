enum NodeFirewallFlag {
  enabled('Node firewall', 'enable'),
  nftables('nftables backend', 'nftables'),
  ndp('IPv6 neighbor discovery', 'ndp'),
  tcpFlags('TCP flag filtering', 'tcpflags'),
  smurfProtection('Smurf protection', 'nosmurfs');

  const NodeFirewallFlag(this.label, this._field);

  final String label;
  final String _field;
}

enum FirewallSetting { enabled, disabled, notReported, unrecognized }

final class NodeFirewall {
  const NodeFirewall._(this.settings);

  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');

  final Map<NodeFirewallFlag, FirewallSetting> settings;

  static bool isNodeName(String value) => _nodeName.hasMatch(value);

  factory NodeFirewall.fromOptions(Map<Object?, Object?> data) =>
      NodeFirewall._(
        Map.unmodifiable({
          for (final flag in NodeFirewallFlag.values)
            flag: !data.containsKey(flag._field)
                ? FirewallSetting.notReported
                : switch (data[flag._field]) {
                    bool value when value => FirewallSetting.enabled,
                    bool _ => FirewallSetting.disabled,
                    int value when value == 1 => FirewallSetting.enabled,
                    int value when value == 0 => FirewallSetting.disabled,
                    _ => FirewallSetting.unrecognized,
                  },
        }),
      );
}
