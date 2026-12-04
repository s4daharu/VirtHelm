import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/task_history_filter.dart';

void main() {
  const tasks = <RecentServerTask>[
    RecentServerTask(
      node: 'pve1',
      upid: 'UPID:pve1:1:2:3:qmstart:101:user@pve:',
      operation: 'qmstart',
      resourceId: '101',
      status: 'stopped',
      exitStatus: 'OK',
    ),
    RecentServerTask(
      node: 'pve2',
      upid: 'UPID:pve2:1:2:3:vzshutdown:202:user@pve:',
      operation: 'vzshutdown',
      resourceId: '202',
      status: 'stopped',
      exitStatus: 'command failed',
    ),
    RecentServerTask(
      node: 'pve1',
      upid: 'UPID:pve1:1:2:3:qmstop:103:user@pve:',
      operation: 'qmstop',
      resourceId: '103',
      status: 'stopped',
    ),
    RecentServerTask(
      node: 'pve3',
      upid: 'UPID:pve3:1:2:3:qmreboot:104:user@pve:',
      operation: 'qmreboot',
      resourceId: '104',
      status: 'running',
    ),
  ];

  test('default view preserves backend ordering without modifying inputs', () {
    final visible = TaskHistoryIndex(tasks).visible();
    expect(visible, orderedEquals(tasks));
    expect(identical(visible, tasks), isFalse);
    expect(() => visible.clear(), throwsUnsupportedError);
    expect(tasks.length, 4);
  });

  test(
    'search trims and matches operation labels, raw types, nodes and ids',
    () {
      expect(
        TaskHistoryIndex(
          tasks,
        ).visible(search: '  START VM  ').map((t) => t.resourceId),
        ['101'],
      );
      expect(
        TaskHistoryIndex(
          tasks,
        ).visible(search: 'vzshutdown').map((t) => t.resourceId),
        ['202'],
      );
      expect(
        TaskHistoryIndex(
          tasks,
        ).visible(search: 'PVE1').map((t) => t.resourceId),
        ['101', '103'],
      );
      expect(
        TaskHistoryIndex(tasks).visible(search: '202').map((t) => t.resourceId),
        ['202'],
      );
      expect(TaskHistoryIndex(tasks).visible(search: 'not-present'), isEmpty);
    },
  );

  test('state filters distinguish failed and unknown terminal outcomes', () {
    for (final (filter, expectedId) in [
      (ServerTaskStateFilter.succeeded, '101'),
      (ServerTaskStateFilter.failed, '202'),
      (ServerTaskStateFilter.unknown, '103'),
      (ServerTaskStateFilter.running, '104'),
    ]) {
      expect(
        TaskHistoryIndex(tasks).visible(status: filter).single.resourceId,
        expectedId,
      );
    }
  });

  test('node, state and text compose without restoring hidden tasks', () {
    expect(
      TaskHistoryIndex(tasks)
          .visible(
            node: 'pve1',
            search: '103',
            status: ServerTaskStateFilter.unknown,
          )
          .map((task) => task.resourceId),
      ['103'],
    );
    expect(
      TaskHistoryIndex(
        tasks,
      ).visible(node: 'pve2', status: ServerTaskStateFilter.succeeded),
      isEmpty,
    );
    expect(TaskHistoryIndex(tasks).visible(node: 'pve404'), isEmpty);
  });

  test('server actor identities are validated and never guessed from UPID', () {
    RecentServerTask parse(Map<String, Object?> fields) =>
        RecentServerTask.fromApi({
          'upid': 'UPID:pve1:1:2:3:qmstart:101:other@pve:',
          ...fields,
        }, node: 'pve1');
    expect(parse({'user': 'Alex@pve'}).actor, 'Alex@pve');
    expect(
      parse({'user': 'alex@pam', 'tokenid': 'ci.agent-1'}).actor,
      'alex@pam!ci.agent-1',
    );
    expect(parse({'user': 'alex@pam!ci'}).actor, 'alex@pam!ci');
    expect(parse({'user': 'alex@pam!ci', 'tokenid': 'conflict'}).actor, isNull);
    expect(parse({'user': 'alex@pam', 'tokenid': 'ci=SECRET'}).actor, isNull);
    expect(parse({'user': 'alex@pam', 'tokenid': ''}).actor, isNull);
    expect(parse({'user': 'alex\u202E@pam'}).actor, isNull);
    expect(parse({'user': 'alex@pam\n'}).actor, isNull);
    expect(parse({'user': 17}).actor, isNull);
    expect(parse({}).actor, isNull);
  });

  test(
    '200-task index keeps actor, node, status and text filters independent',
    () {
      final batch = List.generate(
        200,
        (i) => RecentServerTask(
          node: 'pve${i % 5}',
          upid: 'UPID:fixture:$i',
          operation: 'qmstart',
          resourceId: 'vm-$i',
          actor: const ['Alex@pam!ci', 'Alex@pam', 'alex@pam!ci', null][i % 4],
          status: 'stopped',
          exitStatus: const ['OK', 'failure', null][i % 3],
        ),
      );
      final index = TaskHistoryIndex(batch);
      expect(index.nodes, ['pve0', 'pve1', 'pve2', 'pve3', 'pve4']);
      expect(index.actors, ['Alex@pam', 'Alex@pam!ci', 'alex@pam!ci']);
      expect(index.count(ServerTaskStateFilter.succeeded), 67);
      expect(index.count(ServerTaskStateFilter.failed), 67);
      expect(index.count(ServerTaskStateFilter.unknown), 66);
      expect(index.count(ServerTaskStateFilter.all), 200);
      expect(index.hasUnknownActor, isTrue);
      expect(index.visible(actor: unknownTaskActor).length, 50);
      const actor = (applied: true, actor: 'Alex@pam!ci');
      final result = index.visible(
        node: 'pve0',
        status: ServerTaskStateFilter.succeeded,
        actor: actor,
        search: ' START VM ',
      );
      expect(result.map((row) => row.resourceId), [
        'vm-0',
        'vm-60',
        'vm-120',
        'vm-180',
      ]);
      expect(
        identical(
          result,
          index.visible(
            node: 'pve0',
            status: ServerTaskStateFilter.succeeded,
            actor: actor,
            search: 'start vm',
          ),
        ),
        isTrue,
      );
      expect(index.visible(actor: actor).length, 50);
      expect(
        index.visible(actor: (applied: true, actor: 'missing@pve')),
        isEmpty,
      );
      expect(index.visible(node: 'not-visible'), isEmpty);
    },
  );
}
