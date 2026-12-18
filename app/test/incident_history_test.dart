import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/incident_center.dart';
import 'package:virthelm/core/incident_history.dart';
import 'package:virthelm/core/incident_triage.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';

class _EmptyVault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}

  @override
  Future<ApiCredentials?> retrieve(String id) async => null;

  @override
  Future<void> remove(String id) async {}
}

IncidentTriageRecord _record(
  CockpitIncident incident,
  DateTime firstSeen, {
  DateTime? reviewedAt,
  DateTime? departedAt,
}) => IncidentTriageRecord(
  incident: incident,
  firstSeen: firstSeen,
  lastSeen: departedAt ?? firstSeen,
  acknowledgedAt: reviewedAt,
  noLongerObservedAt: departedAt,
);

CockpitIncident _nodeIncident(String node, DateTime observedAt) =>
    CockpitIncident(
      key: 'node:$node',
      severity: CockpitIncidentSeverity.critical,
      source: CockpitIncidentSource.node,
      title: 'Node $node is offline',
      detail: 'The current inventory reports this node as offline.',
      observedAt: observedAt,
      node: node,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'history windows include exact cutoffs and omit future observations',
    () {
      final now = DateTime.utc(2026, 12, 17, 10);
      for (final (period, duration) in [
        (IncidentHistoryPeriod.day, const Duration(days: 1)),
        (IncidentHistoryPeriod.week, const Duration(days: 7)),
      ]) {
        final cutoff = now.subtract(duration);
        expect(period.includes(cutoff, now: now), isTrue);
        expect(period.includes(now, now: now), isTrue);
        expect(
          period.includes(
            cutoff.subtract(const Duration(microseconds: 1)),
            now: now,
          ),
          isFalse,
        );
        expect(
          period.includes(now.add(const Duration(microseconds: 1)), now: now),
          isFalse,
        );
      }
      expect(
        IncidentHistoryPeriod.all.includes(
          now.add(const Duration(days: 1)),
          now: now,
        ),
        isTrue,
      );
    },
  );

  test('durable task history excludes task UPIDs', () {
    final now = DateTime.utc(2026, 11, 12, 1);
    final incident = CockpitIncident(
      key: 'task:UPID:pve1:secret-task-id',
      severity: CockpitIncidentSeverity.critical,
      source: CockpitIncidentSource.task,
      title: 'Task failed: Backup VM 101',
      detail: 'pve1 • UPID:pve1:secret-task-id • Exit ERROR',
      observedAt: now,
      node: 'pve1',
      taskUpid: 'UPID:pve1:secret-task-id',
      taskTitle: 'Backup VM 101',
      guestKind: 'qemu',
      guestVmid: 101,
    );

    final history = reconcileIncidentHistory(
      const <IncidentHistoryEntry>[],
      [_record(incident, now, reviewedAt: now)],
      complete: false,
      now: now,
    );

    expect(history, hasLength(1));
    final encoded = jsonEncode(history.single.toJson());
    expect(encoded, isNot(contains('UPID:')));
    expect(encoded, isNot(contains('secret-task-id')));
    expect(history.single.taskTitle, 'Backup VM 101');
    expect(history.single.wasReviewed, isTrue);
  });

  test('new and updated saved task incidents omit raw server errors', () {
    final now = DateTime.utc(2026, 11, 12, 1);
    const rawError = 'private fixture message from a remote backup';
    final task = RecentServerTask.fromApi({
      'upid': 'UPID:pve1:fixture-task',
      'type': 'vzdump',
      'id': '101',
      'status': 'stopped',
      'exitstatus': rawError,
      'endtime': now.millisecondsSinceEpoch ~/ 1000,
    }, node: 'pve1');
    final incident = failedServerTaskIncidents([task]).single;
    expect(incident.detail, contains(rawError));

    final record = _record(incident, now, reviewedAt: now);
    final created = IncidentHistoryEntry.fromRecord(record, 'occurrence-1');
    final updated = created.updatedFrom(record);
    for (final entry in [created, updated]) {
      expect(entry.detail, savedTaskIncidentDetail);
      expect(jsonEncode(entry.toJson()), isNot(contains(rawError)));
      expect(entry.taskTitle, 'Backup guest • 101');
      expect(entry.firstSeen, now);
      expect(entry.wasReviewed, isTrue);
      expect(entry.occurrenceId, 'occurrence-1');
    }
  });

  test(
    'startup rewrites legacy details without changing other history',
    () async {
      const key = 'incident_history_v1';
      final now = DateTime.utc(2026, 11, 12, 1);
      final node = IncidentHistoryEntry.fromRecord(
        _record(_nodeIncident('pve1', now), now),
        'node-1',
      ).toJson();
      final legacy = {
        ...node,
        'occurrence_id': 'task-1',
        'source': 'task',
        'title': 'Task failed: Backup guest',
        'detail': 'private fixture text',
        'reviewed_at': now.toIso8601String(),
      };
      SharedPreferences.setMockInitialValues({
        key: jsonEncode({
          'one': [legacy, node],
          'two': [
            {...legacy, 'detail': 'second private fixture'},
          ],
        }),
      });
      final prefs = await SharedPreferences.getInstance();
      final repository = ProfileRepository(prefs, _EmptyVault());
      final before = repository.readIncidentHistory('one');
      expect(
        before
            .firstWhere((item) => item.source == CockpitIncidentSource.task)
            .detail,
        savedTaskIncidentDetail,
      );
      final controller = AppController(repository: repository);
      addTearDown(controller.dispose);
      await controller.initialize();
      // A later operation on the same repository drains the scheduled upgrade.
      await repository.saveIncidentHistory('missing', const []);
      final expected = {...legacy, 'detail': savedTaskIncidentDetail};
      expect(jsonDecode(prefs.getString(key)!), {
        'one': [expected, node],
        'two': [expected],
      });
      final taskEntry = repository.readIncidentHistory('two').single;
      expect(taskEntry.wasReviewed, isTrue);
      expect(taskEntry.occurrenceId, 'task-1');
    },
  );

  test('partial evidence cannot close history and reappearance is new', () {
    final t0 = DateTime.utc(2026, 11, 12, 1);
    var history = reconcileIncidentHistory(
      const <IncidentHistoryEntry>[],
      [_record(_nodeIncident('pve1', t0), t0)],
      complete: false,
      now: t0,
    );
    final firstId = history.single.occurrenceId;

    history = reconcileIncidentHistory(
      history,
      const <IncidentTriageRecord>[],
      complete: false,
      now: t0.add(const Duration(minutes: 1)),
    );
    expect(history.single.isOpen, isTrue);

    history = reconcileIncidentHistory(
      history,
      const <IncidentTriageRecord>[],
      complete: true,
      now: t0.add(const Duration(minutes: 2)),
    );
    expect(history.single.isOpen, isFalse);
    expect(
      history.single.lifecycleLabel,
      contains('recovery was not verified'),
    );

    final t1 = t0.add(const Duration(minutes: 3));
    history = reconcileIncidentHistory(
      history,
      [_record(_nodeIncident('pve1', t1), t1)],
      complete: true,
      now: t1,
    );
    expect(history, hasLength(2));
    expect(history.first.isOpen, isTrue);
    expect(history.first.occurrenceId, isNot(firstId));
  });

  test('retained Earlier records cannot consume a second history slot', () {
    final t0 = DateTime.utc(2026, 12, 18);
    final t1 = t0.add(const Duration(minutes: 1));
    final ledger = IncidentTriageLedger();
    final recurring = _nodeIncident('returning', t1);
    final unrelated = [
      for (var i = 0; i < maxPersistedIncidentHistory - 1; i++)
        _nodeIncident('older-$i', t0),
    ];
    var history = <IncidentHistoryEntry>[];
    void capture(DateTime now, {required bool complete}) {
      history = reconcileIncidentHistory(
        history,
        [...ledger.current, ...ledger.earlier],
        complete: complete,
        now: now,
      );
    }

    ledger.observe(unrelated, complete: true, now: t0);
    capture(t0, complete: true);
    ledger.observe([recurring], complete: true, now: t1);
    capture(t1, complete: true);
    final originalIds = {for (final entry in history) entry.occurrenceId};
    ledger.observe([], complete: true, now: t1);
    capture(t1, complete: true);
    Map<String, Object?> saved() => {
      for (final item in history) item.occurrenceId: item.toJson(),
    };
    final expected = saved();
    expect(expected.keys, unorderedEquals(originalIds));
    expect(expected, hasLength(maxPersistedIncidentHistory));
    expect(history.where((e) => e.node == 'returning'), hasLength(1));
    final closed = history.singleWhere((e) => e.node == 'returning');
    expect(closed.noLongerObservedAt, t1);
    for (final complete in [false, true]) {
      capture(t1.add(const Duration(hours: 1)), complete: complete);
      final replayed = saved();
      expect(replayed.keys, unorderedEquals(originalIds));
      for (final id in originalIds) {
        expect(replayed[id], expected[id]);
      }
    }
  });

  test(
    'same-time recurrence stays separate after retained Earlier capture',
    () {
      final t = DateTime.utc(2026, 12, 18);
      final ledger = IncidentTriageLedger();
      final signal = _nodeIncident('pve1', t);
      var history = <IncidentHistoryEntry>[];
      void capture() {
        history = reconcileIncidentHistory(
          history,
          [...ledger.current, ...ledger.earlier],
          complete: true,
          now: t,
        );
      }

      ledger.observe([signal], complete: true, now: t);
      ledger.setAcknowledged(signal.key, true, now: t);
      capture();
      final firstId = history.single.occurrenceId;
      ledger.observe([], complete: true, now: t);
      capture();
      capture();
      ledger.observe([signal], complete: true, now: t);
      capture();
      expect(history, hasLength(2));
      expect(
        history.singleWhere((entry) => !entry.isOpen).occurrenceId,
        firstId,
      );
      final current = history.singleWhere((entry) => entry.isOpen);
      expect(current.occurrenceId, isNot(firstId));
      expect(current.wasReviewed, isFalse);
    },
  );

  test('durable history remains bounded newest first', () {
    final t0 = DateTime.utc(2026, 11, 12);
    final records = <IncidentTriageRecord>[
      for (var i = 0; i < maxPersistedIncidentHistory + 20; i++)
        _record(
          _nodeIncident('pve$i', t0.add(Duration(minutes: i))),
          t0.add(Duration(minutes: i)),
        ),
    ];

    final history = reconcileIncidentHistory(
      const <IncidentHistoryEntry>[],
      records,
      complete: false,
      now: t0.add(const Duration(hours: 3)),
    );

    expect(history, hasLength(maxPersistedIncidentHistory));
    expect(history.first.node, 'pve99');
    expect(history.last.node, 'pve20');
  });

  test(
    'repository isolates history by profile and purges it on deletion',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repository = ProfileRepository(prefs, _EmptyVault());
      const credentials = ApiCredentials(
        tokenId: 'root@pam!mobile',
        secret: 'secret',
      );
      const one = ConnectionProfile(
        id: 'one',
        name: 'One',
        endpoint: 'https://one.invalid',
      );
      const two = ConnectionProfile(
        id: 'two',
        name: 'Two',
        endpoint: 'https://two.invalid',
      );
      await repository.save(one, credentials);
      await repository.save(two, credentials);

      final now = DateTime.utc(2026, 11, 12, 2);
      final history = reconcileIncidentHistory(
        const <IncidentHistoryEntry>[],
        [_record(_nodeIncident('pve1', now), now)],
        complete: false,
        now: now,
      );
      await repository.saveIncidentHistory(one.id, history);

      expect(repository.readIncidentHistory(one.id), hasLength(1));
      expect(repository.readIncidentHistory(two.id), isEmpty);

      await repository.delete(one.id);
      expect(repository.readIncidentHistory(one.id), isEmpty);
      expect(repository.readIncidentHistory(two.id), isEmpty);
    },
  );
}
