import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

Future<Directory> _directory() async {
  final base = await getTemporaryDirectory();
  return Directory('${base.path}/matbod-thumbnails-v1').create(recursive: true);
}

Future<Uint8List?> readThumbnail(String key) async {
  try {
    final directory = await _directory();
    final file = File('${directory.path}/$key.jpg');
    final stat = await file.stat();
    if (stat.type == FileSystemEntityType.file &&
        DateTime.now().difference(stat.modified) < const Duration(days: 7)) {
      return await file.readAsBytes();
    }
  } on Exception {
    // The thumbnail remains readable from the server.
  }
  return null;
}

Future<void> writeThumbnail(String key, Uint8List bytes) async {
  try {
    final directory = await _directory();
    final temp = File('${directory.path}/$key.tmp');
    await temp.writeAsBytes(bytes);
    await temp.rename('${directory.path}/$key.jpg');
    final files = [
      await for (final file in directory.list())
        if (file is File && file.path.endsWith('.jpg'))
          (file: file, modified: await file.lastModified()),
    ]..sort((a, b) => b.modified.compareTo(a.modified));
    for (final entry in files.skip(128)) {
      await entry.file.delete();
    }
  } on Exception {
    // A full or unavailable cache never prevents displaying a fetched image.
  }
}
