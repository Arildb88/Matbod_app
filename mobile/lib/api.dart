import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

class ApiError implements Exception {
  const ApiError(this.message, [this.status]);
  final String message;
  final int? status;

  @override
  String toString() => message;
}

String newOperationKey() {
  final random = Random.secure();
  return base64Url.encode(List.generate(24, (_) => random.nextInt(256)));
}

String normalizeBarcode(String input) {
  final code = input.trim();
  return RegExp(r'^\d{12}$').hasMatch(code) ? '0$code' : code;
}

class MatbodApi {
  MatbodApi(this.base, {this.token});
  final Uri base;
  final String? token;

  static Uri parseAddress(String input) {
    final uri = Uri.tryParse(input.trim());
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.userInfo.isNotEmpty) {
      throw const ApiError(
        'Oppgi en serveradresse som starter med http:// eller https://.',
      );
    }
    if (uri.scheme == 'http' && !_isLocal(uri.host)) {
      throw const ApiError('Eksterne servere må bruke HTTPS.');
    }
    return uri.replace(path: uri.path.replaceAll(RegExp(r'/+$'), ''));
  }

  static bool _isLocal(String host) {
    if (host == 'localhost' || host == '::1' || host.endsWith('.local')) {
      return true;
    }
    final parts = host.split('.');
    if (parts.length != 4) return false;
    final bytes = parts.map(int.tryParse).toList();
    if (bytes.any((part) => part == null || part < 0 || part > 255)) {
      return false;
    }
    final first = bytes[0]!;
    final second = bytes[1]!;
    return first == 10 ||
        first == 127 ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168) ||
        (first == 100 && second >= 64 && second <= 127);
  }

  bool get supportsSocialLogin => base.scheme == 'https';

  Future<Json> get(String path) => _request('GET', path);
  Future<Json> post(String path, [Json body = const {}]) =>
      _request('POST', path, body);

  Future<Uint8List> productThumbnail(int id) async {
    final client = http.Client();
    try {
      return await (() async {
        final request = http.Request(
          'GET',
          base.replace(path: '${base.path}/product-images/$id/thumbnail'),
        )..followRedirects = false;
        if (token != null) request.headers['Authorization'] = 'Bearer $token';
        final response = await client.send(request);
        if (response.statusCode != 200 ||
            response.headers['content-type'] != 'image/jpeg' ||
            (response.contentLength ?? 0) > 65536) {
          throw const ApiError('Kunne ikke hente varebildet.');
        }
        final bytes = await response.stream.toBytes();
        if (bytes.length > 65536) {
          throw const ApiError('Kunne ikke hente varebildet.');
        }
        return bytes;
      })().timeout(const Duration(seconds: 10));
    } on Exception {
      throw const ApiError('Kunne ikke hente varebildet.');
    } finally {
      client.close();
    }
  }

  Future<Json> lookupProduct(String storePath, String barcode) =>
      _request('GET', '$storePath/product-lookup', null, {'barcode': barcode});

  Future<Json> _request(
    String method,
    String path, [
    Json? body,
    Map<String, String>? query,
  ]) async {
    final client = http.Client();
    try {
      return await (() async {
        final uri = base.replace(
          path: '${base.path}$path',
          queryParameters: query,
        );
        final request = http.Request(method, uri)..followRedirects = false;
        if (token != null) {
          request.headers['Authorization'] = 'Bearer $token';
        }
        if (body != null) {
          request.headers['Content-Type'] = 'application/json';
          request.body = jsonEncode(body);
        }
        final response = await client.send(request);
        final text = await response.stream.bytesToString();
        Object? data;
        try {
          data = jsonDecode(text);
        } on FormatException {
          throw const ApiError(
            'Serveradressen ga et svar Matbod ikke kan lese.',
          );
        }
        if (data is! Json) throw const ApiError('Serveren ga et uventet svar.');
        if (response.statusCode != 200) {
          throw ApiError(
            data['error'] as String? ?? 'Serveren svarte med en feil.',
            response.statusCode,
          );
        }
        return data;
      })().timeout(
        Duration(
          seconds:
              path.endsWith('/product-images/upload') ||
                  path.endsWith('/invite/email')
              ? 35
              : 10,
        ),
      );
    } on ApiError {
      rethrow;
    } on Exception {
      throw const ApiError(
        'Får ikke kontakt med Matbod-serveren. Sjekk adressen og nettverket.',
      );
    } finally {
      client.close();
    }
  }
}

class Pantry {
  const Pantry.empty()
    : products = const [],
      batches = const [],
      lists = const [],
      items = const [],
      lowStock = const [];

  Pantry.fromJson(Json json)
    : products = rows(json, 'products'),
      batches = rows(json, 'batches'),
      lists = rows(json, 'lists'),
      items = rows(json, 'items'),
      lowStock = rows(json, 'lowStock');

  final List<Json> products;
  final List<Json> batches;
  final List<Json> lists;
  final List<Json> items;
  final List<Json> lowStock;
}

List<Json> rows(Json json, String key) => (json[key] as List).cast<Json>();

String displayDate(String? iso) {
  if (iso == null) return 'Uten dato';
  final parts = iso.split('-');
  return '${parts[2]}.${parts[1]}.${parts[0]}';
}
