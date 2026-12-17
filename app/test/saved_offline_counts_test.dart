import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/offline_overview.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';

class _Vault implements CredentialVault {
  int accesses = 0;
  ApiCredentials? value = credentials;

  @override
  Future<void> store(String id, ApiCredentials credentials) async => accesses++;

  @override
  Future<ApiCredentials?> retrieve(String id) async {
    accesses++;
    return value;
  }

  @override
  Future<void> remove(String id) async => accesses++;
}

class _UnconfirmedCountsPreferences implements SharedPreferences {
  _UnconfirmedCountsPreferences(this.delegate);
  final SharedPreferences delegate;
  final started = Completer<void>();
  final resume = Completer<void>();
  bool hold = false;
  bool loseAck = false;
  bool loseConsentAck = false;

  @override
  Object? get(String key) => delegate.get(key);

  @override
  Future<bool> setString(String key, String value) async {
    if (key != countKey) return delegate.setString(key, value);
    if (hold) {
      started.complete();
      await resume.future;
    }
    // The platform may have saved bytes even when it cannot confirm delivery.
    await delegate.setString(key, value);
    return !loseAck;
  }

  @override
  Future<bool> setBool(String key, bool value) async {
    final result = await delegate.setBool(key, value);
    return !loseConsentAck && result;
  }

  @override
  Future<bool> remove(String key) => delegate.remove(key);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RejectedRead implements PveGateway {
  _RejectedRead(this.rejectVersion);
  final bool rejectVersion;
  @override
  Future<String> version() async {
    if (rejectVersion) throw const PveFailure('Rejected', status: 401);
    return '9.2.1';
  }

  @override
  Future<Inventory> inventory() async =>
      throw const PveFailure('Rejected', status: 401);
  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const credentials = ApiCredentials(tokenId: 'me@pve!app', secret: 'secret');
const profile = ConnectionProfile(
  id: 'test-local-slot',
  name: 'Local label',
  endpoint: 'https://counts.invalid:8006',
);
const countKey = 'offline_counts_v1:test-local-slot';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late ProfileRepository repo;
  late _Vault vault;
  late OfflineOverview sample;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    vault = _Vault();
    repo = ProfileRepository(prefs, vault);
    await repo.save(profile, credentials);
    await repo.setOfflineOverviewEnabled(profile.id, true);
    sample = OfflineOverview(
      fetchedAt: DateTime.now(),
      totalNodes: 4,
      onlineNodes: 2,
      totalGuests: 15,
      runningGuests: 7,
      stoppedGuests: 5,
    );
  });

  test('only an acknowledged same-run save can be reviewed', () async {
    await prefs.setString(countKey, jsonEncode(sample.toJson()));
    expect(repo.readOfflineOverview(profile.id)?.totalGuests, 15);
    expect(repo.reviewSavedOfflineCounts(profile), isNull);
    await repo.saveOfflineOverview(profile.id, sample);
    final review = repo.reviewSavedOfflineCounts(profile);
    expect(
      review,
      isNotNull,
      reason: 'An acknowledged count save is reviewable',
    );
    final before = vault.accesses;
    expect(
      (await repo.readReviewedOfflineCounts(
        review!,
        now: DateTime.now,
        authorize: () => true,
      ))?.totalGuests,
      15,
    );
    expect(
      await repo.readReviewedOfflineCounts(
        review,
        now: DateTime.now,
        authorize: () => true,
      ),
      isNull,
      reason: 'Approval is single-use',
    );
    expect(vault.accesses, before);
    expect(
      ProfileRepository(prefs, vault).reviewSavedOfflineCounts(profile),
      isNull,
    );
  });

  test(
    'a raw-identical saved snapshot retires old reviews synchronously',
    () async {
      await repo.saveOfflineOverview(profile.id, sample);
      final review = repo.reviewSavedOfflineCounts(profile)!;
      final replacing = repo.saveOfflineOverview(profile.id, sample);
      expect(
        repo.savedOfflineCountsReviewCurrent(review, DateTime.now()),
        isFalse,
      );
      await replacing;
      expect(
        repo.savedOfflineCountsReviewCurrent(review, DateTime.now()),
        isFalse,
      );
      expect(
        await repo.readReviewedOfflineCounts(
          review,
          now: DateTime.now,
          authorize: () => true,
        ),
        isNull,
      );
      expect(repo.reviewSavedOfflineCounts(profile), isNotNull);
    },
  );

  test(
    'opt-out, revocation and config edit cannot revive observed counts',
    () async {
      await repo.saveOfflineOverview(profile.id, sample);
      final review = repo.reviewSavedOfflineCounts(profile)!;
      final disabling = repo.setOfflineOverviewEnabled(profile.id, false);
      expect(
        repo.savedOfflineCountsReviewCurrent(review, DateTime.now()),
        isFalse,
      );
      await disabling;
      await repo.setOfflineOverviewEnabled(profile.id, true);
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
      await repo.saveOfflineOverview(profile.id, sample);
      final auth = repo.reviewSavedOfflineCounts(profile)!;
      repo.retireSavedOfflineCounts(profile.id);
      expect(
        repo.savedOfflineCountsReviewCurrent(auth, DateTime.now()),
        isFalse,
      );
      await repo.saveOfflineOverview(profile.id, sample);
      final editing = repo.updateConfigurationMetadata(profile);
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
      await editing;
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
    },
  );

  test(
    'wrong identity, duplicate metadata, future and exact expiry are excluded',
    () async {
      await repo.saveOfflineOverview(profile.id, sample);
      final review = repo.reviewSavedOfflineCounts(profile)!;
      expect(
        repo.savedOfflineCountsReviewCurrent(
          review,
          sample.fetchedAt.subtract(const Duration(seconds: 1)),
        ),
        isFalse,
      );
      expect(
        repo.savedOfflineCountsReviewCurrent(
          review,
          sample.fetchedAt.add(OfflineOverview.maxAge),
        ),
        isFalse,
      );
      await prefs.setString(
        'profile_metadata_v1',
        jsonEncode([profile.toJson(), profile.toJson()]),
      );
      expect(repo.readProfiles(), hasLength(1));
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
      expect(
        repo.savedOfflineCountsReviewCurrent(review, DateTime.now()),
        isFalse,
      );
    },
  );
  test(
    'optimistic bytes after a lost save acknowledgement cannot be reviewed',
    () async {
      final unconfirmed = _UnconfirmedCountsPreferences(prefs);
      repo = ProfileRepository(unconfirmed, vault);
      await repo.saveOfflineOverview(profile.id, sample);
      final previous = repo.reviewSavedOfflineCounts(profile)!;
      unconfirmed.loseAck = true;
      await expectLater(
        repo.saveOfflineOverview(profile.id, sample),
        throwsStateError,
      );
      expect(repo.readOfflineOverview(profile.id)?.totalGuests, 15);
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
      expect(
        repo.savedOfflineCountsReviewCurrent(previous, DateTime.now()),
        isFalse,
      );
    },
  );

  test('an in-flight save cannot reissue a review after retirement', () async {
    final delayed = _UnconfirmedCountsPreferences(prefs);
    repo = ProfileRepository(delayed, vault);
    await repo.saveOfflineOverview(profile.id, sample);
    final previous = repo.reviewSavedOfflineCounts(profile)!;
    delayed.hold = true;
    final pending = repo.saveOfflineOverview(profile.id, sample);
    await delayed.started.future;
    expect(
      repo.savedOfflineCountsReviewCurrent(previous, DateTime.now()),
      isFalse,
    );
    repo.retireSavedOfflineCounts(profile.id);
    delayed.resume.complete();
    await pending;
    expect(repo.reviewSavedOfflineCounts(profile), isNull);
  });
  test(
    'existing saved Connection Test retires a known 401 without clearing Home data',
    () async {
      for (final rejectVersion in [false, true]) {
        await repo.saveOfflineOverview(profile.id, sample);
        final review = repo.reviewSavedOfflineCounts(profile)!;
        final controller = AppController(
          repository: repo,
          gatewayFactory: (_, _) => _RejectedRead(rejectVersion),
        );
        addTearDown(controller.dispose);
        final before = vault.accesses;
        if (rejectVersion) {
          await expectLater(
            controller.testSavedConnection(profile.id),
            throwsA(isA<PveFailure>()),
          );
        } else {
          expect(
            (await controller.testSavedConnection(profile.id)).inventoryStatus,
            401,
          );
        }
        expect(
          repo.savedOfflineCountsReviewCurrent(review, DateTime.now()),
          isFalse,
        );
        expect(repo.reviewSavedOfflineCounts(profile), isNull);
        expect(repo.readOfflineOverview(profile.id)?.totalGuests, 15);
        expect(vault.accesses, before + 1); // Only the existing Test lookup.
      }
    },
  );
  test(
    'observed expiry or wall rollback cannot be reopened by correcting clock',
    () async {
      await repo.saveOfflineOverview(profile.id, sample);
      final review = repo.reviewSavedOfflineCounts(profile)!;
      final cutoff = sample.fetchedAt.add(OfflineOverview.maxAge);
      expect(repo.savedOfflineCountsReviewCurrent(review, cutoff), isFalse);
      expect(
        repo.savedOfflineCountsReviewCurrent(review, DateTime.now()),
        isFalse,
      );
      expect(repo.reviewSavedOfflineCounts(profile), isNull);

      await repo.saveOfflineOverview(profile.id, sample);
      final again = repo.reviewSavedOfflineCounts(profile)!;
      final later = DateTime.now().add(const Duration(hours: 1));
      expect(repo.savedOfflineCountsReviewCurrent(again, later), isTrue);
      expect(
        repo.savedOfflineCountsReviewCurrent(
          again,
          later.subtract(const Duration(minutes: 1)),
        ),
        isFalse,
      );
      expect(repo.savedOfflineCountsReviewCurrent(again, later), isFalse);
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
    },
  );
  test(
    'unopened count acknowledgement expires on elapsed time even if wall time does not advance',
    () async {
      var elapsed = Duration.zero;
      repo = ProfileRepository(
        prefs,
        vault,
        countPreviewElapsed: () => elapsed,
      );
      await repo.saveOfflineOverview(profile.id, sample);
      final frozenWall = DateTime.now();
      elapsed += OfflineOverview.maxAge;
      expect(repo.reviewSavedOfflineCounts(profile, now: frozenWall), isNull);
      elapsed =
          Duration.zero; // A broken/replaced time source cannot revive it.
      expect(repo.reviewSavedOfflineCounts(profile, now: frozenWall), isNull);
    },
  );

  test(
    'structural losses retire exactly the observed acknowledgement, not a wrong caller',
    () async {
      await repo.saveOfflineOverview(profile.id, sample);
      final original = repo.reviewSavedOfflineCounts(profile)!;
      const wrongAlias = ConnectionProfile(
        id: 'test-local-slot',
        name: 'Not reviewed',
        endpoint: 'https://other.invalid:8006',
      );
      expect(repo.reviewSavedOfflineCounts(wrongAlias), isNull);
      expect(
        repo.savedOfflineCountsReviewCurrent(original, DateTime.now()),
        isTrue,
      );
      final raw = prefs.getString(countKey)!;
      await prefs.setString(countKey, '{}');
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
      await prefs.setString(countKey, raw);
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
      expect(
        repo.savedOfflineCountsReviewCurrent(original, DateTime.now()),
        isFalse,
      );

      await repo.saveOfflineOverview(profile.id, sample);
      final persisted = prefs.getString('profile_metadata_v1')!;
      await prefs.setString(
        'profile_metadata_v1',
        jsonEncode([wrongAlias.toJson()]),
      );
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
      await prefs.setString('profile_metadata_v1', persisted);
      expect(repo.reviewSavedOfflineCounts(profile), isNull);
    },
  );

  test('an optimistic consent flag cannot enable new count reviews', () async {
    final uncertain = _UnconfirmedCountsPreferences(prefs);
    repo = ProfileRepository(uncertain, vault);
    await repo.setOfflineOverviewEnabled(profile.id, false);
    uncertain.loseConsentAck = true;
    await expectLater(
      repo.setOfflineOverviewEnabled(profile.id, true),
      throwsStateError,
    );
    expect(
      repo.offlineOverviewEnabled(profile.id),
      isTrue,
    ); // Existing policy unchanged.
    await repo.saveOfflineOverview(profile.id, sample);
    expect(repo.reviewSavedOfflineCounts(profile), isNull);
  });

  test(
    'shared saved credential lease retires only the preview on missing or invalid token',
    () async {
      for (final value in [
        null,
        const ApiCredentials(tokenId: 'invalid', secret: 'invalid'),
      ]) {
        await repo.saveOfflineOverview(profile.id, sample);
        final review = repo.reviewSavedOfflineCounts(profile)!;
        final controller = AppController(repository: repo);
        addTearDown(controller.dispose);
        final before = vault.accesses;
        vault.value = value;
        final lease = controller.observeSavedCredential(profile.id)!;
        expect(
          await controller.readObservedSavedCredential(lease),
          same(value),
        );
        expect(vault.accesses, before + 1);
        expect(
          repo.savedOfflineCountsReviewCurrent(review, DateTime.now()),
          isFalse,
        );
        expect(repo.readOfflineOverview(profile.id)?.totalGuests, 15);
      }
    },
  );
}
