import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:virthelm/core/models.dart';
import 'package:virthelm/core/pve_api.dart';

// Generate a disposable self-signed, wrong-host certificate. No real server
// credentials or private keys are checked into the repository. Requires OpenSSL.
void main() {
  test(
    'TLS bypass is explicit, origin-scoped, isolated and never follows redirects',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'virthelm-tls-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final key = '${directory.path}/server.key';
      final cert = '${directory.path}/server.pem';
      final generated = await Process.run('openssl', [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-keyout',
        key,
        '-out',
        cert,
        '-subj',
        '/CN=not-the-server.invalid',
        '-days',
        '1',
      ]);
      expect(
        generated.exitCode,
        0,
        reason: 'Could not generate disposable TLS fixture',
      );
      final context = SecurityContext()
        ..useCertificateChain(cert)
        ..usePrivateKey(key);
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      addTearDown(() => server.close(force: true));
      final foreignServer = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      addTearDown(() => foreignServer.close(force: true));
      var foreignRequests = 0;
      foreignServer.listen((request) {
        foreignRequests++;
        request.response.close();
      });
      final trap = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => trap.close(force: true));
      var redirectedRequests = 0;
      trap.listen((request) {
        redirectedRequests++;
        request.response.close();
      });
      var redirect = false;
      final authorizations = <String?>[];
      server.listen((request) {
        authorizations.add(
          request.headers.value(HttpHeaders.authorizationHeader),
        );
        if (redirect) {
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:${trap.port}/stolen',
          );
        } else {
          request.response.headers.contentType = ContentType.json;
          request.response.write('{"data":{"version":"test"}}');
        }
        request.response.close();
      });
      final url = 'https://127.0.0.1:${server.port}';

      const credentials = ApiCredentials(
        tokenId: 'test@pve!test',
        secret: 'test-only',
      );
      final strictProfile = ConnectionProfile.create(
        name: 'Strict',
        address: url,
      );
      final strict = DioPveGateway(strictProfile, credentials);
      addTearDown(strict.close);
      await expectLater(strict.version(), throwsA(isA<PveFailure>()));
      expect(
        authorizations,
        isEmpty,
        reason: 'No token may reach an untrusted server by default',
      );

      final dio = Dio();
      final insecure = DioPveGateway(
        ConnectionProfile.create(
          name: 'Lab',
          address: url,
          allowInvalidCertificates: true,
        ),
        credentials,
        http: dio,
      );
      addTearDown(insecure.close);
      expect(await insecure.version(), 'test');
      expect(authorizations, [credentials.header]);
      final certificateFailure = throwsA(
        isA<PveFailure>().having(
          (error) => error.message,
          'message',
          contains('TLS certificate validation failed'),
        ),
      );
      // Even if the injected client's base URL changes, the TLS exception must
      // not extend to a different hostname or port.
      dio.options.baseUrl = 'https://localhost:${server.port}/api2/json';
      await expectLater(insecure.version(), certificateFailure);
      dio.options.baseUrl = 'https://127.0.0.1:${foreignServer.port}/api2/json';
      await expectLater(insecure.version(), certificateFailure);
      expect(foreignRequests, 0);
      expect(authorizations.length, 1);
      dio.options.baseUrl = '$url/api2/json';

      // A second default-strict client must remain strict after the opt-in client
      // has successfully connected to the very same origin.
      final other = DioPveGateway(strictProfile, credentials);
      addTearDown(other.close);
      await expectLater(other.version(), throwsA(isA<PveFailure>()));
      expect(authorizations.length, 1);
      redirect = true;
      await expectLater(insecure.version(), throwsA(isA<PveFailure>()));
      expect(redirectedRequests, 0);
      expect(dio.options.followRedirects, isFalse);
    },
  );
  test(
    'strict TLS independently checks CA trust and the requested hostname',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'virthelm-trusted-tls-test-',
      );
      addTearDown(() => directory.delete(recursive: true));

      await _openssl(directory, [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-days',
        '1',
        '-subj',
        '/CN=VirtHelm local test CA',
        '-addext',
        'basicConstraints=critical,CA:TRUE',
        '-addext',
        'keyUsage=critical,keyCertSign',
        '-keyout',
        'ca.key',
        '-out',
        'ca.pem',
      ]);
      await _openssl(directory, [
        'req',
        '-new',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-subj',
        '/CN=localhost',
        '-keyout',
        'server.key',
        '-out',
        'server.csr',
      ]);
      await File('${directory.path}/server.ext').writeAsString(
        'basicConstraints=critical,CA:FALSE\n'
        'keyUsage=critical,digitalSignature,keyEncipherment\n'
        'extendedKeyUsage=serverAuth\n'
        'subjectAltName=DNS:localhost\n',
      );
      await _openssl(directory, [
        'x509',
        '-req',
        '-days',
        '1',
        '-in',
        'server.csr',
        '-CA',
        'ca.pem',
        '-CAkey',
        'ca.key',
        '-CAcreateserial',
        '-extfile',
        'server.ext',
        '-out',
        'server.pem',
      ]);

      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChain('${directory.path}/server.pem')
          ..usePrivateKey('${directory.path}/server.key'),
      );
      addTearDown(() => server.close(force: true));
      final requests = <(String, String?)>[];
      server.listen((request) {
        requests.add((
          request.uri.path,
          request.headers.value(HttpHeaders.authorizationHeader),
        ));
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"data":{"version":"test"}}');
        request.response.close();
      });

      const credentials = ApiCredentials(
        tokenId: 'test@pve!test',
        secret: 'test-only',
      );
      final trustedRoots = SecurityContext(withTrustedRoots: false)
        ..setTrustedCertificates('${directory.path}/ca.pem');
      final retryWaits = <Duration>[];

      DioPveGateway gateway(String host, {SecurityContext? roots}) {
        final dio = Dio();
        if (roots != null) {
          dio.httpClientAdapter = IOHttpClientAdapter(
            createHttpClient: () => HttpClient(context: roots),
          );
        }
        final gateway = DioPveGateway(
          ConnectionProfile.create(
            name: 'Strict',
            address: 'https://$host:${server.port}',
          ),
          credentials,
          http: dio,
          retryWait: (wait) async => retryWaits.add(wait),
        );
        addTearDown(gateway.close);
        return gateway;
      }

      final certificateFailure = throwsA(
        isA<PveFailure>().having(
          (error) => error.message,
          'message',
          contains('TLS certificate validation failed'),
        ),
      );
      await expectLater(gateway('localhost').version(), certificateFailure);
      await expectLater(
        gateway('127.0.0.1', roots: trustedRoots).version(),
        certificateFailure,
      );
      expect(requests, isEmpty);
      expect(retryWaits, isEmpty);

      expect(await gateway('localhost', roots: trustedRoots).version(), 'test');
      expect(requests, [('/api2/json/version', credentials.header)]);
    },
  );
}

Future<void> _openssl(Directory directory, List<String> arguments) async {
  final result = await Process.run(
    'openssl',
    arguments,
    workingDirectory: directory.path,
  );
  expect(result.exitCode, 0, reason: 'OpenSSL fixture: ${result.stderr}');
}
