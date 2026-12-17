part of 'restore_rehearsal.dart';

const _maxQemuObservation = 0x7fffffff;
const _maxQemuSecond = 0xffffffff;
const _maxQemuReceiptBracket = 30;

bool _plausibleQemuSecond(int second) => second > 0 && second <= _maxQemuSecond;

// Narrow ASCII subset for this synthetic API-token variant.
final _qemuFixtureUser = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}@[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$',
);
final _qemuFixtureToken = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$');
final _qemuHex8 = RegExp(r'^[A-Fa-f0-9]{8}$');
final _qemuHex8or9 = RegExp(r'^[A-Fa-f0-9]{8,9}$');
final _qemuUnsafeExit = RegExp(
  r'[\x00-\x1f\x7f-\x9f\u2028-\u202e\u2066-\u2069]',
);
final _qemuExactWarnings = RegExp(r'^WARNINGS: [1-9][0-9]{0,5}$');

typedef QemuRestoreTestField = ({String name, Object? value});
typedef QemuRestoreFixtureGuest = ({
  String node,
  int vmid,
  String kind,
  String status,
  bool? reportedTemplate,
});
typedef _DirectQemuReceipt = ({
  String upid,
  int pid,
  int processStart,
  int workerSecond,
});

enum QemuRestoreWorkerEvidence {
  awaitingReceipt,
  receiptMatched,
  running,
  reportedOk,
  reportedWarnings,
  reportedNonOk,
  unknown,
}

/// Complete is a modeled independent observation, not a flag inferred from
/// the absence of local parser errors or a partial API-token inventory.
enum QemuRestoreInventoryScope {
  independentlyComplete,
  partial,
  denied,
  unknown,
}

final class QemuRestoreReceiptRead {
  QemuRestoreReceiptRead._(this._started);
  final int _started;
}

final class QemuRestoreStatusRead {
  QemuRestoreStatusRead._(this._started);
  final int _started;
}

final class QemuRestoreTargetRead {
  QemuRestoreTargetRead._(this._started);
  final int _started;
}

/// Test-only exact observations after the rehearsal's inert intent. Tickets
/// model ownership and sequencing, not authenticated transport or permission.
/// Nothing here issues a request or releases the rehearsal's reservation.
final class QemuRestorePostDispatch {
  QemuRestorePostDispatch._(
    this._owner,
    this._preSubmitServerSecond,
    this._fixtureUser,
    this._fixtureToken,
    int intentObservation,
  ) : receiptRead = QemuRestoreReceiptRead._(intentObservation);

  final RestoreRehearsal _owner;
  final int _preSubmitServerSecond;
  final String _fixtureUser;
  final String _fixtureToken;
  final QemuRestoreReceiptRead receiptRead;
  _DirectQemuReceipt? _receipt;
  QemuRestoreStatusRead? _statusRead;
  QemuRestoreTargetRead? _targetRead;
  QemuRestoreWorkerEvidence _worker = QemuRestoreWorkerEvidence.awaitingReceipt;
  bool _targetObserved = false;

  String get _node => _owner._review.targetNode;
  int get _vmid => _owner._review.targetVmid;

  QemuRestoreWorkerEvidence get workerEvidence {
    _owner._scopeCurrent();
    return _worker;
  }

  bool get matchingTargetObserved {
    _owner._scopeCurrent();
    return _targetObserved;
  }

  RestoreRehearsalState get _rehearsalState => switch (_worker) {
    QemuRestoreWorkerEvidence.awaitingReceipt =>
      RestoreRehearsalState.awaitingReceipt,
    QemuRestoreWorkerEvidence.receiptMatched ||
    QemuRestoreWorkerEvidence.running => RestoreRehearsalState.tracking,
    QemuRestoreWorkerEvidence.reportedOk =>
      _targetObserved
          ? RestoreRehearsalState.targetObserved
          : RestoreRehearsalState.taskSucceeded,
    QemuRestoreWorkerEvidence.reportedNonOk => RestoreRehearsalState.taskFailed,
    QemuRestoreWorkerEvidence.reportedWarnings ||
    QemuRestoreWorkerEvidence.unknown => RestoreRehearsalState.unknown,
  };

  bool _fresh(int sequence) =>
      sequence <= _maxQemuObservation && _owner._advance(sequence);

  void _retire() {
    _targetRead = null;
    if (_worker == QemuRestoreWorkerEvidence.awaitingReceipt ||
        _worker == QemuRestoreWorkerEvidence.receiptMatched ||
        _worker == QemuRestoreWorkerEvidence.running) {
      _finishWorker(QemuRestoreWorkerEvidence.unknown);
    }
  }

  void _finishWorker(QemuRestoreWorkerEvidence outcome) {
    _worker = outcome;
    _receipt = null;
    _statusRead = null;
  }

  /// Pre-parsed fields are kept as entries so conflicting duplicate members
  /// cannot be silently normalized into a valid receipt by a Dart Map.
  bool observeReceipt(
    QemuRestoreReceiptRead read, {
    required int observation,
    required int? observedServerSecond,
    required List<QemuRestoreTestField>? fields,
  }) {
    if (!_owner._scopeCurrent() ||
        !identical(read, receiptRead) ||
        _worker != QemuRestoreWorkerEvidence.awaitingReceipt) {
      return false;
    }
    final receipt = fields?.length == 1 && fields!.single.name == 'data'
        ? _parseReceipt(fields.single.value, observedServerSecond)
        : null;
    if (observation <= read._started ||
        !_fresh(observation) ||
        receipt == null) {
      _finishWorker(QemuRestoreWorkerEvidence.unknown);
      return false;
    }
    _receipt = receipt;
    _worker = QemuRestoreWorkerEvidence.receiptMatched;
    return true;
  }

  _DirectQemuReceipt? _parseReceipt(Object? raw, int? observedSecond) {
    if (raw is! String ||
        raw.isEmpty ||
        raw.length > 512 ||
        observedSecond == null ||
        !_plausibleQemuSecond(observedSecond) ||
        observedSecond <= _preSubmitServerSecond ||
        observedSecond - _preSubmitServerSecond > _maxQemuReceiptBracket) {
      return null;
    }
    final parts = raw.split(':');
    if (parts.length != 9 ||
        parts[0] != 'UPID' ||
        parts[1] != _node ||
        !_qemuHex8.hasMatch(parts[2]) ||
        !_qemuHex8or9.hasMatch(parts[3]) ||
        !_qemuHex8.hasMatch(parts[4]) ||
        parts[5] != 'qmrestore' ||
        parts[6] != _vmid.toString() ||
        parts[7] != '$_fixtureUser!$_fixtureToken' ||
        parts[8].isNotEmpty) {
      return null;
    }
    final pid = int.tryParse(parts[2], radix: 16);
    final processStart = int.tryParse(parts[3], radix: 16);
    final workerSecond = int.tryParse(parts[4], radix: 16);
    if (pid == null ||
        pid <= 0 ||
        processStart == null ||
        processStart <= 0 ||
        workerSecond == null ||
        // A sampled second cannot order an older worker within that second.
        workerSecond <= _preSubmitServerSecond ||
        workerSecond > observedSecond) {
      return null;
    }
    return (
      upid: raw,
      pid: pid,
      processStart: processStart,
      workerSecond: workerSecond,
    );
  }

  QemuRestoreStatusRead? beginStatusRead({required int observation}) {
    if (!_owner._scopeCurrent() ||
        _receipt == null ||
        _statusRead != null ||
        !_fresh(observation)) {
      return null;
    }
    return _statusRead = QemuRestoreStatusRead._(observation);
  }

  bool observeStatus(
    QemuRestoreStatusRead read, {
    required int observation,
    required List<QemuRestoreTestField>? fields,
  }) {
    if (!_owner._scopeCurrent() || !identical(read, _statusRead)) return false;
    final receipt = _receipt;
    _statusRead = null;
    final outcome =
        observation > read._started && _fresh(observation) && receipt != null
        ? _parseStatus(fields, receipt)
        : QemuRestoreWorkerEvidence.unknown;
    if (outcome == QemuRestoreWorkerEvidence.running) {
      _worker = outcome;
    } else {
      _finishWorker(outcome);
    }
    return outcome != QemuRestoreWorkerEvidence.unknown;
  }

  static const _statusFields = {
    'upid',
    'node',
    'type',
    'id',
    'user',
    'tokenid',
    'pid',
    'pstart',
    'starttime',
    'status',
    'exitstatus',
  };

  QemuRestoreWorkerEvidence _parseStatus(
    List<QemuRestoreTestField>? fields,
    _DirectQemuReceipt receipt,
  ) {
    const unknown = QemuRestoreWorkerEvidence.unknown;
    if (fields == null || fields.length < 10 || fields.length > 11) {
      return unknown;
    }
    final values = <String, Object?>{};
    for (final entry in fields) {
      if (!_statusFields.contains(entry.name) ||
          values.containsKey(entry.name)) {
        return unknown;
      }
      values[entry.name] = entry.value;
    }
    bool exactInt(String name, int value) =>
        values[name] is int && values[name] == value;
    bool exactString(String name, String value) =>
        values[name] is String && values[name] == value;
    if (!exactString('upid', receipt.upid) ||
        !exactString('node', _node) ||
        !exactString('type', 'qmrestore') ||
        !exactString('id', _vmid.toString()) ||
        !exactString('user', _fixtureUser) ||
        !exactString('tokenid', _fixtureToken) ||
        !exactInt('pid', receipt.pid) ||
        !exactInt('pstart', receipt.processStart) ||
        !exactInt('starttime', receipt.workerSecond)) {
      return unknown;
    }
    final status = values['status'];
    if (status is! String) return unknown;
    switch (status) {
      case 'running' when !values.containsKey('exitstatus'):
        return QemuRestoreWorkerEvidence.running;
      case 'stopped':
        return _workerExit(values['exitstatus']);
      default:
        return unknown;
    }
  }

  static QemuRestoreWorkerEvidence _workerExit(Object? value) {
    const unknown = QemuRestoreWorkerEvidence.unknown;
    if (value is! String ||
        value.isEmpty ||
        value.length > 512 ||
        value.trim() != value ||
        _qemuUnsafeExit.hasMatch(value)) {
      return unknown;
    }
    if (value == 'OK') return QemuRestoreWorkerEvidence.reportedOk;
    if (_qemuExactWarnings.hasMatch(value)) {
      return QemuRestoreWorkerEvidence.reportedWarnings;
    }
    final status = value.toLowerCase();
    if (const {
          'ok',
          'unknown',
          'running',
          'stopped',
          'unexpected status',
        }.contains(status) ||
        status.startsWith('warning') ||
        status.startsWith('unable to get last line from task log') ||
        status.startsWith('unable to extract last line') ||
        status.startsWith('unable to open file') ||
        status.startsWith('unable to read tail')) {
      return unknown;
    }
    // Only a reported non-OK terminal statement; never a cleanup guarantee.
    return QemuRestoreWorkerEvidence.reportedNonOk;
  }

  QemuRestoreTargetRead? beginTargetRead({required int observation}) {
    if (!_owner._scopeCurrent() ||
        _worker != QemuRestoreWorkerEvidence.reportedOk ||
        _targetObserved ||
        _targetRead != null ||
        !_fresh(observation)) {
      return null;
    }
    return _targetRead = QemuRestoreTargetRead._(observation);
  }

  /// Target evidence is an independent scoped read begun after exact worker
  /// OK, not proof this worker created it or that it can start safely.
  bool observeTarget(
    QemuRestoreTargetRead read, {
    required int observation,
    required QemuRestoreInventoryScope scope,
    required List<Node> nodes,
    required List<QemuRestoreFixtureGuest> guests,
  }) {
    if (!_owner._scopeCurrent() || !identical(read, _targetRead)) return false;
    _targetRead = null;
    if (observation <= read._started ||
        !_fresh(observation) ||
        scope != QemuRestoreInventoryScope.independentlyComplete ||
        nodes.length > 256 ||
        guests.length > 8192) {
      return false;
    }
    final matchingNodes = nodes
        .where((node) => node.name.trim() == _node)
        .take(2);
    final matchingGuests = guests.where((guest) => guest.vmid == _vmid).take(2);
    if (matchingNodes.length != 1 || matchingGuests.length != 1) return false;
    final node = matchingNodes.single;
    final guest = matchingGuests.single;
    _targetObserved =
        node.name == _node &&
        node.status == 'online' &&
        guest.node == _node &&
        guest.kind == 'qemu' &&
        guest.status == 'stopped' &&
        guest.reportedTemplate == false;
    return _targetObserved;
  }
}
