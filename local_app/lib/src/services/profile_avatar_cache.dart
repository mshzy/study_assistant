import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

/// A single, account-scoped portrait. Its decoded image is shared with the UI.
class ProfileAvatarCache extends ValueNotifier<ImageProvider?> {
  ProfileAvatarCache({
    Dio? dio,
    Future<Directory> Function() directory = getTemporaryDirectory,
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 8),
            )),
        _directory = directory,
        super(null);

  final Dio _dio;
  final Future<Directory> Function() _directory;
  String? _owner;
  Uri? _url;
  DateTime? _nextCheck;
  CancelToken? _request;
  Future<void>? _pending;
  Future<void> _diskWrite = Future.value();
  static const _maxBytes = 2 * 1024 * 1024;

  Future<void> load(String? owner, String? address) {
    final url = _avatarUri(address);
    if (_owner != owner || _url != url) {
      _request?.cancel();
      _pending = null;
      _nextCheck = null;
      if (_owner != owner || url == null) _display(null);
      _owner = owner;
      _url = url;
    }
    if (owner == null || url == null) return Future.value();
    final pending = _pending;
    if (pending != null) return pending;
    if (_nextCheck?.isAfter(DateTime.now()) == true) return Future.value();
    final token = _request = CancelToken();
    return _pending = _load(owner, url, token).whenComplete(() {
      if (identical(_request, token)) _pending = null;
    });
  }

  Future<void> _load(String owner, Uri url, CancelToken token) async {
    if (value == null) {
      try {
        await _diskWrite;
        final file = await _file();
        if (await file.exists()) {
          final cached = jsonDecode(await file.readAsString());
          if (cached['owner'] == owner) {
            final image = await _readyImage(base64Decode(cached['image']));
            if (token.isCancelled) {
              await image.evict();
              return;
            }
            _display(image);
            final expires = DateTime.parse(cached['expires']);
            if (cached['url'] == url.toString() &&
                expires.isAfter(DateTime.now())) {
              _nextCheck = expires;
              return;
            }
          }
        }
      } catch (_) {
        // The OS may evict the file, or an old cache may be unreadable.
      }
    }
    if (token.isCancelled) return;
    try {
      final response = await _dio.getUri<ResponseBody>(url,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.stream,
            headers: (url.host == 'photo.chaoxing.com' ||
                    url.host.endsWith('.cldisk.com'))
                ? const {
                    'Referer': 'https://photo.chaoxing.com/',
                    'User-Agent':
                        'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
                  }
                : null,
          ));
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.data!.stream) {
        if (bytes.length + chunk.length > _maxBytes) {
          throw const FormatException('Avatar exceeds cache size');
        }
        bytes.add(chunk);
      }
      if (token.isCancelled) return;
      final data = bytes.takeBytes();
      final image = await _readyImage(data);
      if (token.isCancelled) {
        await image.evict();
        return;
      }
      _display(image);
      final expires = DateTime.now().add(const Duration(days: 1));
      _nextCheck = expires;
      await _write((file) async {
        if (token.isCancelled) return;
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(jsonEncode({
          'owner': owner,
          'url': url.toString(),
          'expires': expires.toUtc().toIso8601String(),
          'image': base64Encode(data),
        }));
        await temp.rename(file.path);
      });
    } catch (_) {
      if (!token.isCancelled) {
        _nextCheck = DateTime.now().add(const Duration(seconds: 30));
      }
    }
  }

  // Validate and warm Flutter's decoded image cache before replacing the
  // visible portrait. An error page must never displace a usable offline copy.
  static Future<ImageProvider> _readyImage(Uint8List bytes) async {
    // The profile displays a 64 logical pixel portrait, including on 4x screens.
    final image = ResizeImage(MemoryImage(bytes),
        width: 256, height: 256, policy: ResizeImagePolicy.fit);
    final stream = image.resolve(ImageConfiguration.empty);
    final ready = Completer<void>();
    final listener = ImageStreamListener((frame, _) {
      frame.dispose();
      if (!ready.isCompleted) ready.complete();
    }, onError: (Object error, StackTrace? stack) {
      if (!ready.isCompleted) ready.completeError(error, stack);
    });
    stream.addListener(listener);
    try {
      await ready.future;
      return image;
    } finally {
      stream.removeListener(listener);
    }
  }

  static Uri? _avatarUri(String? raw) {
    final uri = Uri.tryParse(raw?.trim() ?? '');
    if (uri == null ||
        !uri.hasAuthority ||
        !const {'http', 'https'}.contains(uri.scheme)) {
      return null;
    }
    if (uri.host != 'photo.chaoxing.com') return uri;
    return uri.replace(scheme: 'https', queryParameters: {
      ...uri.queryParameters,
      'psize': '160_160c',
      'ext': 'png',
    });
  }

  Future<File> _file() async =>
      File('${(await _directory()).path}/study_assistant_avatar_v1.json');

  void _display(ImageProvider? next) {
    final previous = value;
    value = next;
    if (previous != null && previous != next) unawaited(previous.evict());
  }

  // Serializing replacement and deletion also covers logout during a write.
  Future<void> _write(Future<void> Function(File) action) {
    return _diskWrite = _diskWrite.then((_) async {
      try {
        await action(await _file());
      } catch (_) {
        // A full or unavailable cache should not block login or avatar display.
      }
    });
  }

  Future<void> clear() {
    _request?.cancel();
    _request = null;
    _pending = null;
    _nextCheck = null;
    _owner = null;
    _url = null;
    _display(null);
    return _write((file) async {
      for (final entry in [file, File('${file.path}.tmp')]) {
        if (await entry.exists()) await entry.delete();
      }
    });
  }

  @override
  void dispose() {
    _request?.cancel();
    _dio.close();
    super.dispose();
  }
}
