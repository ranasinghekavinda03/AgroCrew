import 'dart:async';
import 'dart:convert';

import 'package:agrocrew/core/network/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('DELETE JSON preserves method, URL, headers, and exact body', () async {
    var calls = 0;
    final client = ApiClient(
      client: MockClient((request) async {
        calls += 1;
        expect(request.method, 'DELETE');
        expect(request.url.toString(), 'https://example.test/crops/7/archive');
        expect(request.headers['content-type'], 'application/json');
        expect(request.headers['authorization'], 'Bearer secret');
        expect(jsonDecode(request.body), {'expected_version': 2});
        return http.Response('{"ok":true}', 200);
      }),
    );

    final response = await client.deleteJsonWithHeaders(
      Uri.parse('https://example.test/crops/7/archive'),
      {'expected_version': 2},
      headers: {'Authorization': 'Bearer secret'},
    );
    expect(response.statusCode, 200);
    expect(calls, 1);
  });

  test('DELETE JSON timeout is sanitized and never replayed', () async {
    var calls = 0;
    final client = ApiClient(
      client: MockClient((_) async {
        calls += 1;
        await Completer<http.Response>().future;
        throw StateError('unreachable');
      }),
      timeout: const Duration(milliseconds: 1),
    );
    await expectLater(
      client.deleteJsonWithHeaders(
        Uri.parse('https://example.test/crops/7/archive'),
        {'expected_version': 2},
      ),
      throwsA(
        isA<ApiException>()
            .having((error) => error.kind, 'kind', ApiErrorKind.timeout)
            .having(
              (error) => error.toString(),
              'message',
              isNot(contains('unreachable')),
            ),
      ),
    );
    expect(calls, 1);
  });
}
