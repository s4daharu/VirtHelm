typedef ClockField<T> = ({T? value, bool reported});

final class NodeClock {
  const NodeClock._({
    required this.utc,
    required this.zone,
    required this.offsetMinutes,
  });

  static final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
  static final _zone = RegExp(r'^[A-Za-z0-9_+-]+(?:/[A-Za-z0-9_+-]+)*$');

  final ClockField<DateTime> utc;
  final ClockField<String> zone;
  final int? offsetMinutes;

  static bool isNodeName(String value) => _nodeName.hasMatch(value);

  factory NodeClock.fromApi(Map<Object?, Object?> data) {
    final time = _seconds(data['time']);
    final local = _seconds(data['localtime']);
    final rawZone = data['timezone'];
    // Proxmox encodes local wall time as if it were UTC. It is not an
    // independent instant: only the difference from the same UTC sample
    // can be used to express the reported offset.
    final offsetSeconds = time == null || local == null ? null : local - time;
    return NodeClock._(
      utc: (
        value: time == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(time * 1000, isUtc: true),
        reported: data.containsKey('time'),
      ),
      zone: (
        value:
            rawZone is String && rawZone.length <= 80 && _zone.hasMatch(rawZone)
            ? rawZone
            : null,
        reported: data.containsKey('timezone'),
      ),
      offsetMinutes:
          offsetSeconds != null &&
              offsetSeconds.abs() <= 14 * 60 * 60 &&
              offsetSeconds % 60 == 0
          ? offsetSeconds ~/ 60
          : null,
    );
  }

  // Bound displayed dates to four-digit years. Reject strings, doubles and
  // millisecond values instead of coercing them into apparent timestamps.
  static int? _seconds(Object? value) =>
      value is int && value >= 1297163644 && value <= 253402300799
      ? value
      : null;
}
