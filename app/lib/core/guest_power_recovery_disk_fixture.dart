part of 'guest_power_recovery_journal.dart';

/// Simulated interruptions around a local fixture commit. They do not kill
/// a process or certify the backing filesystem after power loss.
enum PowerRecoveryCut { none, beforeAnchor, beforeRename, afterRename }

typedef _AnchorPoint = ({int revision, String digest});

/// A separate, trusted fake authority for one temp fixture directory.
/// Never reconstruct it from the primary image being checked.
final class PowerRecoveryAnchor {
  Object? _domain;
  _AnchorPoint? _point;
  bool available = true;
  bool writesEnabled = true;

  int? get revision => available ? _point?.revision : null;

  _AnchorPoint? _read(Object domain) =>
      available && identical(domain, _domain) ? _point : null;

  bool _advance(Object domain, _AnchorPoint? expected, _AnchorPoint next) {
    if (!available ||
        !writesEnabled ||
        (_domain != null && !identical(domain, _domain)) ||
        _point != expected ||
        next.revision != (expected?.revision ?? -1) + 1) {
      return false;
    }
    _domain = domain;
    _point = next;
    return true;
  }
}

/// Only creates and owns an isolated temp directory. No path, file or
/// app storage can be supplied by a caller. Retained across simulated restart.
final class PowerRecoveryDiskFiles {
  PowerRecoveryDiskFiles._(this._root);

  factory PowerRecoveryDiskFiles.createTemporary() => PowerRecoveryDiskFiles._(
    Directory.systemTemp.createTempSync('virthelm-power-fixture-'),
  );

  final Directory _root;
  final Object _domain = Object();
  Object? _owner;
  bool _disposed = false;

  File get _published => File.fromUri(_root.uri.resolve('committed.image'));
  File get _staged => File.fromUri(_root.uri.resolve('staged.image'));

  /// Reopening rotates the sole file owner. Only the first owner can
  /// initialize a newly created fixture, never a reopened missing image.
  PowerRecoveryStore open(
    PowerRecoveryAnchor anchor, {
    PowerRecoveryCut cut = PowerRecoveryCut.none,
  }) {
    final pristine = _owner == null && !_disposed;
    final owner = _owner = Object();
    return PowerRecoveryStore._onDisk(
      _PowerRecoveryDiskBinding(this, anchor, owner, cut),
      pristine,
    );
  }

  /// Test-only fault injection into this fixture's owned temporary file.
  /// The independent anchor is unchanged. Null simulates losing the file.
  void replacePublishedForFixture(String? image) {
    if (_disposed) throw StateError('Fixture temporary files are closed.');
    if (image == null) {
      if (_published.existsSync()) _published.deleteSync();
      return;
    }
    if (image.length > 2 * _powerRecoveryImageLimit) {
      throw ArgumentError('Fixture damage input is too large.');
    }
    _published.writeAsStringSync(image, flush: true);
  }

  /// Removes only the temp directory created by this fixture.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _root.deleteSync(recursive: true);
  }
}

final class _PowerRecoveryDiskBinding {
  _PowerRecoveryDiskBinding(this.files, this.anchor, this.owner, this.cut);

  final PowerRecoveryDiskFiles files;
  final PowerRecoveryAnchor anchor;
  final Object owner;
  final PowerRecoveryCut cut;

  bool get _current => !files._disposed && identical(files._owner, owner);

  static List<int>? _readBounded(File path) {
    try {
      final handle = path.openSync();
      try {
        final bytes = handle.readSync(_powerRecoveryImageLimit + 1);
        return bytes.length <= _powerRecoveryImageLimit ? bytes : null;
      } finally {
        handle.closeSync();
      }
    } on FileSystemException {
      return null;
    }
  }

  static String _fingerprint(List<int> bytes) =>
      sha256.convert(bytes).toString();

  String? get image {
    if (!_current) return null;
    final point = anchor._read(files._domain);
    if (point == null) return null;
    final bytes = _readBounded(files._published);
    if (bytes == null || _fingerprint(bytes) != point.digest) return null;
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return null;
    }
  }

  bool replace(String? previous, String next, int revision) {
    if (!_current || !anchor.available) return false;
    final expected = anchor._read(files._domain);
    // Missing or corrupt is not a current predecessor. In particular, do
    // not turn a file lost after anchor advancement into a new journal.
    if (expected == null
        ? previous != null || files._published.existsSync()
        : previous == null ||
              _fingerprint(utf8.encode(previous)) != expected.digest) {
      return false;
    }
    final bytes = utf8.encode(next);
    if (bytes.length > _powerRecoveryImageLimit) return false;
    final nextPoint = (revision: revision, digest: _fingerprint(bytes));
    try {
      files._staged.writeAsBytesSync(bytes, flush: true);
      final staged = _readBounded(files._staged);
      if (cut == PowerRecoveryCut.beforeAnchor ||
          staged == null ||
          _fingerprint(staged) != nextPoint.digest ||
          !_current ||
          !anchor._advance(files._domain, expected, nextPoint)) {
        return false;
      }
      if (cut == PowerRecoveryCut.beforeRename) return false;
      // Rename in the same directory. If publication fails after anchoring,
      // do not roll the anchor back or accept the old primary on reopen.
      files._staged.renameSync(files._published.path);
      return cut != PowerRecoveryCut.afterRename && image == next;
    } on FileSystemException {
      return false;
    }
  }
}
