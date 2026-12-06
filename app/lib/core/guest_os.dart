import 'guest_network.dart';
import 'models.dart';

final _unsafeText = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]',
);

bool isGuestOsTarget(Guest guest) =>
    guest.kind == 'qemu' && isGuestNetworkTarget(guest);

class GuestOsReport {
  const GuestOsReport._(this.name, this.kernelRelease, this.machine);

  final String? name;
  final String? kernelRelease;
  final String? machine;

  bool get isEmpty => name == null && kernelRelease == null && machine == null;

  factory GuestOsReport.fromApi(Object? raw) {
    final result = raw is Map ? raw['result'] : null;
    if (result is! Map) {
      throw const FormatException(
        'Unexpected guest operating system response.',
      );
    }
    return GuestOsReport._(
      _label(result['pretty-name'], 120) ?? _label(result['name'], 120),
      _label(result['kernel-release'], 120),
      _label(result['machine'], 40),
    );
  }

  static String? _label(Object? value, int limit) {
    if (value is! String ||
        value.length > limit ||
        _unsafeText.hasMatch(value)) {
      return null;
    }
    final label = value.trim();
    return label.isEmpty ? null : label;
  }
}
