import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_audit.dart';

const _upid = 'UPID:pve-lab:A:B:C:qmstart:101:fixture@pve:';

TrackedTask _local({String node = 'pve-lab', String upid = _upid}) =>
    TrackedTask(
      upid: upid,
      node: node,
      title: 'Start VM',
      startedAt: DateTime.utc(2026, 12, 5, 12),
      outcome: OperationOutcome.unknown,
    );

RecentServerTask _server({String node = 'pve-lab', String upid = _upid}) =>
    RecentServerTask(
      upid: upid,
      node: node,
      operation: 'qmstart',
      status: 'stopped',
      exitStatus: 'OK',
    );

void main() {
  test(
    'the exact pair keeps two independent outcomes without inferring actor',
    () {
      final audit = TaskAuditIndex([_local()], [_server()]);
      final result = audit.evidenceFor('pve-lab', _upid);
      expect(audit.hasMatch('pve-lab', _upid), isTrue);
      expect(result.session?.outcome, OperationOutcome.unknown);
      expect(result.history?.stateLabel, 'succeeded');
      expect(result.history?.actor, isNull);
    },
  );

  test(
    'does not join a similar UPID, node alias, or malformed task identity',
    () {
      final different = _upid.replaceFirst(':B:', ':D:');
      final audit = TaskAuditIndex(
        [_local()],
        [
          _server(upid: different),
          _server(node: 'other'),
          _server(node: 'PVE-LAB'),
        ],
      );
      expect(audit.hasMatch('pve-lab', _upid), isFalse);
      expect(audit.evidenceFor('pve-lab', _upid).history, isNull);
      expect(audit.evidenceFor('other', _upid).history, isNull);
      expect(audit.evidenceFor('pve-lab', different).session, isNull);
      for (final upid in [
        'UPID:pve-lab:',
        _upid.replaceFirst(':A:', ':X:'),
        '$_upid ',
      ]) {
        final invalid = TaskAuditIndex(
          [_local(upid: upid)],
          [_server(upid: upid)],
        );
        expect(invalid.hasMatch('pve-lab', upid), isFalse);
      }
    },
  );

  test('duplicate identities make only that evidence source ambiguous', () {
    final serverDuplicates = TaskAuditIndex(
      [_local()],
      [_server(), _server(), _server()],
    );
    final a = serverDuplicates.evidenceFor('pve-lab', _upid);
    expect(a.session, isNotNull);
    expect(a.history, isNull);
    expect(serverDuplicates.hasMatch('pve-lab', _upid), isFalse);

    final localDuplicates = TaskAuditIndex([_local(), _local()], [_server()]);
    final b = localDuplicates.evidenceFor('pve-lab', _upid);
    expect(b.session, isNull);
    expect(b.history, isNotNull);
    expect(localDuplicates.hasMatch('pve-lab', _upid), isFalse);
  });
}
