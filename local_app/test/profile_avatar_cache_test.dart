import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/services/profile_avatar_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAIAAAAmkwkpAAAAE0lEQVR4nGNU8s1jgAEmOAsvBwAr4gDlf/ZGswAAAABJRU5ErkJggg==');
  const url = 'https://p.cldisk.com/small/avatar.png';
  late Directory dir;
  setUp(() async =>
      dir = await Directory.systemTemp.createTemp('profile_avatar_test_'));
  tearDown(() => dir.delete(recursive: true));

  ProfileAvatarCache cache(FutureOr<List<int>> Function(RequestOptions) serve) {
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) async {
          try {
            handler.resolve(Response(
                requestOptions: options,
                statusCode: 200,
                data: ResponseBody.fromBytes(await serve(options), 200)));
          } catch (error) {
            handler.reject(DioException(requestOptions: options, error: error));
          }
        },
      ));
    final instance = ProfileAvatarCache(dio: dio, directory: () async => dir);
    addTearDown(instance.dispose);
    return instance;
  }

  test(
      'coalesces startup loads, normalizes legacy photo URLs and preserves CDN headers',
      () async {
    final requests = <RequestOptions>[];
    final avatars = cache((request) {
      requests.add(request);
      return png;
    });
    const old = 'http://photo.chaoxing.com/p/402733611_120?flag=1';
    await Future.wait([avatars.load('one', old), avatars.load('one', old)]);
    expect(requests.single.uri.toString(),
        'https://photo.chaoxing.com/p/402733611_120?flag=1&psize=160_160c&ext=png');
    expect(avatars.value, isNotNull);
    await avatars.load('one', url);
    expect(requests.map((r) => r.headers['Referer']),
        everyElement('https://photo.chaoxing.com/'));
    expect(requests.last.headers['User-Agent'], contains('Mozilla/5.0'));
    await avatars.load('one', 'https://example.org/avatar');
    expect(requests.last.headers.containsKey('Referer'), isFalse);
  });

  test('a cold start can show a fresh avatar with zero network requests',
      () async {
    await cache((_) => png).load('one', url);
    var calls = 0;
    final restarted = cache((_) {
      calls++;
      throw const SocketException('offline');
    });
    await restarted.load('one', url);
    expect(restarted.value, isNotNull);
    expect(calls, 0);
  });

  test(
      'stale image is visible while refreshing and survives an invalid response',
      () async {
    await cache((_) => png).load('one', url);
    final file = dir.listSync().whereType<File>().single;
    final record = jsonDecode(await file.readAsString()) as Map;
    record['expires'] = DateTime(2000).toUtc().toIso8601String();
    await file.writeAsString(jsonEncode(record));
    final started = Completer<void>();
    final finish = Completer<List<int>>();
    final restarted = cache((_) {
      started.complete();
      return finish.future;
    });
    final result = restarted.load('one', url);
    await started.future;
    final stale = restarted.value;
    expect(stale, isNotNull);
    finish.complete(utf8.encode('<html>error</html>'));
    await result;
    expect(restarted.value, same(stale));
    expect(jsonDecode(await file.readAsString()), record);
  });

  test(
      'account changes and logout discard a pending response even if the image URL is shared',
      () async {
    await cache((_) => png).load('one', url);
    final requested = Completer<void>();
    final response = Completer<List<int>>();
    final avatars = cache((_) {
      requested.complete();
      return response.future;
    });
    await avatars.load('one', url);
    expect(avatars.value, isNotNull);
    final switched = avatars.load('two', url);
    expect(avatars.value, isNull);
    await requested.future;
    expect(avatars.value, isNull);
    await avatars.clear();
    response.complete(png);
    await switched;
    expect(avatars.value, isNull);
    expect(dir.listSync(), isEmpty);
  });
}
