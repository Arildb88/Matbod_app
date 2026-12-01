import 'dart:convert';
import 'dart:io';
import 'dart:math';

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
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final bytes = address.rawAddress;
    // Private networks, loopback and shared address space (including Tailscale).
    return bytes[0] == 10 ||
        bytes[0] == 127 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168) ||
        (bytes[0] == 100 && bytes[1] >= 64 && bytes[1] <= 127);
  }

  bool get supportsSocialLogin => base.scheme == 'https';

  Future<Json> get(String path) => _request('GET', path);
  Future<Json> post(String path, [Json body = const {}]) =>
      _request('POST', path, body);

  Future<Json> lookupProduct(String storePath, String barcode) =>
      _request('GET', '$storePath/product-lookup', null, {'barcode': barcode});

  Future<Json> _request(
    String method,
    String path, [
    Json? body,
    Map<String, String>? query,
  ]) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      return await (() async {
        final uri = base.replace(
          path: '${base.path}$path',
          queryParameters: query,
        );
        final request = await client.openUrl(method, uri);
        request.followRedirects = false;
        if (token != null) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        final text = await utf8.decoder.bind(response).join();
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
      })().timeout(const Duration(seconds: 10));
    } on ApiError {
      rethrow;
    } on Exception {
      throw const ApiError(
        'Får ikke kontakt med Matbod-serveren. Sjekk adressen og nettverket.',
      );
    } finally {
      client.close(force: true);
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
