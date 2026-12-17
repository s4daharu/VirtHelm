import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/ui/lxc_create_page.dart';
import 'package:virthelm/ui/qemu_create_page.dart';
import 'package:virthelm/ui/template_clone_page.dart';

class _Vault implements CredentialVault {
  @override
  Future<void> store(String id, ApiCredentials credentials) async {}
  @override
  Future<ApiCredentials?> retrieve(String id) async => null;
  @override
  Future<void> remove(String id) async {}
}

class _Controller extends AppController {
  _Controller(ProfileRepository repository) : super(repository: repository);

  int testGeneration = 1;
  int submissions = 0;
  QemuCreateRequest? submitted;
  Completer<int?>? suggestion;
  Completer<GuestCreateReadiness?>? readiness;
  int readinessReads = 0;
  int foregroundEpoch = 0;
  final _configuration = Object();
  Completer<GuestCreateReadiness?>? cloneReadiness;
  int cloneReadinessReads = 0;
  GuestCloneRequest? submittedClone;
  Completer<void>? cloneSubmitGate;

  @override
  GuestCloneReviewScope? guestCloneReviewScope({
    required String profileId,
    required int generation,
    required Guest source,
    required GuestCloneRequest request,
  }) {
    final observed = inventory;
    if (observed == null ||
        generation != testGeneration ||
        profileId != active?.id ||
        !observed.guests.any((guest) => identical(source, guest))) {
      return null;
    }
    return (
      session: (
        connection: (
          profileId: profileId,
          generation: generation,
          networkEpoch: 0,
          authEpoch: 0,
          configuration: _configuration,
        ),
        foregroundEpoch: foregroundEpoch,
      ),
      inventory: observed,
      source: source,
      request: request,
    );
  }

  @override
  Future<GuestCreateReadiness?> inspectGuestCloneReadiness(
    GuestCloneReviewScope scope, {
    bool Function()? isOpen,
  }) async {
    cloneReadinessReads++;
    return cloneReadiness?.future ?? const GuestCreateReadiness.passed();
  }

  @override
  Future<void> runTemplateClone(
    Guest source,
    GuestCloneRequest request, {
    required String profileId,
    bool Function()? isOpen,
  }) async {
    expect(isOpen?.call(), isTrue);
    submissions++;
    submittedClone = request.normalized();
    await cloneSubmitGate?.future;
  }

  @override
  GuestCreateReviewScope? guestCreateReviewScope({
    required String profileId,
    required int generation,
    required GuestCreateRequest request,
  }) {
    final observed = inventory;
    if (observed == null ||
        generation != testGeneration ||
        profileId != active?.id) {
      return null;
    }
    return (
      session: (
        connection: (
          profileId: profileId,
          generation: generation,
          networkEpoch: 0,
          authEpoch: 0,
          configuration: _configuration,
        ),
        foregroundEpoch: foregroundEpoch,
      ),
      inventory: observed,
      request: request,
    );
  }

  @override
  Future<GuestCreateReadiness?> inspectGuestCreateReadiness(
    GuestCreateReviewScope scope, {
    bool Function()? isOpen,
  }) async {
    readinessReads++;
    return readiness?.future ?? const GuestCreateReadiness.passed();
  }

  @override
  int get connectionGeneration => testGeneration;

  void reconnect() {
    testGeneration++;
    notifyListeners();
  }

  void loseInventory() {
    inventory = null;
    notifyListeners();
  }

  @override
  Future<int?> suggestQemuCreateVmid({
    required String profileId,
    required int generation,
  }) async => suggestion?.future ?? 901;

  @override
  Future<int?> suggestTemplateCloneVmid({
    required String profileId,
    required int generation,
    required Guest source,
  }) async => 901;

  @override
  Future<int?> suggestLxcCreateVmid({
    required String profileId,
    required int generation,
  }) async => 901;

  @override
  Future<LxcCreateOptions?> inspectLxcCreateOptions({
    required String profileId,
    required int generation,
    required String node,
  }) async => LxcCreateOptions(
    rootfsStorages: const ['local-lvm'],
    templates: [
      LxcTemplate(
        node: node,
        storage: 'local',
        volid: 'local:vztmpl/debian-synthetic.tar.zst',
      ),
    ],
  );

  @override
  Future<void> runLxcCreate(
    LxcCreateRequest request, {
    required String profileId,
    required int generation,
  }) async {
    submissions++;
  }

  @override
  Future<void> runQemuCreate(
    QemuCreateRequest request, {
    required String profileId,
    required int generation,
  }) async {
    if (generation != testGeneration) throw StateError('Stale confirmation');
    submissions++;
    submitted = request.normalized();
  }
}

void main() {
  late _Controller controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    controller = _Controller(ProfileRepository(prefs, _Vault()))
      ..active = const ConnectionProfile(
        id: 'lab',
        name: 'Lab',
        endpoint: 'https://pve.local',
        allowInvalidCertificates: true,
      )
      ..inventory = Inventory.fromResources([
        {'type': 'node', 'node': 'pve1', 'status': 'online'},
        {
          'type': 'qemu',
          'node': 'pve1',
          'vmid': 900,
          'name': 'audit-template',
          'status': 'stopped',
          'template': 1,
        },
      ]);
  });
  tearDown(() => controller.dispose());

  Future<void> open(
    WidgetTester tester, {
    bool clone = false,
    bool lxc = false,
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => clone
                      ? TemplateClonePage(
                          controller: controller,
                          profileId: 'lab',
                          generation: 1,
                          source: controller.inventory!.guests.single,
                        )
                      : lxc
                      ? LxcCreatePage(
                          controller: controller,
                          profileId: 'lab',
                          generation: 1,
                        )
                      : QemuCreatePage(
                          controller: controller,
                          profileId: 'lab',
                          generation: 1,
                        ),
                ),
              ),
              child: const Text('Open provisioning'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open provisioning'));
    await tester.pumpAndSettle();
  }

  Future<void> review(
    WidgetTester tester, {
    bool clone = false,
    bool lxc = false,
  }) async {
    final key = Key(
      clone
          ? 'clone-review-submit'
          : lxc
          ? 'lxc-create-review-submit'
          : 'qemu-create-review-submit',
    );
    await tester.ensureVisible(find.byKey(key));
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  for (final ready in [false, true]) {
    testWidgets('clone readiness gates VMID approval: ready=$ready', (
      tester,
    ) async {
      final gate = controller.cloneReadiness =
          Completer<GuestCreateReadiness?>();
      await open(tester, clone: true);
      await review(tester, clone: true);
      final input = find.byKey(const Key('clone-confirm-vmid'));
      final submit = find.byKey(const Key('clone-confirm-submit'));
      expect(find.textContaining('Checking destination'), findsOneWidget);
      expect(input, findsNothing);
      expect(submit, findsNothing);
      expect(controller.submissions, 0);
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(controller.cloneReadinessReads, 1);
      gate.complete(
        ready
            ? const GuestCreateReadiness.passed()
            : const GuestCreateReadiness.blocked(
                'Source template VM.Clone could not be verified.',
              ),
      );
      await tester.pumpAndSettle();
      if (!ready) {
        expect(
          find.text('Source template VM.Clone could not be verified.'),
          findsOneWidget,
        );
        expect(input, findsNothing);
        expect(submit, findsNothing);
        expect(controller.submissions, 0);
        return;
      }
      expect(
        find.textContaining('VM.Clone on the source and VM.Allocate'),
        findsOneWidget,
      );
      expect(find.textContaining('not reserved'), findsOneWidget);
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.ensureVisible(input);
      await tester.enterText(input, '902');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.enterText(input, '901');
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(controller.submittedClone?.newVmid, 901);
      expect(controller.submissions, 1);
    });
  }

  testWidgets('queued clone approval expires when the reviewed draft changes', (
    tester,
  ) async {
    await open(tester, clone: true);
    await review(tester, clone: true);
    final input = find.byKey(const Key('clone-confirm-vmid'));
    final submit = find.byKey(const Key('clone-confirm-submit'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '901');
    await tester.pumpAndSettle();
    final queued = tester.widget<FilledButton>(submit).onPressed!;
    tester
            .widget<TextField>(
              find.byKey(const Key('clone-name-field'), skipOffstage: false),
            )
            .controller!
            .text =
        'changed-template-copy';
    queued();
    await tester.pumpAndSettle();
    expect(find.text('Confirmation expired'), findsOneWidget);
    expect(submit, findsNothing);
    expect(controller.submissions, 0);
  });

  testWidgets('a clone receipt cannot pop a different route', (tester) async {
    final gate = controller.cloneSubmitGate = Completer<void>();
    await open(tester, clone: true);
    await review(tester, clone: true);
    final input = find.byKey(const Key('clone-confirm-vmid'));
    final submit = find.byKey(const Key('clone-confirm-submit'));
    await tester.ensureVisible(input);
    await tester.enterText(input, '901');
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.submissions, 1);

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Different active route')),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('Different active route'), findsOneWidget);
    expect(controller.submissions, 1);
  });

  for (final lxc in [false, true]) {
    testWidgets(
      '${lxc ? 'LXC' : 'QEMU'} review withholds typed confirmation until evidence arrives',
      (tester) async {
        final gate = controller.readiness = Completer<GuestCreateReadiness?>();
        await open(tester, lxc: lxc);
        await review(tester, lxc: lxc);
        final prefix = lxc ? 'lxc-create' : 'qemu-create';
        final input = find.byKey(Key('$prefix-confirm-vmid'));
        final submit = find.byKey(Key('$prefix-confirm-submit'));
        expect(find.textContaining('Checking destination'), findsOneWidget);
        expect(input, findsNothing);
        expect(submit, findsNothing);
        controller.notifyListeners();
        await tester.pumpAndSettle();
        expect(controller.readinessReads, 1);
        gate.complete(
          lxc
              ? const GuestCreateReadiness.blocked(
                  'Template storage unavailable.',
                )
              : const GuestCreateReadiness.passed(),
        );
        await tester.pumpAndSettle();
        if (lxc) {
          expect(find.text('Template storage unavailable.'), findsOneWidget);
          expect(input, findsNothing);
          expect(submit, findsNothing);
        } else {
          expect(find.textContaining('not reserved'), findsOneWidget);
          expect(input, findsOneWidget);
          expect(tester.widget<FilledButton>(submit).onPressed, isNull);
        }
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(controller.submissions, 0);
      },
    );
  }

  testWidgets(
    'changed provisioning draft does not inherit late read evidence',
    (tester) async {
      final gate = controller.readiness = Completer<GuestCreateReadiness?>();
      await open(tester);
      await review(tester);
      tester
              .widget<TextField>(
                find.byKey(const Key('qemu-create-name'), skipOffstage: false),
              )
              .controller!
              .text =
          'changed-draft';
      controller.notifyListeners();
      gate.complete(const GuestCreateReadiness.passed());
      await tester.pumpAndSettle();
      expect(find.text('Confirmation expired'), findsOneWidget);
      expect(find.byKey(const Key('qemu-create-confirm-vmid')), findsNothing);
      expect(controller.submissions, 0);
    },
  );

  testWidgets(
    'requires exact typed VMID and submits the reviewed values once',
    (tester) async {
      await open(tester);
      await tester.enterText(
        find.byKey(const Key('qemu-create-name')),
        ' reviewed-vm ',
      );
      await tester.enterText(
        find.byKey(const Key('qemu-create-memory')),
        '4096',
      );
      await review(tester);
      expect(find.textContaining('does not allocate a disk'), findsOneWidget);
      expect(find.textContaining('INSECURE:'), findsOneWidget);
      final submit = find.byKey(const Key('qemu-create-confirm-submit'));
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.enterText(
        find.byKey(const Key('qemu-create-confirm-vmid')),
        '902',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.enterText(
        find.byKey(const Key('qemu-create-confirm-vmid')),
        '901',
      );
      await tester.pump();
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(controller.submissions, 1);
      expect(controller.submitted!.name, 'reviewed-vm');
      expect(controller.submitted!.memoryMiB, 4096);
      expect(controller.submitted!.onBoot, isFalse);
      expect(find.text('Open provisioning'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel keeps the form and disposes confirmation text safely', (
    tester,
  ) async {
    await open(tester);
    await review(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Create QEMU VM'), findsOneWidget);
    expect(controller.submissions, 0);
    expect(tester.takeException(), isNull);
  });

  for (final clone in [false, true]) {
    testWidgets(
      '${clone ? 'clone' : 'create'} confirmation redacts on same-profile reconnect',
      (tester) async {
        await open(tester, clone: clone);
        await review(tester, clone: clone);
        final prefix = clone ? 'clone' : 'qemu-create';
        await tester.enterText(find.byKey(Key('$prefix-confirm-vmid')), '901');
        await tester.pump();
        controller.reconnect();
        await tester.pumpAndSettle();
        expect(find.text('Confirmation expired'), findsOneWidget);
        expect(find.byKey(Key('$prefix-confirm-submit')), findsNothing);
        expect(find.byKey(Key('$prefix-confirm-vmid')), findsNothing);
        expect(find.textContaining('audit-template'), findsNothing);
        expect(find.textContaining('vm-901'), findsNothing);
        expect(controller.submissions, 0);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('open confirmation stays expired when live inventory returns', (
    tester,
  ) async {
    await open(tester);
    await review(tester);
    await tester.enterText(
      find.byKey(const Key('qemu-create-confirm-vmid')),
      '901',
    );
    await tester.pump();
    final previous = controller.inventory;
    controller.loseInventory();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('qemu-create-confirm-submit')), findsNothing);
    expect(find.byKey(const Key('qemu-create-confirm-vmid')), findsNothing);
    controller.inventory = previous;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('qemu-create-confirm-submit')), findsNothing);
    expect(
      find.textContaining('Live inventory or target availability changed'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.submissions, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late VMID suggestion never overwrites manual input', (
    tester,
  ) async {
    final gate = controller.suggestion = Completer<int?>();
    // The suggestion is intentionally pending; avoid settling its progress spinner.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: QemuCreatePage(
          controller: controller,
          profileId: 'lab',
          generation: 1,
        ),
      ),
    );
    await tester.pump();
    await tester.enterText(find.byKey(const Key('qemu-create-vmid')), '902');
    await tester.enterText(
      find.byKey(const Key('qemu-create-name')),
      'manual-vm',
    );
    gate.complete(901);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('qemu-create-vmid')))
          .controller!
          .text,
      '902',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('qemu-create-name')))
          .controller!
          .text,
      'manual-vm',
    );
  });

  testWidgets(
    'create form and typed confirmation fit 320dp at 200 percent text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: QemuCreatePage(
            controller: controller,
            profileId: 'lab',
            generation: 1,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final review = find.byKey(const Key('qemu-create-review-submit'));
      final initialPosition = tester.getBottomLeft(review);
      final scroller = find.byKey(const Key('qemu-create-list'));
      await tester.drag(scroller, const Offset(0, -320));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(review), initialPosition);
      expect(review.hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const Key('qemu-create-review-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Create QEMU VM?'), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.textContaining('VMID 901').hitTestable(), findsOneWidget);
      expect(
        find.textContaining('Empty VM, no disk').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const Key('qemu-create-confirm-vmid')),
      );
      await tester.enterText(
        find.byKey(const Key('qemu-create-confirm-vmid')),
        '901',
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.submissions, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'creation footer gives the blocker and stays above the keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(320, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: QemuCreatePage(
            controller: controller,
            profileId: 'lab',
            generation: 1,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final review = find.byKey(const Key('qemu-create-review-submit'));
      final hint = find.byKey(const Key('provisioning-review-hint'));
      expect(tester.widget<FilledButton>(review).onPressed, isNotNull);
      controller.loseInventory();
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(review).onPressed, isNull);
      expect(
        find.text('Refresh live inventory before reviewing.').hitTestable(),
        findsOneWidget,
      );
      tester.view.viewInsets = const FakeViewPadding(bottom: 240);
      await tester.pumpAndSettle();
      expect(hint, findsNothing);
      expect(tester.getBottomLeft(review).dy, lessThanOrEqualTo(410));
      expect(review.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(controller.submissions, 0);
    },
  );

  for (final kind in ['lxc-create', 'clone']) {
    testWidgets('$kind puts target and impact before typing, and expires', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final clone = kind == 'clone';
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: clone
              ? TemplateClonePage(
                  controller: controller,
                  profileId: 'lab',
                  generation: 1,
                  source: controller.inventory!.guests.single,
                )
              : LxcCreatePage(
                  controller: controller,
                  profileId: 'lab',
                  generation: 1,
                ),
        ),
      );
      await tester.pumpAndSettle();
      final review = find.byKey(Key('$kind-review-submit'));
      expect(review.hitTestable(), findsOneWidget);
      if (!clone) {
        final switchTile = find.byKey(const Key('lxc-create-onboot'));
        await tester.scrollUntilVisible(
          switchTile,
          160,
          scrollable: find
              .descendant(
                of: find.byKey(const Key('lxc-create-list')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await Scrollable.ensureVisible(
          tester.element(switchTile),
          alignment: 0.45,
        );
        await tester.pumpAndSettle();
        await tester.tap(switchTile);
        await tester.pumpAndSettle();
        expect(review.hitTestable(), findsOneWidget);
      }
      await tester.tap(review);
      await tester.pumpAndSettle();
      final modal = find.byType(AlertDialog);
      final target = find.descendant(
        of: modal,
        matching: find.textContaining('VMID 901'),
      );
      final impact = find.textContaining(
        clone
            ? 'Full clone uses storage.'
            : 'Creates a container and root disk.',
      );
      final input = find.byKey(Key('$kind-confirm-vmid'));
      final submit = find.byKey(Key('$kind-confirm-submit'));
      expect(tester.testTextInput.isVisible, isFalse);
      expect(target.hitTestable(), findsOneWidget);
      expect(impact.hitTestable(), findsOneWidget);
      if (!clone) {
        expect(find.textContaining('Start at boot: Yes'), findsOneWidget);
      }
      expect(tester.widget<FilledButton>(submit).onPressed, isNull);
      await tester.ensureVisible(input);
      await tester.enterText(input, '901');
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      final original = controller.inventory!;
      controller.inventory = Inventory(
        nodes: original.nodes,
        fetchedAt: DateTime.now(),
        guests: [
          ...original.guests,
          Inventory.fromResources([
            {'type': 'qemu', 'node': 'pve1', 'vmid': 901, 'status': 'stopped'},
          ]).guests.single,
        ],
      );
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expect(submit, findsNothing);
      expect(input, findsNothing);
      expect(find.text('Confirmation expired'), findsOneWidget);
      expect(find.text('Cancel').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(controller.submissions, 0);
      expect(tester.takeException(), isNull);
    });
  }
}
