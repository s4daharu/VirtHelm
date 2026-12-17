import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'guest_power_outcomes.dart';
import 'models.dart';

part 'guest_power_recovery_disk_fixture.dart';

const _powerRecoveryImageLimit = 16 * 1024;

typedef PowerRecoveryScope = ({String profileId, String configurationId});

enum PowerHoldState { unavailable, clear, blocked }

/// Store for synthetic recovery tests. The default owns an in-memory image;
/// the opt-in disk fixture owns an isolated temporary image and separate anchor.
final class PowerRecoveryStore {
  PowerRecoveryStore.fresh() : _pristine = true, _disk = null;
  PowerRecoveryStore.reopen(this._image) : _pristine = false, _disk = null;
  PowerRecoveryStore._onDisk(this._disk, this._pristine);

  final _PowerRecoveryDiskBinding? _disk;

  String? _image;
  bool _pristine;
  Object? _owner;
  bool writesEnabled = true;

  String? get image => _disk == null ? _image : _disk.image;

  bool _replace(String? previous, String next, int revision) {
    if (!writesEnabled ||
        image != previous ||
        (previous == null && !_pristine)) {
      return false;
    }
    final disk = _disk;
    if (disk != null) {
      if (!disk.replace(previous, next, revision)) return false;
    } else {
      _image = next;
    }
    _pristine = false;
    return true;
  }
}

typedef _Hold = ({int id, String target, String? task});
typedef _Journal = ({String image, int revision, Map<String, _Hold> holds});

/// One in-memory callback owner. Never serialized or restored on reopen.
final class PowerRecoveryLease {
  PowerRecoveryLease._(
    this._journal,
    this._key,
    this._id,
    this._guest,
    this._action,
  );

  final PowerRecoveryJournal _journal;
  final String _key;
  final int _id;
  final Guest _guest;
  final GuestAction _action;
  bool _consumed = false;
}

/// One post-terminal inventory observation. Not an authorization to submit.
final class PowerRecoveryTicket {
  PowerRecoveryTicket._(
    this._journal,
    this._scope,
    this._key,
    this._hold,
    this._guest,
    this._outcomes,
    this._read,
  );

  final PowerRecoveryJournal _journal;
  final PowerRecoveryScope _scope;
  final String _key;
  final _Hold _hold;
  final Guest _guest;
  final PowerBatchOutcomes _outcomes;
  final PowerInventoryRead _read;
  bool _consumed = false;
}

/// Fake, bounded restart journal. It only reserves, records, and correlates
/// observations. There is no endpoint, transport, production or replay path.
final class PowerRecoveryJournal {
  PowerRecoveryJournal(
    this._store,
    List<int> fixtureKey, {
    DateTime Function()? clock,
  }) : _hmac = _fixtureHmac(fixtureKey),
       _clock = clock ?? DateTime.now {
    _store._owner = _owner;
  }

  static const _maxHolds = 32;
  static const _maxNodes = 512;
  static const _maxGuests = 8192;
  static const _maxRevision = 0x7fffffff;
  static final _hexDigest = RegExp(r'^[0-9a-f]{64}$');

  final PowerRecoveryStore _store;
  final Hmac _hmac;
  final DateTime Function() _clock;
  final _owner = Object();
  bool _closed = false;

  bool get _current => !_closed && identical(_store._owner, _owner);

  static Hmac _fixtureHmac(List<int> key) {
    if (key.length != 32 || key.any((byte) => byte < 0 || byte > 255)) {
      throw ArgumentError('Expected a 32-byte fixture key.');
    }
    return Hmac(sha256, List<int>.unmodifiable(key));
  }

  /// Only for explicitly newly created fake storage. Never repairs, resets,
  /// or treats a missing/corrupt recovered image as an empty journal.
  bool initialize() => _current && _store._replace(null, _encode(0, {}), 0);

  PowerHoldState condition(PowerRecoveryScope scope, int vmid) {
    if (!_validScope(scope) || !_validVmid(vmid)) {
      return PowerHoldState.unavailable;
    }
    final journal = _decode();
    if (journal == null) return PowerHoldState.unavailable;
    return journal.holds.containsKey(_key(scope, vmid))
        ? PowerHoldState.blocked
        : PowerHoldState.clear;
  }

  /// Call before the fixture represents any submit attempt. No ownership
  /// token is issued until the hold has actually been committed.
  PowerRecoveryLease? reserve(
    PowerRecoveryScope scope,
    Guest guest,
    GuestAction action,
  ) {
    if (!_validScope(scope) || !_validTarget(guest, action)) return null;
    final journal = _decode();
    if (journal == null || journal.holds.length >= _maxHolds) return null;
    final key = _key(scope, guest.vmid);
    if (journal.holds.containsKey(key)) return null;
    final id = journal.revision + 1;
    journal.holds[key] = (
      id: id,
      target: _target(scope, guest, action),
      task: null,
    );
    return _write(journal)
        ? PowerRecoveryLease._(this, key, id, guest, action)
        : null;
  }

  _Hold? _leaseHold(PowerRecoveryLease lease) {
    if (!identical(lease._journal, this)) return null;
    final hold = _decode()?.holds[lease._key];
    return hold?.id == lease._id ? hold : null;
  }

  /// Recheck after a scope callback and immediately before a synthetic event.
  bool canDispatchFixtureSubmit(PowerRecoveryLease lease) {
    if (lease._consumed) return false;
    final hold = _leaseHold(lease);
    return hold != null && hold.task == null;
  }

  bool canDispatchFixturePoll(PowerRecoveryLease lease, String receipt) =>
      lease._consumed &&
      receipt.length <= 512 &&
      _leaseHold(lease)?.task == _digest('task', receipt);

  /// Retains only the exact task digest. A failed write or unusable receipt
  /// leaves the already-committed hold intact and consumes this callback.
  bool recordReceipt(PowerRecoveryLease lease, String? receipt) {
    if (!_current || !identical(lease._journal, this) || lease._consumed) {
      return false;
    }
    lease._consumed = true;
    final journal = _decode();
    final hold = journal?.holds[lease._key];
    if (journal == null ||
        hold == null ||
        hold.id != lease._id ||
        hold.task != null ||
        receipt == null ||
        receipt.length > 512) {
      return false;
    }
    final outcomes = _outcomes(lease._guest, lease._action);
    outcomes.recordReceipt(_session, lease._guest, receipt);
    if (outcomes.stage(lease._guest) != PowerBatchStage.running) return false;
    journal.holds[lease._key] = (
      id: hold.id,
      target: hold.target,
      task: _digest('task', receipt),
    );
    return _write(journal);
  }

  /// The caller supplies a currently observed result for the exact recorded
  /// task, independently of this journal. It must start fresh inventory
  /// after this returns a ticket, never reuse an in-flight or cached result.
  PowerRecoveryTicket? beginReconciliation(
    PowerRecoveryScope scope,
    Guest guest,
    GuestAction action, {
    required String receipt,
    required ServerTaskStatus status,
  }) {
    if (!_validScope(scope) ||
        !_validTarget(guest, action) ||
        receipt.length > 512 ||
        status.status.length > 16 ||
        (status.exitStatus?.length ?? 0) > 512) {
      return null;
    }
    final key = _key(scope, guest.vmid);
    final hold = _decode()?.holds[key];
    if (hold == null ||
        hold.target != _target(scope, guest, action) ||
        hold.task != _digest('task', receipt)) {
      return null;
    }
    final outcomes = _outcomes(guest, action);
    outcomes.recordReceipt(_session, guest, receipt);
    outcomes.recordStatus(_session, guest, (
      node: guest.node,
      upid: receipt,
    ), status);
    final read = outcomes.beginInventoryRead(_session);
    return read == null
        ? null
        : PowerRecoveryTicket._(this, scope, key, hold, guest, outcomes, read);
  }

  bool _ownsTicket(PowerRecoveryTicket ticket) =>
      _current && identical(ticket._journal, this) && !ticket._consumed;

  _Journal? _journalForRead(
    PowerRecoveryTicket ticket,
    PowerRecoveryScope scope,
  ) {
    if (scope != ticket._scope) return null;
    final journal = _decode();
    return journal?.holds[ticket._key] == ticket._hold ? journal : null;
  }

  bool canDispatchFixtureReconciliation(
    PowerRecoveryTicket ticket,
    PowerRecoveryScope scope,
  ) => _ownsTicket(ticket) && _journalForRead(ticket, scope) != null;

  /// Evidence may clear only the hold this inventory read was created for.
  /// A bad read or failed storage commit leaves the reservation in place.
  /// A batch owner may also reject its route or scope at the commit boundary.
  bool finishReconciliation(
    PowerRecoveryTicket ticket,
    PowerRecoveryScope current,
    Inventory? fresh, {
    bool Function()? canCommit,
  }) {
    if (!_ownsTicket(ticket)) return false;
    ticket._consumed = true;
    if (fresh == null ||
        fresh.nodes.length > _maxNodes ||
        fresh.guests.length > _maxGuests) {
      return false;
    }
    final journal = _journalForRead(ticket, current);
    if (journal == null) return false;
    final outcomes = ticket._outcomes;
    outcomes.finishInventoryRead(_session, ticket._read, fresh);
    final stage = outcomes.stage(ticket._guest);
    if ((stage != PowerBatchStage.succeeded &&
            stage != PowerBatchStage.failed) ||
        canCommit?.call() == false) {
      return false;
    }
    journal.holds.remove(ticket._key);
    return _write(journal);
  }

  /// Retires old-process fixture callbacks; no disk or socket is closed.
  void close() => _closed = true;

  static const _session = (profileId: 'journal-receipt-check', generation: 0);

  PowerBatchOutcomes _outcomes(Guest guest, GuestAction action) =>
      PowerBatchOutcomes(
        session: _session,
        action: action,
        review: {guest: GuestPowerReviewFinding.checkedMatch},
        clock: _clock,
      );

  static bool _validVmid(int vmid) => vmid > 0 && vmid <= 999999999;
  static bool _validId(String value) =>
      value.isNotEmpty && value.length <= 128 && value.trim() == value;
  static bool _validScope(PowerRecoveryScope scope) =>
      _validId(scope.profileId) && _validId(scope.configurationId);
  static bool _validTarget(Guest guest, GuestAction action) =>
      _validVmid(guest.vmid) &&
      Node.isExactTargetName(guest.node) &&
      (guest.kind == 'qemu' || guest.kind == 'lxc') &&
      guest.name.isNotEmpty &&
      guest.name.length <= 256 &&
      action.allowedFor(guest);

  // A same-profile reconfiguration cannot evade a hold for this VMID.
  String _key(PowerRecoveryScope scope, int vmid) =>
      _digest('key', jsonEncode([scope.profileId, vmid]));

  String _target(PowerRecoveryScope scope, Guest guest, GuestAction action) =>
      _digest(
        'target',
        jsonEncode([
          scope.profileId,
          scope.configurationId,
          guest.node,
          guest.vmid,
          guest.kind,
          guest.name,
          guest.status,
          action.name,
        ]),
      );

  String _digest(String purpose, String message) => _hmac
      .convert(utf8.encode('virthelm-power-journal-v1/$purpose\n$message'))
      .toString();

  String _encode(int revision, Map<String, _Hold> holds) {
    final keys = holds.keys.toList()..sort();
    final payload = jsonEncode([
      1,
      revision,
      [
        for (final key in keys)
          [key, holds[key]!.id, holds[key]!.target, holds[key]!.task],
      ],
    ]);
    return '$payload\n${_digest('image', payload)}';
  }

  static bool _safeCompare(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }

  _Journal? _decode() {
    if (!_current) return null;
    final image = _store.image;
    if (image == null || image.length > _powerRecoveryImageLimit) return null;
    final split = image.indexOf('\n');
    if (split <= 0 || split != image.length - 65) return null;
    final payload = image.substring(0, split);
    if (!_safeCompare(image.substring(split + 1), _digest('image', payload))) {
      return null;
    }
    try {
      final root = jsonDecode(payload);
      if (root is! List ||
          root.length != 3 ||
          root[0] is! int ||
          root[0] != 1 ||
          root[1] is! int ||
          root[2] is! List) {
        return null;
      }
      final revision = root[1] as int;
      final rows = root[2] as List;
      if (revision < 0 || revision > _maxRevision || rows.length > _maxHolds) {
        return null;
      }
      final holds = <String, _Hold>{};
      final ids = <int>{};
      for (final row in rows) {
        if (row is! List || row.length != 4) return null;
        final [key, id, target, task] = row;
        if (key is! String ||
            !_hexDigest.hasMatch(key) ||
            holds.containsKey(key) ||
            id is! int ||
            id < 1 ||
            id > revision ||
            !ids.add(id) ||
            target is! String ||
            !_hexDigest.hasMatch(target) ||
            (task != null && (task is! String || !_hexDigest.hasMatch(task)))) {
          return null;
        }
        holds[key] = (id: id, target: target, task: task as String?);
      }
      return (image: image, revision: revision, holds: holds);
    } on FormatException {
      return null;
    }
  }

  bool _write(_Journal journal) {
    if (journal.revision >= _maxRevision) return false;
    final image = _encode(journal.revision + 1, journal.holds);
    // Evidence checks may invoke the supplied clock and retire this owner
    // without changing the image. CAS alone would not notice that change.
    return _current &&
        image.length <= _powerRecoveryImageLimit &&
        _store._replace(journal.image, image, journal.revision + 1);
  }
}
