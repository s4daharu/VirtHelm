import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:virthelm/core/app_controller.dart';
import 'package:virthelm/core/firewall_rules.dart';
import 'package:virthelm/core/guest_filesystems.dart';
import 'package:virthelm/core/guest_network.dart';
import 'package:virthelm/core/guest_firewall.dart';
import 'package:virthelm/core/guest_notes.dart';
import 'package:virthelm/core/guest_os.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/profile_repository.dart';
import 'package:virthelm/core/pve_api.dart';
import 'package:virthelm/ui/firewall_rules_section.dart';
import 'package:virthelm/ui/guest_firewall_page.dart';
import 'package:virthelm/ui/guest_page.dart';
import 'package:virthelm/ui/theme.dart';

class _Vault implements CredentialVault {
  ApiCredentials? credentials;
  @override
  Future<void> store(String id, ApiCredentials value) async =>
      credentials = value;
  @override
  Future<ApiCredentials?> retrieve(String id) async => credentials;
  @override
  Future<void> remove(String id) async => credentials = null;
}

const _vm = Guest(
  node: 'pve-lab',
  vmid: 101,
  kind: 'qemu',
  name: 'Fixture VM',
  status: 'running',
);

const _container = Guest(
  node: 'pve-lab',
  vmid: 101,
  kind: 'lxc',
  name: 'Fixture CT',
  status: 'running',
);

class _Gateway
    implements
        PveGateway,
        GuestNetworkGateway,
        GuestFilesystemGateway,
        GuestOsGateway,
        GuestNotesGateway,
        GuestFirewallGateway,
        GuestFirewallRulesGateway {
  _Gateway(this.release);
  final String release;
  List<Guest> guests = const [_vm];
  List<Node> nodes = const [Node(name: 'pve-lab', status: 'online')];
  final reads = <Guest>[];
  final pending = <Completer<GuestNetworkInventory>>[];
  @override
  Future<String> version() async => release;
  @override
  Future<Inventory> inventory() async => Inventory(
    nodes: List.unmodifiable(nodes),
    guests: List.unmodifiable(guests),
    fetchedAt: DateTime.now(),
  );
  @override
  Future<ReadCollection<StoragePool>> storageOverview(
    List<String> nodes,
  ) async => ReadCollection(values: const []);
  @override
  Future<ReadCollection<RecentServerTask>> recentTasks(
    List<String> nodes,
  ) async => ReadCollection(values: const []);
  @override
  Future<GuestNetworkInventory> guestNetworkAddresses(Guest guest) {
    reads.add(guest);
    final response = Completer<GuestNetworkInventory>();
    pending.add(response);
    return response.future;
  }

  final pendingFilesystems = <Completer<GuestFilesystemInventory>>[];
  @override
  Future<GuestFilesystemInventory> guestFilesystems(Guest guest) {
    expect(guest, _vm);
    final response = Completer<GuestFilesystemInventory>();
    pendingFilesystems.add(response);
    return response.future;
  }

  final pendingOs = <Completer<GuestOsReport>>[];
  @override
  Future<GuestOsReport> guestOs(Guest guest) {
    expect(guest, _vm);
    final response = Completer<GuestOsReport>();
    pendingOs.add(response);
    return response.future;
  }

  final noteReads = <Guest>[];
  final pendingNotes = <Completer<GuestNotes>>[];
  @override
  Future<GuestNotes> guestNotes(Guest guest) {
    noteReads.add(guest);
    final response = Completer<GuestNotes>();
    pendingNotes.add(response);
    return response.future;
  }

  final firewallReads = <Guest>[];
  final pendingFirewall = <Completer<GuestFirewall>>[];

  @override
  Future<GuestFirewall> guestFirewall(Guest guest) {
    firewallReads.add(guest);
    final response = Completer<GuestFirewall>();
    pendingFirewall.add(response);
    return response.future;
  }

  final guestRuleReads = <Guest>[];
  final pendingGuestRules = <Completer<FirewallRules>>[];

  @override
  Future<FirewallRules> guestFirewallRules(Guest guest) {
    guestRuleReads.add(guest);
    final pending = Completer<FirewallRules>();
    pendingGuestRules.add(pending);
    return pending.future;
  }

  @override
  void close() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

GuestNetworkInventory _network(String ip, {bool lxc = false}) {
  final rows = [
    {
      'name': 'eth0',
      'ip-addresses': [
        {
          'ip-address': ip,
          'prefix': 24,
          'ip-address-type': lxc ? 'inet' : 'ipv4',
        },
      ],
    },
  ];
  return lxc
      ? GuestNetworkInventory.fromLxcApi(rows)
      : GuestNetworkInventory.fromApi({'result': rows});
}

Future<(AppController, _Gateway)> _fixture({
  String release = '9.2.26',
  Guest guest = _vm,
  List<Node>? nodes,
}) async {
  SharedPreferences.setMockInitialValues({});
  final repo = ProfileRepository(
    await SharedPreferences.getInstance(),
    _Vault(),
  );
  final profile = ConnectionProfile.create(
    name: 'Fixture lab',
    address: 'https://pve.invalid',
  );
  await repo.save(
    profile,
    const ApiCredentials(tokenId: 'fixture@pve!app', secret: 'synthetic'),
  );
  final gateway = _Gateway(release)..guests = [guest];
  if (nodes != null) gateway.nodes = nodes;
  final controller = AppController(
    repository: repo,
    gatewayFactory: (_, _) => gateway,
  );
  addTearDown(controller.dispose);
  await controller.activate(profile);
  return (controller, gateway);
}

GuestNetworkScope? _scope(AppController controller, {Guest guest = _vm}) =>
    controller.guestNetworkScope(
      profileId: controller.active!.id,
      generation: controller.connectionGeneration,
      guest: guest,
    );

GuestNotesScope? _notesScope(AppController controller, Guest guest) =>
    controller.guestNotesScope(
      profileId: controller.active!.id,
      generation: controller.connectionGeneration,
      guest: guest,
    );

GuestFirewallScope? _firewallScope(AppController controller, Guest guest) =>
    controller.guestFirewallScope(
      profileId: controller.active!.id,
      generation: controller.connectionGeneration,
      guest: guest,
    );

void main() {
  testWidgets(
    'filesystems are on demand and stale replies stay hidden at 200% text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final (controller, gateway) = await _fixture();
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: GuestPage(
            controller: controller,
            guest: _vm,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      final entry = find.byKey(const Key('open-guest-filesystems'));
      expect(gateway.pendingFilesystems, isEmpty);
      await tester.scrollUntilVisible(
        entry.hitTestable(),
        190,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('guest-overview-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(entry);
      await tester.pump();
      expect(gateway.pendingFilesystems, hasLength(1));
      GuestFilesystemInventory fake(String path) =>
          GuestFilesystemInventory.fromApi({
            'result': [
              {'mountpoint': path, 'type': 'ext4', 'used-bytes': 1024},
            ],
          });
      gateway.pendingFilesystems.first.complete(fake('/fixture/data'));
      await tester.pumpAndSettle();
      final mount = find.text('/fixture/data');
      await tester.scrollUntilVisible(
        mount.hitTestable(),
        130,
        scrollable: find
            .descendant(
              of: find.byKey(const Key('guest-filesystem-list')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(mount.hitTestable(), findsOneWidget);
      expect(find.text('Used: 1.0 KiB'), findsOneWidget);
      expect(find.text('Total: Not reported'), findsOneWidget);

      final reload = find.byKey(const Key('reload-guest-filesystems'));
      await tester.ensureVisible(reload);
      await tester.tap(reload);
      await tester.pump();
      expect(gateway.pendingFilesystems, hasLength(2));
      gateway.pendingFilesystems.last.complete(
        GuestFilesystemInventory.fromApi({
          'result': List.filled(257, {'mountpoint': '/unverified'}),
        }),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Filesystem list is too large to verify'),
        findsOneWidget,
      );
      expect(
        find.text('The guest agent reported no filesystems.'),
        findsNothing,
      );
      expect(find.text('/unverified'), findsNothing);

      await tester.ensureVisible(reload);
      await tester.tap(reload);
      await tester.pump();
      expect(gateway.pendingFilesystems, hasLength(3));
      controller.setForeground(false);
      await tester.pump();
      gateway.pendingFilesystems.last.complete(fake('/obsolete'));
      await tester.pumpAndSettle();
      expect(find.text('Filesystems hidden'), findsOneWidget);
      expect(mount, findsNothing);
      expect(find.text('/obsolete'), findsNothing);
      expect(gateway.pendingFilesystems, hasLength(3));
      controller.setForeground(true);
      await tester.pumpAndSettle();
      expect(find.text('Filesystems hidden'), findsNothing);
      expect(mount, findsNothing);
      expect(find.text('/obsolete'), findsNothing);
      expect(gateway.pendingFilesystems, hasLength(3));
      controller.setForeground(false);
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Guest OS is on demand and hides obsolete results at 200% text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final (controller, gateway) = await _fixture();
    await tester.pumpWidget(
      MaterialApp(
        theme: virthelmTheme(Brightness.dark),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(2)),
          child: child!,
        ),
        home: GuestPage(
          controller: controller,
          guest: _vm,
          profileId: controller.active!.id,
          generation: controller.connectionGeneration,
        ),
      ),
    );
    final entry = find.byKey(const Key('open-guest-os'));
    expect(gateway.pendingOs, isEmpty);
    await tester.scrollUntilVisible(
      entry.hitTestable(),
      190,
      scrollable: find
          .descendant(
            of: find.byKey(const Key('guest-overview-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(entry);
    await tester.pump();
    GuestOsReport report(String name) => GuestOsReport.fromApi({
      'result': {'pretty-name': name, 'machine': 'aarch64'},
    });
    gateway.pendingOs.single.complete(report('Fixture Linux'));
    await tester.pumpAndSettle();
    expect(find.text('Fixture Linux'), findsOneWidget);
    expect(find.text('Kernel or OS build'), findsNothing);
    expect(gateway.pendingFilesystems, isEmpty);

    final reload = find.byKey(const Key('reload-guest-os'));
    await tester.ensureVisible(reload);
    await tester.tap(reload);
    await tester.pump();
    gateway.pendingOs.last.completeError(
      const PveFailure('untrusted body', status: 403),
    );
    await tester.pumpAndSettle();
    expect(find.text('This token cannot read the guest OS.'), findsOneWidget);
    expect(find.text('untrusted body'), findsNothing);
    expect(find.text('Fixture Linux'), findsNothing);

    await tester.tap(reload);
    await tester.pump();
    controller.setForeground(false);
    await tester.pump();
    gateway.pendingOs.last.complete(report('Obsolete Linux'));
    await tester.pumpAndSettle();
    expect(find.text('Guest OS hidden'), findsOneWidget);
    expect(find.text('Obsolete Linux'), findsNothing);
    controller.setForeground(true);
    await tester.pumpAndSettle();
    expect(gateway.pendingOs, hasLength(3));
    expect(find.text('Obsolete Linux'), findsNothing);
    controller.setForeground(false);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  test(
    'Guest firewall scope rejects a reply after the workload moves',
    () async {
      final (controller, gateway) = await _fixture();
      GuestFirewallScope? current() => controller.guestFirewallScope(
        profileId: controller.active!.id,
        generation: controller.connectionGeneration,
        guest: _vm,
      );
      final scope = current()!;
      final pending = controller.inspectGuestFirewall(scope);
      gateway.guests = const [
        Guest(
          node: 'other-node',
          vmid: 101,
          kind: 'qemu',
          name: 'Fixture VM',
          status: 'running',
        ),
      ];
      await controller.refresh();
      gateway.pendingFirewall.single.complete(
        GuestFirewall.fromOptions({'enable': true}),
      );
      expect(await pending, isNull);
      expect(current(), isNull);
      expect(await controller.inspectGuestFirewall(scope), isNull);
      expect(gateway.firewallReads, [_vm]);
    },
  );

  test(
    'Guest firewall rules reject nonliteral or ambiguous current node observations',
    () async {
      for (final name in ['localhost', 'Unknown', 'pve-lab']) {
        final guest = Guest(
          node: name,
          vmid: 101,
          kind: 'lxc',
          name: 'Fixture',
          status: 'stopped',
        );
        final (controller, gateway) = await _fixture(
          guest: guest,
          nodes: [
            Node(name: name, status: 'online'),
            if (name == 'pve-lab')
              const Node(name: ' pve-lab ', status: 'online'),
          ],
        );
        final optionsScope = _firewallScope(controller, guest)!;
        expect(controller.canInspectGuestFirewallRules(optionsScope), isFalse);
        expect(
          await controller.inspectGuestFirewallRules(optionsScope),
          isNull,
        );
        expect(gateway.guestRuleReads, isEmpty);
      }
    },
  );

  test(
    'Guest firewall rules ignore late auth loss after guest migration',
    () async {
      final (controller, gateway) = await _fixture(release: '8.4.22');
      final oldScope = _firewallScope(controller, _vm)!;
      final pending = controller.inspectGuestFirewallRules(oldScope);
      const moved = Guest(
        node: 'other-node',
        vmid: 101,
        kind: 'qemu',
        name: 'Fixture VM',
        status: 'running',
      );
      gateway.guests = const [moved];
      gateway.nodes = [
        ...gateway.nodes,
        const Node(name: 'other-node', status: 'online'),
      ];
      await controller.refresh();
      gateway.pendingGuestRules.single.completeError(
        const PveFailure('late rejection', status: 401),
      );
      expect(await pending, isNull);
      expect(await controller.inspectGuestFirewallRules(oldScope), isNull);
      expect(controller.message, isNull);
      final newScope = _firewallScope(controller, moved)!;
      final current = controller.inspectGuestFirewallRules(newScope);
      gateway.pendingGuestRules.last.complete(FirewallRules.fromRows([]));
      expect((await current)?.rows, isEmpty);
      expect(gateway.guestRuleReads, [_vm, moved]);
    },
  );

  test(
    'drops pending reads when inventory refreshes or the VM moves',
    () async {
      final (controller, gateway) = await _fixture();
      final first = controller.inspectGuestNetwork(_scope(controller)!);
      expect(gateway.reads.single.vmid, 101);
      await controller.refresh();
      gateway.pending.single.complete(_network('192.0.2.45'));
      expect(await first, isNull);
      final second = controller.inspectGuestNetwork(_scope(controller)!);
      gateway.guests = const [
        Guest(
          node: 'pve-other',
          vmid: 101,
          kind: 'qemu',
          name: 'Fixture VM',
          status: 'running',
        ),
      ];
      await controller.refresh();
      gateway.pending.last.complete(_network('192.0.2.46'));
      expect(await second, isNull);
      expect(_scope(controller), isNull);
    },
  );

  test('does not read an ambiguous VMID or an unsupported version', () async {
    final (controller, gateway) = await _fixture();
    final baseline = _scope(controller)!;
    gateway.guests = const [
      _vm,
      Guest(
        node: 'pve-other',
        vmid: 101,
        kind: 'lxc',
        name: 'Different',
        status: 'running',
      ),
    ];
    await controller.refresh();
    expect(await controller.inspectGuestNetwork(baseline), isNull);
    expect(gateway.reads, isEmpty);
    final (unsupported, other) = await _fixture(release: '9.3');
    expect(_scope(unsupported), isNull);
    expect(other.reads, isEmpty);
  });

  test(
    'foreground loss and authentication rejection invalidate the read scope',
    () async {
      final (controller, gateway) = await _fixture(release: '8.4.10');
      final firstScope = _scope(controller)!;
      final pending = controller.inspectGuestNetwork(firstScope);
      controller.setForeground(false);
      gateway.pending.last.complete(_network('192.0.2.46'));
      expect(await pending, isNull);
      expect(_scope(controller), isNull);
      controller.setForeground(true);
      await controller.refresh();
      final authorized = controller.inspectGuestNetwork(_scope(controller)!);
      gateway.pending.last.completeError(
        const PveFailure('Authentication failed.', status: 401),
      );
      expect(await authorized, isNull);
      expect(_scope(controller), isNull);
      expect(gateway.reads.length, 2);
    },
  );

  test('a same-profile reconnect rejects an already pending read', () async {
    final (controller, gateway) = await _fixture();
    final first = _scope(controller)!;
    final result = controller.inspectGuestNetwork(first);
    await controller.activate(controller.active!);
    expect(controller.active?.id, first.session.profileId);
    expect(controller.connectionGeneration, isNot(first.session.generation));
    gateway.pending.single.complete(_network('192.0.2.47'));
    expect(await result, isNull);
    expect(await controller.inspectGuestNetwork(first), isNull);
    expect(gateway.reads.length, 1);
  });

  test(
    'a reused VMID cannot switch the lookup to the other guest kind',
    () async {
      final (controller, gateway) = await _fixture(
        release: '8.4.10',
        guest: _container,
      );
      final scope = _scope(controller, guest: _container)!;
      final read = controller.inspectGuestNetwork(scope);
      expect(gateway.reads.single.kind, 'lxc');
      gateway.guests = const [_vm];
      await controller.refresh();
      gateway.pending.single.complete(_network('192.0.2.45'));
      expect(await read, isNull);
      expect(_scope(controller, guest: _container), isNull);
      expect(_scope(controller), isNotNull);
    },
  );

  test(
    'guest notes reject in-flight results from a reused VMID and stale authorization',
    () async {
      final (controller, gateway) = await _fixture(guest: _container);
      final previous = _notesScope(controller, _container)!;
      final pending = controller.inspectGuestNotes(previous);
      gateway.guests = const [_vm];
      await controller.refresh();
      gateway.pendingNotes.single.complete(
        const GuestNotes(text: 'Do not display'),
      );
      expect(await pending, isNull);
      expect(await controller.inspectGuestNotes(previous), isNull);
      expect(gateway.noteReads, [_container]);

      final current = _notesScope(controller, _vm)!;
      final denied = controller.inspectGuestNotes(current);
      gateway.pendingNotes.last.completeError(
        const PveFailure('Authentication expired.', status: 401),
      );
      expect(await denied, isNull);
      expect(_notesScope(controller, _vm), isNull);
    },
  );

  testWidgets(
    'Configuration opens notes explicitly, keeps markup literal, and hides it on background',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final (controller, gateway) = (await tester.runAsync(
        () => _fixture(guest: _container),
      ))!;
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: GuestPage(
            controller: controller,
            guest: _container,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('guest-sections-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('guest-section-2')));
      await tester.pumpAndSettle();
      expect(gateway.noteReads, isEmpty);
      final entry = find.byKey(const Key('open-guest-notes'));
      final configuration = find.descendant(
        of: find.byKey(const Key('guest-configuration-list')),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      );
      await tester.scrollUntilVisible(entry, 120, scrollable: configuration);
      await tester.pumpAndSettle();
      await tester.tap(entry.hitTestable());
      await tester.pumpAndSettle();
      expect(gateway.noteReads.single, _container);
      gateway.pendingNotes.last.completeError(
        const PveFailure('untrusted error body', status: 403),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('This token cannot read the guest’s notes.'),
        findsOneWidget,
      );
      expect(find.text('untrusted error body'), findsNothing);
      await tester.tap(find.byKey(const Key('reload-guest-notes')));
      await tester.pumpAndSettle();
      gateway.pendingNotes.last.complete(
        const GuestNotes(
          text: '<b>Maintenance note</b>\n[link](https://pve.invalid)',
          truncated: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('<b>Maintenance note</b>\n[link](https://pve.invalid)'),
        findsOneWidget,
      );
      controller.setForeground(false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('guest-notes-text')), findsNothing);
      expect(find.text('Notes hidden'), findsOneWidget);
      expect(gateway.noteReads, [_container, _container]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Configuration reads guest firewall explicitly and clears on foreground loss',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (controller, gateway) = (await tester.runAsync(
        () => _fixture(guest: _container),
      ))!;
      await tester.pumpWidget(
        MaterialApp(
          theme: virthelmTheme(Brightness.dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: GuestPage(
            controller: controller,
            guest: _container,
            profileId: controller.active!.id,
            generation: controller.connectionGeneration,
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('guest-sections-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('guest-section-2')));
      await tester.pumpAndSettle();
      expect(gateway.firewallReads, isEmpty);
      final entry = find.byKey(const Key('open-guest-firewall'));
      final list = find.descendant(
        of: find.byKey(const Key('guest-configuration-list')),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      );
      await tester.scrollUntilVisible(
        entry.hitTestable(),
        100,
        scrollable: list,
      );
      await tester.tap(entry.hitTestable());
      await tester.pump();
      expect(gateway.firewallReads, [_container]);
      expect(gateway.guestRuleReads, isEmpty);
      gateway.pendingFirewall.single.completeError(
        const PveFailure('raw error', status: 403),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('VM.Audit'), findsOneWidget);
      expect(find.text('raw error'), findsNothing);
      final reload = find.byTooltip('Reload guest firewall settings');
      await tester.tap(reload);
      await tester.pump();
      gateway.pendingFirewall.last.complete(
        GuestFirewall.fromOptions({
          'enable': true,
          'policy_in': 'DROP',
          'policy_out': 'REJECT',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('Enabled'), findsOneWidget);
      expect(find.text('Container 101 · pve-lab'), findsOneWidget);
      await tester.tap(reload);
      await tester.pump();
      controller.setForeground(false);
      gateway.pendingFirewall.last.complete(
        GuestFirewall.fromOptions({'enable': false}),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('This guest is no longer current'),
        findsOneWidget,
      );
      expect(find.text('Enabled'), findsNothing);
      expect(find.text('Disabled'), findsNothing);
      expect(gateway.firewallReads, [_container, _container, _container]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('A dismissed firewall rule button cannot initiate a stale read', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    var reads = 0;
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const Scaffold()),
    );
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: FirewallRulesSection(
              target: FirewallRulesTarget.guest,
              isCurrent: () => true,
              read: () async {
                reads++;
                return FirewallRules.fromRows([]);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('load-guest-firewall-rules'));
    final tap = tester.widget<TextButton>(button).onPressed!;
    navigator.currentState!.pop();
    tap();
    await tester.pumpAndSettle();
    expect(reads, 0);
    tap();
    await tester.pumpAndSettle();
    expect(reads, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Guest firewall rule summaries load only on demand and redact on foreground loss',
    (tester) async {
      tester.view.physicalSize = const Size(320, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (controller, gateway) = (await tester.runAsync(
        () => _fixture(guest: _container),
      ))!;
      final scope = _firewallScope(controller, _container)!;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(2)),
            child: child!,
          ),
          home: GuestFirewallPage(controller: controller, scope: scope),
        ),
      );
      await tester.pump();
      expect(gateway.firewallReads, [_container]);
      expect(gateway.guestRuleReads, isEmpty);
      gateway.pendingFirewall.single.complete(
        GuestFirewall.fromOptions({'enable': true}),
      );
      await tester.pumpAndSettle();
      expect(find.text('Enabled'), findsOneWidget);
      final button = find.byKey(const Key('load-guest-firewall-rules'));
      final scroll = find.byType(Scrollable);
      await tester.scrollUntilVisible(
        button.hitTestable(),
        140,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(button.hitTestable());
      await tester.pump();
      gateway.pendingGuestRules.single.complete(
        FirewallRules.fromRows([
          {
            'pos': 0,
            'type': 'in',
            'action': 'DROP',
            'enable': 1,
            'comment': 'fixture private comment',
          },
        ]),
      );
      await tester.pumpAndSettle();
      final row = find.textContaining('Inbound · Drop');
      await tester.scrollUntilVisible(
        row.hitTestable(),
        130,
        scrollable: scroll,
      );
      expect(row.hitTestable(), findsOneWidget);
      expect(find.textContaining('fixture private'), findsNothing);
      await tester.scrollUntilVisible(
        button.hitTestable(),
        -130,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();
      await tester.tap(button.hitTestable());
      await tester.pump();
      gateway.pendingGuestRules.last.completeError(
        const PveFailure('fixture raw rule denial', status: 403),
      );
      await tester.pumpAndSettle();
      expect(row, findsNothing);
      expect(find.textContaining('VM.Audit on this guest'), findsOneWidget);
      expect(find.textContaining('fixture raw'), findsNothing);
      expect(gateway.firewallReads, [_container]);
      await tester.tap(button.hitTestable());
      await tester.pump();
      controller.setForeground(false);
      gateway.pendingGuestRules.last.complete(
        FirewallRules.fromRows([
          {'pos': 0, 'type': 'out', 'action': 'ACCEPT', 'enable': 1},
        ]),
      );
      await tester.pumpAndSettle();
      expect(button, findsNothing);
      expect(find.textContaining('Outbound · Accept'), findsNothing);
      expect(gateway.guestRuleReads, [_container, _container, _container]);
      expect(tester.takeException(), isNull);
    },
  );

  for (final guest in [_vm, _container]) {
    testWidgets(
      '${guest.kind} IPs require explicit copy and redact on background at 320dp/200%',
      (tester) async {
        const clipboard = MethodChannel(
          'com.s4daharu.virthelm/guest_address_clipboard',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final clipboardCalls = <MethodCall>[];
        messenger.setMockMethodCallHandler(clipboard, (call) async {
          clipboardCalls.add(call);
          return guest.kind == 'lxc' ? 'protected' : 'copied';
        });
        addTearDown(() => messenger.setMockMethodCallHandler(clipboard, null));

        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final (controller, gateway) = (await tester.runAsync(
          () => _fixture(guest: guest),
        ))!;
        await tester.pumpWidget(
          MaterialApp(
            theme: virthelmTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(2)),
              child: child!,
            ),
            home: GuestPage(
              controller: controller,
              guest: guest,
              profileId: controller.active!.id,
              generation: controller.connectionGeneration,
            ),
          ),
        );
        expect(gateway.reads, isEmpty);
        final entry = find.byKey(const Key('open-guest-network'));
        final scroll = find
            .descendant(
              of: find.byKey(const Key('guest-overview-list')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          entry.hitTestable(),
          180,
          scrollable: scroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(entry);
        await tester.pumpAndSettle();
        expect(gateway.reads.single.kind, guest.kind);
        gateway.pending.last.complete(
          _network('192.0.2.100', lxc: guest.kind == 'lxc'),
        );
        await tester.pumpAndSettle();
        final networkScroll = find
            .descendant(
              of: find.byKey(const Key('guest-network-list')),
              matching: find.byType(Scrollable),
            )
            .first;
        await tester.scrollUntilVisible(
          find.text('192.0.2.100/24').hitTestable(),
          140,
          scrollable: networkScroll,
        );
        await tester.pumpAndSettle();
        expect(find.text('192.0.2.100/24'), findsOneWidget);
        expect(find.text('eth0 · IPv4'), findsOneWidget);
        expect(
          find.textContaining(
            guest.kind == 'lxc'
                ? 'Proxmox container interfaces · '
                : 'QEMU guest agent · ',
          ),
          findsOneWidget,
        );
        expect(clipboardCalls, isEmpty);
        final copy = find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.tooltip == 'Copy IP address 192.0.2.100',
        );
        await tester.ensureVisible(copy);
        final staleCopy = tester.widget<IconButton>(copy).onPressed!;
        await tester.tap(copy);
        await tester.pumpAndSettle();
        expect(clipboardCalls.single.method, 'copyAddress');
        expect(clipboardCalls.single.arguments, '192.0.2.100');
        expect(
          find.text(
            guest.kind == 'lxc'
                ? 'Copy is disabled while screen capture protection is on.'
                : 'IP address copied.',
          ),
          findsOneWidget,
        );
        controller.setForeground(false);
        await tester.pumpAndSettle();
        expect(find.text('192.0.2.100/24'), findsNothing);
        expect(
          find.text(
            '${guest.kind == 'lxc' ? 'Container' : 'VM'} 101 · pve-lab',
          ),
          findsNothing,
        );
        expect(copy, findsNothing);
        staleCopy();
        await tester.pumpAndSettle();
        expect(clipboardCalls, hasLength(1));
        expect(gateway.reads.length, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
