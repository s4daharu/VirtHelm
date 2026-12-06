enum DatacenterFirewallState {
  enabled,
  disabled,
  temporary,
  notReported,
  unrecognized,
}

enum DatacenterFirewallPolicy {
  accept,
  drop,
  reject,
  notReported,
  unrecognized,
}

final class DatacenterFirewall {
  const DatacenterFirewall._({
    required this.state,
    required this.input,
    required this.output,
    required this.forward,
  });

  final DatacenterFirewallState state;
  final DatacenterFirewallPolicy input;
  final DatacenterFirewallPolicy output;
  final DatacenterFirewallPolicy forward;

  factory DatacenterFirewall.fromOptions(Map<Object?, Object?> options) {
    final state = switch (options['enable']) {
      int n when n == 0 => DatacenterFirewallState.disabled,
      int n when n == 1 => DatacenterFirewallState.enabled,
      // PVE stores a temporary enable as a timestamp in this integer field.
      // The value does not prove that the temporary state is still active.
      int n when n > 1 => DatacenterFirewallState.temporary,
      _ when !options.containsKey('enable') =>
        DatacenterFirewallState.notReported,
      _ => DatacenterFirewallState.unrecognized,
    };
    DatacenterFirewallPolicy policy(String key, {bool allowReject = true}) =>
        switch (options[key]) {
          'ACCEPT' => DatacenterFirewallPolicy.accept,
          'DROP' => DatacenterFirewallPolicy.drop,
          'REJECT' when allowReject => DatacenterFirewallPolicy.reject,
          _ when !options.containsKey(key) =>
            DatacenterFirewallPolicy.notReported,
          _ => DatacenterFirewallPolicy.unrecognized,
        };
    return DatacenterFirewall._(
      state: state,
      input: policy('policy_in'),
      output: policy('policy_out'),
      forward: policy('policy_forward', allowReject: false),
    );
  }
}
