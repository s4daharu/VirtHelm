import 'models.dart';

final _reviewedVersion = RegExp(r'^(?:8\.4|9\.2)(?:\.\d+)?(?:-\d+)?$');
final _nodeName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,126}$');

bool supportsGuestNotesVersion(String? version) =>
    version != null && _reviewedVersion.hasMatch(version);

bool isGuestNotesTarget(Guest guest) =>
    (guest.kind == 'qemu' || guest.kind == 'lxc') &&
    !guest.isTemplate &&
    guest.vmid >= 100 &&
    guest.vmid <= 999999999 &&
    _nodeName.hasMatch(guest.node);

/// A display-only result, separate from general configuration inspection.
class GuestNotes {
  const GuestNotes({required this.text, this.truncated = false});

  final String text;
  final bool truncated;

  static const maxCharacters = 4096;
  static const maxLines = 80;

  factory GuestNotes.fromConfig(Map<Object?, Object?> config) {
    final raw = config['description'];
    if (raw == null) return const GuestNotes(text: '');
    if (raw is! String) throw const FormatException('Invalid guest notes.');

    final output = StringBuffer();
    var written = 0;
    var lines = 1;
    var afterCarriageReturn = false;
    var truncated = false;
    for (final code in raw.runes) {
      final skipLineFeed = afterCarriageReturn && code == 10;
      afterCarriageReturn = code == 13;
      if (skipLineFeed) continue;
      final lineBreak =
          code == 10 || code == 13 || code == 0x2028 || code == 0x2029;
      if (!lineBreak &&
          code != 9 &&
          (code < 32 ||
              (code >= 127 && code <= 159) ||
              code == 0x061c ||
              code == 0x200e ||
              code == 0x200f ||
              (code >= 0x202a && code <= 0x202e) ||
              (code >= 0x2066 && code <= 0x2069))) {
        continue;
      }
      if (written == maxCharacters || (lineBreak && lines == maxLines)) {
        truncated = true;
        break;
      }
      if (lineBreak) lines++;
      output.writeCharCode(
        lineBreak
            ? 10
            : code == 9
            ? 32
            : code,
      );
      written++;
    }
    return GuestNotes(text: output.toString().trim(), truncated: truncated);
  }
}
