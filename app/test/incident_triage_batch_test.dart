import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/notification_navigation.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';

const _profile = ConnectionProfile(
  id: 'one',
  name: 'Fixture',
  endpoint: 'https://fixture.invalid',
);
const _credentials = ApiCredentials(
  tokenId: 'fixture@pve!offline',
  secret: 'not-a-real-token',
);

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}

  @override
  Future<ApiCredentials?> retrieve(String id) async => _credentials;

  @override
  Future<void> remove(String id) async {}
}

class _Gateway implements PveGateway {
  bool firstOffline = true;

  @override
  Future<String> version() async => '9.2.0';

  @override
  Future<Inventory> inventory() async => Inventory.fromResources([
    {
      'type': 'node',
      'node': 'pve1',
      'status': firstOffline ? 'offline' : 'online',
    },
    {'type': 'node', 'node': 'pve2', 'status': 'offline'},
  ]);

  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async => ReadCollection(values: const []);

  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection(values: const []);

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DelayedResolver implements IncidentNavigationTargetResolver {
  final response = Completer<String?>();

  @override
  Future<String?> resolveIncidentTarget({
    required String profileId,
    required String targetHash,
    required Iterable<IncidentNavigationCandidate> candidates,
  }) {
    expect(candidates.map((candidate) => candidate.key), contains('node:pve1'));
    return response.future;
  }
}

Future<(AppController, _Gateway)> _open({
  IncidentNavigationTargetResolver? resolver,
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final repo = ProfileRepository(prefs, _Vault());
  await repo.save(_profile, _credentials);
  await repo.setActive(_profile.id);
  final gateway = _Gateway();
  final controller = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
    incidentNavigationTargetResolver: resolver,
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  expect(controller.incidents, hasLength(2));
  return (controller, gateway);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'refresh and review do not replay departed history occurrences',
    () async {
      final (controller, gateway) = await _open();
      gateway.firstOffline = false;
      await controller.refresh();
      final first = controller.incidentHistory.singleWhere(
        (e) => e.node == 'pve1',
      );
      expect(first.isOpen, isFalse);
      expect(
        first.noLongerObservedAt,
        controller.earlierIncidentTriage.single.noLongerObservedAt,
      );
      final saved = first.toJson();
      final current = controller.currentIncidentTriage.single;
      expect(
        controller.setIncidentAcknowledged(
          current,
          true,
          expectedSession: controller.incidentReviewSession!,
        ),
        isTrue,
      );
      await controller.refresh();
      expect(
        controller.incidentHistory
            .where((e) => e.node == 'pve1')
            .map((e) => e.toJson()),
        [saved],
      );

      gateway.firstOffline = true;
      await controller.refresh();
      final observed = controller.incidentHistory.where(
        (e) => e.node == 'pve1',
      );
      expect(observed, hasLength(2));
      expect(observed.singleWhere((e) => !e.isOpen).toJson(), saved);
      expect(
        observed.singleWhere((e) => e.isOpen).occurrenceId,
        isNot(first.occurrenceId),
      );
      // Drain the fixture repository's serialized writes before reading back.
      await controller.repository.setActive(_profile.id);
      expect(
        controller.repository
            .readIncidentHistory(_profile.id)
            .where((e) => e.node == 'pve1')
            .map((e) => e.toJson()),
        observed.map((e) => e.toJson()),
      );
    },
  );

  test('batch review accepts only continuous selected occurrences', () async {
    final (controller, gateway) = await _open();
    final review = controller.incidentReviewSession!;
    final shown = controller.currentIncidentTriage;
    final oldFirst = shown.singleWhere((r) => r.incident.key == 'node:pve1');
    gateway.firstOffline = false;
    await controller.refresh();
    expect(
      controller.earlierIncidentTriage.map((r) => r.incident.key),
      contains('node:pve1'),
    );
    gateway.firstOffline = true;
    await controller.refresh();
    expect(controller.incidentReviewSession, review);
    expect(controller.incidents, hasLength(2));

    expect(
      controller.setIncidentAcknowledged(
        oldFirst,
        true,
        expectedSession: review,
      ),
      isFalse,
    );
    expect(
      controller.acknowledgeIncidents([
        ...shown,
        ...shown,
      ], expectedSession: review),
      1,
    );
    expect(
      controller.currentIncidentTriage
          .where((r) => r.isAcknowledged)
          .map((r) => r.incident.key),
      ['node:pve2'],
    );

    final current = controller.currentIncidentTriage.singleWhere(
      (r) => r.incident.key == 'node:pve1',
    );
    expect(
      controller.setIncidentAcknowledged(
        current,
        true,
        expectedSession: review,
      ),
      isTrue,
    );
    expect(
      controller.setIncidentAcknowledged(
        current,
        false,
        expectedSession: review,
      ),
      isFalse,
    );
    expect(
      controller.currentIncidentTriage.every((r) => r.isAcknowledged),
      isTrue,
    );
  });

  test(
    'pending notification cannot select a recurrent signal with the same key',
    () async {
      final resolver = _DelayedResolver();
      final (controller, gateway) = await _open(resolver: resolver);
      final pending = controller.resolveIncidentNavigationTarget(
        'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc',
      );
      gateway.firstOffline = false;
      await controller.refresh();
      gateway.firstOffline = true;
      await controller.refresh();
      expect(controller.incidents.map((x) => x.key), contains('node:pve1'));
      resolver.response.complete('node:pve1');
      expect(await pending, isNull);
    },
  );

  test('review expires when the app backgrounds or changes profile', () async {
    final (controller, _) = await _open();
    final review = controller.incidentReviewSession!;
    final shown = controller.currentIncidentTriage;
    controller.setForeground(false);
    expect(controller.acknowledgeIncidents(shown, expectedSession: review), 0);
    controller.setForeground(true);
    expect(controller.acknowledgeIncidents(shown, expectedSession: review), 0);

    final resumed = controller.incidentReviewSession!;
    controller.active = const ConnectionProfile(
      id: 'another',
      name: 'Other',
      endpoint: 'https://other.invalid',
    );
    expect(controller.acknowledgeIncidents(shown, expectedSession: resumed), 0);
    expect(
      controller.currentIncidentTriage.any((r) => r.isAcknowledged),
      isFalse,
    );
  });
}
