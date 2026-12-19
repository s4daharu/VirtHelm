import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/incident_center.dart';
import 'package:virthelm/core/incident_history.dart';
import 'package:virthelm/core/incident_shift_handoff.dart';
import 'package:virthelm/core/profile_repository.dart';

class _Vault extends Fake implements CredentialVault {}

final now = DateTime.utc(2026, 12, 19, 8);
IncidentHistoryEntry row(
  String id, {
  DateTime? first,
  DateTime? last,
  DateTime? reviewed,
  DateTime? left,
  CockpitIncidentSeverity severity = CockpitIncidentSeverity.critical,
  CockpitIncidentSource source = CockpitIncidentSource.node,
}) => IncidentHistoryEntry(
  occurrenceId: id,
  fingerprint: 'private-fingerprint',
  title: 'private-title',
  detail: 'private-detail',
  node: 'private-node',
  taskTitle: 'private-task',
  storageId: 'private-storage',
  guestVmid: 78123,
  ruleId: 'private-rule',
  firstSeen: first ?? now.subtract(const Duration(hours: 3)),
  lastSeen: last ?? now.subtract(const Duration(hours: 1)),
  reviewedAt: reviewed,
  noLongerObservedAt: left,
  severity: severity,
  source: source,
);
const filters = ShiftHistoryFilters(
  period: IncidentHistoryPeriod.day,
  textFilter: true,
  reviewed: null,
  severity: null,
  source: null,
);

void main() {
  test(
    'handoff text contains only aggregate observations for exact matching rows',
    () {
      final a = row('private-a', reviewed: now, left: now);
      final b = row(
        'private-b',
        source: CockpitIncidentSource.task,
        severity: CockpitIncidentSeverity.warning,
      );
      final other = row('private-hidden');
      final report = buildIncidentShiftHandoff(
        [a, other, b],
        [a, b],
        filters,
        now,
      )!;
      expect(report, contains('2 of 3 retained occurrences'));
      expect(report, contains('Node inventory: 1'));
      expect(report, contains('Task history: 1'));
      expect(report, contains('Critical: 1'));
      expect(report, contains('Not reviewed: 1'));
      expect(report, contains('No longer observed: 1'));
      expect(report, contains('2026-12-19T05:00:00.000Z'));
      expect(report, contains('2026-12-19T07:00:00.000Z'));
      expect(report, contains('text filter applied'));
      expect(report, isNot(contains('private')));
      expect(report, isNot(contains('78123')));
    },
  );
  test(
    'period, severity, source and review refer to the visible occurrence, not its identity group',
    () {
      final inView = row(
        'b',
        reviewed: now,
        source: CockpitIncidentSource.task,
      );
      final outside = [
        row('a', reviewed: now),
        row(
          'c',
          first: now.subtract(const Duration(days: 3)),
          last: now.subtract(const Duration(days: 2)),
          reviewed: now,
          source: CockpitIncidentSource.task,
        ),
        row('d', source: CockpitIncidentSource.task),
        row(
          'e',
          reviewed: now,
          source: CockpitIncidentSource.task,
          severity: CockpitIncidentSeverity.warning,
        ),
      ];
      const selection = ShiftHistoryFilters(
        period: IncidentHistoryPeriod.day,
        source: CockpitIncidentSource.task,
        severity: CockpitIncidentSeverity.critical,
        reviewed: true,
        textFilter: false,
      );
      final all = [inView, ...outside];
      final report = buildIncidentShiftHandoff(all, [inView], selection, now)!;
      expect(report, contains('1 of 5 retained occurrences shown.'));
      expect(report, contains('critical · reviewed'));
      expect(report, isNot(contains('text filter applied')));
      for (final excluded in outside) {
        expect(
          buildIncidentShiftHandoff(all, [inView, excluded], selection, now),
          isNull,
        );
      }
    },
  );
  test(
    'reject ambiguous or invalid roster, wrong membership or oversized source',
    () {
      final a = row('a');
      for (final bad in [
        row('a'),
        row(' A '),
        row(' '),
        row('b', last: now.add(const Duration(seconds: 1))),
        row('b', first: now),
        row('b', left: now.subtract(const Duration(hours: 2))),
        row('b', reviewed: now.add(const Duration(hours: 1))),
      ]) {
        expect(buildIncidentShiftHandoff([a, bad], [a], filters, now), isNull);
      }
      expect(buildIncidentShiftHandoff([a], [row('a')], filters, now), isNull);
      expect(buildIncidentShiftHandoff([a], [a, a], filters, now), isNull);
      expect(buildIncidentShiftHandoff([a], [], filters, now), isNull);
      expect(
        buildIncidentShiftHandoff(
          [a, ...List.generate(80, (i) => row('b$i'))],
          [a],
          filters,
          now,
        ),
        isNull,
      );
    },
  );
  test(
    'noncanonical saved timestamps stay visible but cannot supply a handoff',
    () async {
      final a = row('a').toJson()..['first_seen'] = '2026-11-31T01:00:00.000Z';
      SharedPreferences.setMockInitialValues({
        'incident_history_v1': jsonEncode({
          'p': [a],
        }),
      });
      final repo = ProfileRepository(
        await SharedPreferences.getInstance(),
        _Vault(),
      );
      final saved = repo.readIncidentHistorySnapshot('p');
      expect(saved.entries.single.occurrenceId, 'a');
      expect(saved.usableForHandoff, isFalse);
    },
  );
  test(
    'persisted ambiguity withholds handoff without changing legacy rows',
    () async {
      final a = row('a').toJson(), b = row('b').toJson();
      for (final parts in [
        [
          a,
          b,
          {'occurrence_id': ' a '},
        ],
        [a, b, a],
        [a, b, ...List.filled(79, b)],
      ]) {
        SharedPreferences.setMockInitialValues({
          'incident_history_v1': jsonEncode({'p': parts}),
        });
        final repo = ProfileRepository(
          await SharedPreferences.getInstance(),
          _Vault(),
        );
        expect(
          repo.readIncidentHistory('p').map((e) => e.occurrenceId),
          unorderedEquals(['a', 'b']),
        );
        expect(repo.readIncidentHistorySnapshot('p').usableForHandoff, isFalse);
      }
    },
  );
}
