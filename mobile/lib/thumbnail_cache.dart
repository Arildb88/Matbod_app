import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'thumbnail_cache_io.dart'
    if (dart.library.js_interop) 'thumbnail_cache_web.dart'
    as disk;

final _downloads = <String, Future<Uint8List>>{};

Future<Uint8List> cachedThumbnail(
  String origin,
  String session,
  int id,
  Future<Uint8List> Function() download,
) {
  final key = sha256.convert(utf8.encode('$origin\n$session\n$id')).toString();
  final current = _downloads[key];
  if (current != null) return current;
  final result = () async {
    final local = await disk.readThumbnail(key);
    if (local != null) return local;
    final bytes = await download();
    await disk.writeThumbnail(key, bytes);
    return bytes;
  }();
  _downloads[key] = result;
  return result.whenComplete(() => _downloads.remove(key));
}
