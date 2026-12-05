import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/guest_notes.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

void main() {
  test(
    'keeps useful formatting, drops directional overrides and bounds text',
    () {
      final notes = GuestNotes.fromConfig({
        'description': ' First\r\n\t**标题**\u202e\u001b\rBefore🙂 ',
        'cipassword': 'discard this field',
      });
      expect(notes.text, 'First\n **标题**\nBefore🙂');
      expect(notes.truncated, isFalse);
      final long = GuestNotes.fromConfig({
        'description': '🙂' * (GuestNotes.maxCharacters + 1),
      });
      expect(long.text.runes.length, GuestNotes.maxCharacters);
      expect(long.truncated, isTrue);
      final lines = GuestNotes.fromConfig({'description': 'line\n' * 100});
      expect(lines.text.split('\n').length, GuestNotes.maxLines);
      expect(lines.truncated, isTrue);
      expect(GuestNotes.fromConfig({'description': '\t\n'}).text, isEmpty);
      expect(GuestNotes.fromConfig({'description': null}).text, isEmpty);
      expect(
        () => GuestNotes.fromConfig({
          'description': ['invalid'],
        }),
        throwsFormatException,
      );
    },
  );

  for (final kind in ['qemu', 'lxc']) {
    test('$kind notes use only the exact current configuration GET', () async {
      final requests = <RequestOptions>[];
      final http = Dio();
      http.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            handler.resolve(
              Response<dynamic>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'data': {
                    'description': '# Visible note',
                    'sshkeys': 'not the note',
                  },
                },
              ),
            );
          },
        ),
      );
      final gateway = DioPveGateway(
        const ConnectionProfile(
          id: 'fixture',
          name: 'Fixture',
          endpoint: 'https://pve.invalid:8006',
        ),
        const ApiCredentials(tokenId: 'test@pve!fixture', secret: 'synthetic'),
        http: http,
      );
      addTearDown(gateway.close);
      final guest = Guest(
        node: 'pve1',
        vmid: 101,
        kind: kind,
        name: 'Fixture',
        status: 'stopped',
      );
      final notes = await gateway.guestNotes(guest);
      expect(requests.single.method, 'GET');
      expect(
        requests.single.uri.path,
        '/api2/json/nodes/pve1/$kind/101/config',
      );
      expect(requests.single.uri.queryParameters, {'current': '1'});
      expect(requests.single.followRedirects, isFalse);
      expect(notes.text, '# Visible note');
      final normalConfig = await gateway.guestConfiguration(guest);
      expect(normalConfig.visibleFieldCount, 0);
      expect(normalConfig.withheldFields, 2);
    });
  }
}
