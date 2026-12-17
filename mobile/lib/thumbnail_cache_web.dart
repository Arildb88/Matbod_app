import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart';

JSString _url(String key) =>
    Uri.base.resolve('/__matbod_thumbnail_cache__/$key').toString().toJS;
Future<Cache> _cache() => window.caches.open('matbod-thumbnails-v1').toDart;

Future<Uint8List?> readThumbnail(String key) async {
  try {
    final cache = await _cache();
    final response = await cache.match(_url(key)).toDart;
    final issued = DateTime.tryParse(
      response?.headers.get('x-matbod-cached') ?? '',
    );
    if (response != null &&
        issued != null &&
        DateTime.now().difference(issued) < const Duration(days: 7)) {
      return (await response.arrayBuffer().toDart).toDart.asUint8List();
    }
  } catch (_) {
    // Storage can be restricted in some browsers.
  }
  return null;
}

Future<void> writeThumbnail(String key, Uint8List bytes) async {
  try {
    final cache = await _cache();
    final headers = Headers()
      ..set('x-matbod-cached', DateTime.now().toIso8601String());
    await cache
        .put(_url(key), Response(bytes.toJS, ResponseInit(headers: headers)))
        .toDart;
    final entries = (await cache.keys().toDart).toDart;
    for (final request in entries.take(
      entries.length > 128 ? entries.length - 128 : 0,
    )) {
      await cache.delete(request).toDart;
    }
  } catch (_) {
    // Storage can be restricted in some browsers.
  }
}
