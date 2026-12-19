import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';
import 'package:tranyx_web/services/firebase_service.dart';

const _json = {'content-type': 'application/json'};

void main() {
  final png = <int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4];
  final seen = <Map<String, dynamic>>[];
  late http.Response Function() proxyReply;

  setUpAll(() {
    SecureFirebaseHttpClient.mockClient = MockClient((req) async {
      if (req.url.path.endsWith('/uploadImageProxy')) {
        seen.add(jsonDecode(req.body) as Map<String, dynamic>);
        return proxyReply();
      }
      return http.Response(jsonEncode({'error': {'code': 404, 'status': 'NOT_FOUND', 'message': 'NOT_FOUND'}}), 404, headers: _json);
    });
  });

  setUp(() {
    seen.clear();
    proxyReply = () => http.Response(
          jsonEncode({'result': {'path': 'kyc_private/u1/id_front_1.png'}}),
          200,
          headers: _json,
        );
  });

  test('KYC upload asks the proxy for a private path and does not accept a public URL', () async {
    final path = await FirebaseStorageService(null, idToken: 'tok').uploadKycImageBytes(png, 'id.png', slot: 'id_front');
    expect(path, 'kyc_private/u1/id_front_1.png');
    expect(seen, hasLength(1));
    expect(seen.first['data']['purpose'], 'kyc');
    expect(seen.first['data']['slot'], 'id_front');
  });

  test('KYC upload refuses a public URL fallback', () async {
    proxyReply = () => http.Response(
          jsonEncode({'result': {'url': 'https://firebasestorage.googleapis.com/v0/b/tranyx-app.firebasestorage.app/o/uploads%2Fu1%2Fid.png?alt=media&token=xyz'}}),
          200,
          headers: _json,
        );
    await expectLater(
      FirebaseStorageService(null, idToken: 'tok').uploadKycImageBytes(png, 'id.png', slot: 'selfie'),
      throwsA(isA<ImageUploadException>()),
    );
  });
}
