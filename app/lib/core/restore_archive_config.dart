import 'models.dart';

const restoreArchiveConfigMaxWireBytes = 64 * 1024;
const _maxConfigLength = 32 * 1024;
final _storageId = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
final _fileName = RegExp(
  r'^\d{4}_\d{2}_\d{2}-\d{2}_\d{2}_\d{2}\.(vma|tar)(?:\.(zst|gz|lzo))?$',
);

/// Reviewed ordinary file archive only. Reject raw paths, aliases, PBS and
/// filenames where the guest kind and original VMID cannot be bound exactly.
bool supportsRestoreArchiveConfig(GuestBackupArchive archive) {
  if (!Node.isExactTargetName(archive.node) ||
      !_storageId.hasMatch(archive.storage) ||
      (archive.kind != 'qemu' && archive.kind != 'lxc') ||
      archive.vmid < 100 ||
      archive.vmid > 999999999 ||
      archive.volid.length > 255) {
    return false;
  }
  final prefix =
      '${archive.storage}:backup/vzdump-${archive.kind}-${archive.vmid}-';
  if (!archive.volid.startsWith(prefix)) return false;
  final match = _fileName.firstMatch(archive.volid.substring(prefix.length));
  return match?.group(1) == (archive.kind == 'qemu' ? 'vma' : 'tar');
}

enum RestoreArchiveFinding {
  autoStartDeclared,
  networkDeclared,
  hostDeviceOrShareDeclared,
  mountDeclared,
  hookDeclared,
}

/// Advisory positive declarations from the top-level archive configuration.
/// No configuration text or values can leave this parser. An empty list is
/// not evidence of isolation, capacity, boot behavior or all possible risks.
final class RestoreArchiveConfigEvidence {
  RestoreArchiveConfigEvidence._(Set<RestoreArchiveFinding> findings)
    : findings = Set.unmodifiable(findings);

  final Set<RestoreArchiveFinding> findings;

  static final _setting = RegExp(r'^([a-z][a-z0-9_.-]{0,63}):[ ]*(.+)$');
  static final _section = RegExp(r'^\[[A-Za-z0-9_.-]{1,80}\]$');
  static final _control = RegExp(r'[\x00-\x09\x0b-\x1f\x7f-\x9f]');
  static final _net = RegExp(r'^net\d{1,3}$');
  static final _qemuHost = RegExp(r'^(?:hostpci|usb|virtiofs)\d{1,3}$');
  static final _lxcHost = RegExp(r'^dev\d{1,3}$');
  static final _mount = RegExp(r'^mp\d{1,3}$');

  factory RestoreArchiveConfigEvidence.parse(
    String raw, {
    required String kind,
  }) {
    const invalid = FormatException('Unrecognized archive configuration.');
    if ((kind != 'qemu' && kind != 'lxc') ||
        raw.isEmpty ||
        raw.length > _maxConfigLength) {
      throw invalid;
    }
    final normalized = raw.replaceAll('\r\n', '\n');
    if (_control.hasMatch(normalized)) throw invalid;
    final lines = normalized.split('\n');
    if (lines.length > 384) throw invalid;
    final seen = <String>{};
    final matches = <RestoreArchiveFinding>{};
    for (final line in lines) {
      if (line.length > 2048) throw invalid;
      if (line.trim().isEmpty || line.startsWith('#')) continue;
      // Snapshot and pending sections are not the backed-up base settings.
      if (_section.hasMatch(line)) break;
      final setting = _setting.firstMatch(line);
      if (setting == null) throw invalid;
      final key = setting.group(1)!;
      final value = setting.group(2)!.trim();
      if (value.isEmpty || !seen.add(key)) throw invalid;
      if (key == 'onboot' && value == '1') {
        matches.add(RestoreArchiveFinding.autoStartDeclared);
      } else if (_net.hasMatch(key)) {
        matches.add(RestoreArchiveFinding.networkDeclared);
      } else if (kind == 'qemu' && _qemuHost.hasMatch(key) ||
          kind == 'lxc' && _lxcHost.hasMatch(key)) {
        matches.add(RestoreArchiveFinding.hostDeviceOrShareDeclared);
      } else if (kind == 'lxc' &&
          (_mount.hasMatch(key) || key == 'lxc.mount.entry')) {
        matches.add(RestoreArchiveFinding.mountDeclared);
      } else if (key == 'hookscript') {
        matches.add(RestoreArchiveFinding.hookDeclared);
      }
    }
    if (seen.isEmpty) throw invalid;
    return RestoreArchiveConfigEvidence._(matches);
  }
}
