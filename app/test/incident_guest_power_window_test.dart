import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_power_timeline.dart';
import 'package:virthelm/core/models.dart';

import 'guest_power_timeline_test.dart' as fixture;

void main() {
  test('overlap is inclusive, based on sample not worker start alone', () {
    final sample = fixture.at;
    final receipt = sample.add(const Duration(minutes: 30));
    RecentServerTask interval(int id, int start, int end) {
      final begin = sample.add(Duration(seconds: start));
      return RecentServerTask(
        upid:
            'UPID:alpha:${id.toRadixString(16).padLeft(8, "0")}:00000001:${(begin.millisecondsSinceEpoch ~/ 1000).toRadixString(16)}:qmstart:101:audit@pve:',
        node: 'alpha',
        operation: 'qmstart',
        resourceId: '101',
        actor: 'audit@pve',
        status: 'stopped',
        exitStatus: 'OK',
        startedAt: begin,
        endedAt: sample.add(Duration(seconds: end)),
      );
    }

    final rows = [
      interval(1, -905, -900),
      interval(2, 900, 905),
      interval(3, -930, -901),
      interval(4, 901, 902),
      interval(5, -940, 940),
    ];
    GuestPowerTimeline report({int omitted = 0}) =>
        GuestPowerTimeline.fromHistory(
          inventory: Inventory(
            nodes: const [fixture.node],
            guests: const [fixture.vm],
            fetchedAt: sample,
          ),
          guest: fixture.vm,
          observedAt: receipt,
          history: ReadCollection(
            values: rows,
            omittedRecords: omitted,
            failedNodes: 1,
          ),
        )!;
    final view = report().nearSample(sample)!;
    expect(view.workers.map((w) => w.startedAt.difference(sample).inSeconds), [
      900,
      -905,
      -940,
    ]);
    expect(view.limited, isTrue);
    rows.add(interval(2, -1600, -1500));
    // An out-of-window conflicting process excludes the in-window claim.
    final disputed = report().nearSample(sample)!;
    expect(
      disputed.workers.map((w) => w.startedAt.difference(sample).inSeconds),
      [-905, -940],
    );
    final skipped = report(omitted: 1).nearSample(sample)!;
    expect(skipped.unscannable, isTrue);
    expect(skipped.workers, isEmpty);
    expect(
      report().nearSample(receipt.add(const Duration(microseconds: 1))),
      isNull,
    );
  });
}
