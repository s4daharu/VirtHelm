import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/pbs_browser.dart';

void main() {
  final then = DateTime.utc(2024, 1, 2, 12);
  final received = DateTime.utc(2024, 1, 3);
  final later = received.add(const Duration(seconds: 4));
  PbsSyncJob job({
    String id = 'sync-one',
    String namespace = 'tenant/one',
    PbsSyncDirection direction = PbsSyncDirection.pull,
    DateTime? time,
    PbsJobOutcome outcome = PbsJobOutcome.completed,
    bool incomplete = false,
  }) => (
    id: id,
    namespace: namespace,
    direction: direction,
    report: (
      outcome: outcome,
      endedAt: time,
      nextAt: null,
      incomplete: incomplete,
    ),
  );
  PbsSyncRead read(
    List<PbsSyncJob> jobs, {
    DateTime? at,
    String store = 'vault',
    bool truncated = false,
    int malformed = 0,
  }) => PbsSyncRead(
    store,
    at ?? received,
    PbsRows(items: jobs, truncated: truncated, malformed: malformed),
  );

  final original = job(time: then);
  test(
    'receipts distinguish same and later reported completion, not execution',
    () {
      final first = read([original]).select(original.id)!;
      expect(first.receivedAt, received);
      expect(first.endedAt, then);
      final unchanged = read([original], at: later).compare(first)!;
      expect(unchanged.laterCompletion, false);
      final after = read([
        job(
          time: then.add(const Duration(seconds: 1)),
          outcome: PbsJobOutcome.warnings,
        ),
      ], at: later).compare(first)!;
      expect(after.laterCompletion, true);
      expect(after.first, same(first));
      expect(after.second.receivedAt, later);
      expect(after.second.outcome, PbsJobOutcome.warnings);
    },
  );

  test('partial and ambiguous rosters never yield an exact receipt', () {
    for (final source in [
      read([original], truncated: true),
      read([original], malformed: 1),
      read([original, original]),
      read([original, job(id: 'Sync-one', time: then)]),
      read([
        original,
        job(id: 'sync-two', namespace: 'Tenant/one', time: then),
      ]),
      read([
        original,
        job(id: 'sync-two', namespace: 'tenant/../one', time: then),
      ]),
      read([original, job(id: ' sync-one', time: then)]),
      read(List.filled(pbsMaxVisibleRows + 1, original)),
    ]) {
      expect(source.select(original.id), isNull);
    }
  });
  test(
    'invalid/missing/conflicting evidence never establishes a follow-up',
    () {
      final first = read([original]).select(original.id)!;
      for (final source in [
        read([], at: later),
        read([original], store: 'Vault', at: later),
        read([original], at: received),
        read([original], at: then),
        read([job(id: 'Sync-one', time: then)], at: later),
        read([job(namespace: 'tenant/two', time: then)], at: later),
        read([job(direction: PbsSyncDirection.push, time: then)], at: later),
        read([
          job(direction: PbsSyncDirection.unconfirmed, time: then),
        ], at: later),
        read([job(time: then, outcome: PbsJobOutcome.warnings)], at: later),
        read([job(time: then, outcome: PbsJobOutcome.notReported)], at: later),
        read([job(time: then, outcome: PbsJobOutcome.unrecognized)], at: later),
        read([job(time: then, incomplete: true)], at: later),
        read([job(time: then.subtract(const Duration(seconds: 1)))], at: later),
        read([job(time: later.add(const Duration(seconds: 1)))], at: later),
        read([job(time: then.toLocal())], at: later),
        read([job(time: then.add(const Duration(milliseconds: 1)))], at: later),
        read([job()], at: later),
      ]) {
        expect(source.compare(first), isNull);
      }
    },
  );
  test(
    'strict parent identity receipt does not imply broader namespace access',
    () {
      expect(PbsSyncRead.acceptsStore(['vault', 'other'], 'vault'), isTrue);
      for (final stores in [
        ['vault', 'Vault'],
        ['vault', 'ｖault'],
        ['vault', 'vault '],
        ['other'],
      ]) {
        expect(PbsSyncRead.acceptsStore(stores, 'vault'), isFalse);
      }
      for (final names in [
        ['dept', 'Dept'],
        ['dept', 'dept'],
        ['dept/../other'],
        ['invalid name'],
      ]) {
        expect(
          PbsSyncRead.acceptsNamespaceList(PbsRows(items: names)),
          isFalse,
        );
      }
      expect(
        PbsSyncRead.acceptsNamespaceList(
          const PbsRows(items: ['dept'], truncated: true),
        ),
        isFalse,
      );
      expect(
        PbsSyncRead.acceptsNamespaceList(const PbsRows(items: ['dept', ''])),
        isTrue,
      );
    },
  );
  test('projection copies only accepted immutable observations', () {
    final jobs = [original];
    final source = read(jobs);
    jobs[0] = job(id: 'sync-other', time: then);
    expect(source.select('sync-one')?.endedAt, then);
    expect(source.select('sync-other'), isNull);
    expect(source.select('SYNC-ONE'), isNull);
  });
}
