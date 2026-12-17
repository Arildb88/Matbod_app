import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'admin.dart';
import 'api.dart';
import 'household.dart';
import 'profile.dart';
import 'product_images.dart';
import 'scanner.dart';

void main() => runApp(const MatbodApp());

const _pine = Color(0xFF245542);
const _canvas = Color(0xFFF6F5EE);
const _storage = FlutterSecureStorage();
const _externalScannerKey = 'external_scanner_enabled';
const _defaultServer = String.fromEnvironment('MATBOD_API_URL');
const _invitationStorageKey = 'pending_email_invitation';
const _invitationHost = 'matbod.tempo100.eu';

typedef _Invitation = ({String code, String address});

_Invitation? _readInvitation(Uri uri) {
  if (uri.path != '/invite' ||
      !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(uri.fragment)) {
    return null;
  }
  final origin = !uri.hasAuthority
      ? 'https://$_invitationHost'
      : uri.scheme == 'https' &&
            uri.userInfo.isEmpty &&
            (uri.host == _invitationHost ||
                (kIsWeb && uri.origin == Uri.base.origin))
      ? uri.origin
      : null;
  if (origin == null) return null;
  return (code: uri.fragment, address: '$origin/api');
}

class MatbodApp extends StatefulWidget {
  const MatbodApp({super.key});

  @override
  State<MatbodApp> createState() => _MatbodAppState();
}

class _MatbodAppState extends State<MatbodApp> with WidgetsBindingObserver {
  MatbodApi? _api;
  String _address = _defaultServer;
  bool _starting = true;
  _Invitation? _invitation;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initial = kIsWeb
        ? Uri.base
        : Uri.tryParse(
            WidgetsBinding.instance.platformDispatcher.defaultRouteName,
          );
    if (initial != null) _invitation = _readInvitation(initial);
    unawaited(_restore());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async {
    final invitation = _readInvitation(routeInformation.uri);
    if (invitation == null) return false;
    setState(() {
      _invitation = invitation;
      if (_address != invitation.address) {
        _address = invitation.address;
        _api = null;
      }
    });
    await _rememberInvitation();
    return true;
  }

  Future<void> _rememberInvitation() async {
    final invitation = _invitation;
    try {
      if (invitation == null) {
        await _storage.delete(key: _invitationStorageKey);
      } else {
        await _storage.write(
          key: _invitationStorageKey,
          value: Uri.parse(invitation.address)
              .replace(path: '/invite', fragment: invitation.code)
              .toString(),
        );
      }
    } on Exception {
      // The active invite remains available in this app session.
    }
  }

  void _clearInvitation(String code) {
    if (_invitation?.code != code) return;
    setState(() => _invitation = null);
    unawaited(_rememberInvitation());
    if (kIsWeb && Uri.base.path == '/invite') {
      unawaited(
        SystemNavigator.routeInformationUpdated(
          uri: Uri(path: '/'),
          replace: true,
        ),
      );
    }
  }

  Future<void> _restore() async {
    try {
      _address = await _storage.read(key: 'server') ?? _defaultServer;
      final saved = await _storage.read(key: _invitationStorageKey);
      final savedUri = saved == null ? null : Uri.tryParse(saved);
      if (savedUri != null) _invitation ??= _readInvitation(savedUri);
      final invitedAddress = _invitation?.address;
      final token = await _storage.read(key: 'session');
      if (token != null &&
          (invitedAddress == null || invitedAddress == _address)) {
        _api = MatbodApi(MatbodApi.parseAddress(_address), token: token);
      }
      if (invitedAddress != null) _address = invitedAddress;
    } on Exception {
      _api = null;
    }
    if (_invitation case final invitation?) {
      _address = invitation.address;
      unawaited(_rememberInvitation());
    }
    if (mounted) setState(() => _starting = false);
  }

  Future<void> _login(Uri base, String token) async {
    await _storage.delete(key: 'session');
    await _storage.write(key: 'server', value: base.toString());
    await _storage.write(key: 'session', value: token);
    if (!mounted) return;
    setState(() {
      _address = base.toString();
      _api = MatbodApi(base, token: token);
    });
  }

  Future<void> _logout({bool revoke = true}) async {
    final api = _api;
    // Delete locally before leaving the signed-in view.
    await _storage.delete(key: 'session');
    if (!mounted) return;
    setState(() => _api = null);
    if (revoke && api != null) {
      try {
        await api.post('/logout');
      } on ApiError {
        // The session is already removed from this device.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.fromSeed(seedColor: _pine)
        .copyWith(surface: _canvas, primary: _pine);
    return MaterialApp(
      title: 'Matbod',
      initialRoute: '/',
      debugShowCheckedModeBanner: false,
      locale: const Locale('nb'),
      supportedLocales: const [Locale('nb'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        colorScheme: colors,
        scaffoldBackgroundColor: _canvas,
        appBarTheme: const AppBarTheme(
          backgroundColor: _canvas,
          surfaceTintColor: Colors.transparent,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          margin: const EdgeInsets.symmetric(vertical: 5),
          color: const Color(0xFFFFFFFF),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        ),
      ),
      home: _starting
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : _api == null
          ? SignInPage(
              key: ValueKey(_address),
              address: _address,
              onLogin: _login,
              invited: _invitation != null,
            )
          : HomePage(
              api: _api!,
              onLogout: _logout,
              invitationCode: _api?.base.toString() == _invitation?.address
                  ? _invitation?.code
                  : null,
              onInvitationDone: _clearInvitation,
            ),
    );
  }
}

class SignInPage extends StatefulWidget {
  const SignInPage({
    super.key,
    required this.address,
    required this.onLogin,
    this.invited = false,
  });
  final String address;
  final Future<void> Function(Uri, String) onLogin;
  final bool invited;

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  late final TextEditingController _server;
  bool _register = false;
  bool _busy = false;
  bool _showServer = false;
  String? _error;
  Json _options = const {};
  Timer? _serverDebounce;
  bool _social = false;
  int _loginVersion = 0;

  @override
  void initState() {
    super.initState();
    _server = TextEditingController(text: widget.address);
    _showServer = widget.address.isEmpty;
    if (!_showServer) unawaited(_checkOptions());
  }

  @override
  void dispose() {
    _serverDebounce?.cancel();
    _server.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _checkOptions() async {
    final address = _server.text;
    Json options = const {};
    try {
      final api = MatbodApi(MatbodApi.parseAddress(address));
      options = await api.get('/auth/options');
      if (!api.supportsSocialLogin) options.remove('providers');
    } on ApiError {
      // E-postinnlogging kan fortsatt brukes mot eldre servere.
    }
    if (mounted && address == _server.text) setState(() => _options = options);
  }

  Future<void> _socialLogin(String provider) async {
    if (_busy) return;
    final version = ++_loginVersion;
    setState(() {
      _busy = true;
      _social = true;
      _error = null;
    });
    try {
      final api = MatbodApi(MatbodApi.parseAddress(_server.text));
      final flow = await api.post('/oauth/start', {'provider': provider});
      if (!mounted || version != _loginVersion) return;
      final result = await completeSocialLogin(
        api,
        flow,
        () => mounted && version == _loginVersion,
      );
      if (result != null && mounted && version == _loginVersion) {
        setState(() => _social = false);
        await widget.onLogin(api.base, result['token'] as String);
      }
    } catch (error) {
      if (mounted && version == _loginVersion) {
        setState(
          () => _error = error is ApiError
              ? error.message
              : 'Kunne ikke fullføre innloggingen.',
        );
      }
    } finally {
      if (mounted && version == _loginVersion) {
        setState(() {
          _busy = false;
          _social = false;
        });
      }
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final base = MatbodApi.parseAddress(_server.text);
      final result = await MatbodApi(base).post(
        _register ? '/register' : '/login',
        {'email': _email.text.trim(), 'password': _password.text},
      );
      await widget.onLogin(base, result['token'] as String);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiError
              ? error.message
              : 'Kunne ikke lagre innloggingen.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recoverPassword() async {
    if (_busy) return;
    try {
      final api = MatbodApi(MatbodApi.parseAddress(_server.text));
      final session = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) =>
              PasswordRecoveryPage(api: api, email: _email.text.trim()),
        ),
      );
      if (mounted && session != null) await widget.onLogin(api.base, session);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _error = error is ApiError
            ? error.message
            : 'Kunne ikke lagre innloggingen.',
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(26),
            children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: CircleAvatar(
                  radius: 33,
                  backgroundColor: _pine,
                  foregroundColor: Colors.white,
                  child: Icon(Icons.kitchen_outlined, size: 32),
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'Matbod',
                style: Theme.of(context).textTheme.displayMedium?.copyWith(
                  color: _pine,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -2,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.invited
                    ? 'Logg inn eller opprett konto med e-postadressen som mottok invitasjonen.'
                    : _register
                    ? 'Opprett en konto for å dele bod og handlelister.'
                    : 'Logg inn for å åpne boden din.',
              ),
              const SizedBox(height: 24),
              if (_showServer) ...[
                TextField(
                  controller: _server,
                  enabled: !_busy,
                  keyboardType: TextInputType.url,
                  onChanged: (_) {
                    setState(() => _options = const {});
                    _serverDebounce?.cancel();
                    _serverDebounce = Timer(
                      const Duration(milliseconds: 500),
                      _checkOptions,
                    );
                  },
                  decoration: const InputDecoration(
                    labelText: 'Serveradresse',
                    hintText: 'http://192.168.1.50:8080',
                  ),
                ),
                const SizedBox(height: 12),
              ],
              AutofillGroup(
                child: Column(
                  children: [
                    TextField(
                      controller: _email,
                      enabled: !_busy,
                      keyboardType: TextInputType.emailAddress,
                      autofillHints: const [AutofillHints.email],
                      decoration: const InputDecoration(labelText: 'E-post'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _password,
                      enabled: !_busy,
                      obscureText: true,
                      autofillHints: [
                        _register
                            ? AutofillHints.newPassword
                            : AutofillHints.password,
                      ],
                      onSubmitted: (_) => _submit(),
                      decoration: const InputDecoration(labelText: 'Passord'),
                    ),
                  ],
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(_register ? 'Opprett konto' : 'Logg inn'),
              ),
              if (!_register)
                TextButton(
                  onPressed: _busy ? null : _recoverPassword,
                  child: const Text('Bruk tilbakestillingskode'),
                ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _register = !_register;
                        _error = null;
                      }),
                child: Text(
                  _register ? 'Har allerede konto' : 'Opprett en konto',
                ),
              ),
              for (final provider
                  in (_options['providers'] as List? ?? const [])
                      .cast<String>())
                OutlinedButton(
                  onPressed: _busy ? null : () => _socialLogin(provider),
                  child: Text('Fortsett med ${providerName(provider)}'),
                ),
              if (_social)
                ListTile(
                  title: const Text(
                    'Fullfør i nettleseren og gå tilbake til Matbod.',
                  ),
                  trailing: TextButton(
                    onPressed: () => setState(() {
                      _loginVersion++;
                      _busy = false;
                      _social = false;
                    }),
                    child: const Text('Avbryt'),
                  ),
                ),
              for (final entry in {
                'privacyUrl': 'Personvern',
                'deletionUrl': 'Slett konto på nett',
              }.entries)
                if (_options[entry.key] case final String url)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () async {
                            try {
                              if (await openPublicPage(url)) return;
                            } on Exception {
                              // Vis samme melding når nettleseren ikke kan åpnes.
                            }
                            if (mounted) {
                              setState(
                                () => _error = 'Kunne ikke åpne nettsiden.',
                              );
                            }
                          },
                    child: Text(entry.value),
                  ),
              if (!_showServer)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _showServer = true),
                  child: const Text('Endre serveradresse'),
                ),
              if (kIsWeb && widget.invited)
                for (final entry in {
                  'androidDownloadUrl': 'Last ned Matbod for Android',
                  'iosDownloadUrl': 'Last ned Matbod for iPhone',
                }.entries)
                  if (_options[entry.key] case final String url)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () async {
                              await openPublicPage(url);
                            },
                      child: Text(entry.value),
                    ),
            ],
          ),
        ),
      ),
    ),
  );
}

enum _StockInput { camera, external, manual }

enum _DeleteStockChoice { one, all }

enum _StockEdit { quantity, minimum, expiry, clearExpiry }

List<Json> _matchingListItems(List<Json> items, String name) {
  String normalized(String value) =>
      value.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final target = normalized(name);
  return items
      .where((item) => normalized(item['name'] as String) == target)
      .toList();
}

const _defaultExpiryWarningDays = 10;

enum _ExpiryWarning {
  expired('Utgått på dato'),
  today('Går ut i dag'),
  soon('Går snart ut');

  const _ExpiryWarning(this.label);
  final String label;
}

_ExpiryWarning? _expiryWarning(String? date, DateTime today, int warningDays) {
  final expiry = DateTime.tryParse(date ?? '');
  if (expiry == null) return null;
  final days = DateTime.utc(
    expiry.year,
    expiry.month,
    expiry.day,
  ).difference(today).inDays;
  if (days < 0) return _ExpiryWarning.expired;
  if (days == 0) return _ExpiryWarning.today;
  if (days <= warningDays) return _ExpiryWarning.soon;
  return null;
}

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.api,
    required this.onLogout,
    this.invitationCode,
    this.onInvitationDone,
  });
  final MatbodApi api;
  final Future<void> Function({bool revoke}) onLogout;
  final String? invitationCode;
  final void Function(String code)? onInvitationDone;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _productSearch = TextEditingController();
  final _searchFocus = FocusNode();
  late final _barcodeInput = BarcodeKeyboardInput(_receiveBarcode);
  Timer? _searchScanTimer;
  String? _exactBarcode;
  List<Json> _stores = [];
  Json? _store;
  Pantry _pantry = const Pantry.empty();
  Timer? _poll;
  bool _loading = true;
  bool _writing = false;
  String? _error;
  String _email = '';
  int _tab = 0;
  int? _listId;
  int _expiryWarningDays = _defaultExpiryWarningDays;
  int _refreshVersion = 0;
  bool _polling = false;
  bool _externalScanner = false;
  bool _imageAdmin = false;
  bool _appAdmin = false;
  bool _emailInvitations = false;
  bool _scannerPreferenceReady = false;

  String get _storePath => '/stores/${_store!['id']}';

  @override
  void initState() {
    super.initState();
    unawaited(_restoreScannerPreference());
    unawaited(_loadStores());
    _poll = Timer.periodic(const Duration(seconds: 4), (_) {
      if (_store != null && !_loading && !_writing && !_polling) {
        _polling = true;
        unawaited(_refresh().whenComplete(() => _polling = false));
      }
    });
  }

  @override
  void dispose() {
    if (_externalScanner) _setScannerListening(false);
    _poll?.cancel();
    _searchScanTimer?.cancel();
    _searchFocus.dispose();
    _productSearch.dispose();
    super.dispose();
  }

  Future<void> _restoreScannerPreference() async {
    var enabled = false;
    try {
      enabled = await _storage.read(key: _externalScannerKey) == 'true';
    } on Exception {
      // The camera remains available if device preferences cannot be read.
    }
    if (!mounted) return;
    if (enabled) _setScannerListening(true);
    setState(() => _scannerPreferenceReady = true);
  }

  void _setScannerListening(bool enabled) {
    _externalScanner = enabled;
    if (enabled) {
      FocusManager.instance.addEarlyKeyEventHandler(_handleBarcodeKey);
    } else {
      FocusManager.instance.removeEarlyKeyEventHandler(_handleBarcodeKey);
      _barcodeInput.clear();
      _searchScanTimer?.cancel();
    }
  }

  Future<void> _changeScannerPreference(bool enabled) => _write(() async {
    await _storage.write(key: _externalScannerKey, value: enabled.toString());
    if (mounted) setState(() => _setScannerListening(enabled));
  });

  bool get _canSearchBarcode {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return mounted &&
        _store != null &&
        !_loading &&
        !_writing &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed) &&
        ModalRoute.of(context)?.isCurrent == true;
  }

  bool get _canReceiveBarcode {
    if (!_externalScanner || !_canSearchBarcode) return false;
    if (_searchFocus.hasFocus) return true;
    final focus = FocusManager.instance.primaryFocus?.context;
    return focus?.widget is! EditableText &&
        focus?.findAncestorWidgetOfExactType<EditableText>() == null;
  }

  KeyEventResult _handleBarcodeKey(KeyEvent event) {
    if (!_canReceiveBarcode) {
      _barcodeInput.clear();
      return KeyEventResult.ignored;
    }
    return _barcodeInput.handle(event)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  bool _receiveBarcode(String barcode) {
    if (!_canReceiveBarcode) return false;
    if (_searchFocus.hasFocus && !_looksLikeBarcode(barcode)) return false;
    return _searchBarcode(barcode);
  }

  bool _looksLikeBarcode(String barcode) =>
      RegExp(r'^\d{6,14}$').hasMatch(barcode) ||
      _pantry.products.any((product) => product['barcode'] == barcode);

  void _clearProductSearch() {
    _searchScanTimer?.cancel();
    _barcodeInput.clear();
    _exactBarcode = null;
    _productSearch.clear();
  }

  void _onSearchChanged(String value) {
    setState(() => _exactBarcode = null);
    _searchScanTimer?.cancel();
    // Some web scanners deliver the whole barcode as text input rather than keys.
    if (!_externalScanner || !isRetailBarcode(value.trim())) return;
    final barcode = normalizeBarcode(value);
    _searchScanTimer = Timer(const Duration(milliseconds: 450), () {
      if (_externalScanner &&
          _searchFocus.hasFocus &&
          _productSearch.text == value) {
        _searchBarcode(barcode);
      }
    });
  }

  bool _searchBarcode(String barcode) {
    if (!_canSearchBarcode) return false;
    _searchScanTimer?.cancel();
    _barcodeInput.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    final path = _storePath;
    final shoppingListId = _tab == 1 ? _listId : null;
    if (shoppingListId != null) {
      unawaited(
        _write(() async {
          final message = await _addScanned(
            context,
            path,
            barcode,
            _knownProduct(barcode),
            shoppingListId: shoppingListId,
          );
          if (message != null) _notify(message);
        }),
      );
      return true;
    }
    setState(() {
      _exactBarcode = barcode;
      _productSearch.text = barcode;
      _tab = 0;
    });
    unawaited(
      _write(() async {
        final snapshot = await widget.api.get('$path/snapshot');
        if (!mounted ||
            _store == null ||
            _storePath != path ||
            ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        final product = rows(
          snapshot,
          'products',
        ).where((product) => product['barcode'] == barcode).firstOrNull;
        final quantity = product?['quantity'] as int? ?? 0;
        final choice = await showDialog<ScanMode>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(product?['name'] as String? ?? 'Skannet vare'),
            content: Text('Strekkode $barcode\n$quantity stk på lager'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Avbryt'),
              ),
              if (quantity > 0)
                OutlinedButton(
                  onPressed: () => Navigator.pop(context, ScanMode.take),
                  child: const Text('Ta ut én'),
                ),
              FilledButton(
                onPressed: () => Navigator.pop(context, ScanMode.add),
                child: const Text('Legg inn'),
              ),
            ],
          ),
        );
        if (!mounted || choice == null) return;
        final message = choice == ScanMode.take
            ? await _moveStock(path, {'barcode': barcode}, taking: true)
            : await _addScanned(context, path, barcode, product);
        if (message != null) _notify(message);
      }),
    );
    return true;
  }

  Future<void> _loadStores([int? preferred]) async {
    try {
      final result = await widget.api.get('/stores');
      if (!mounted) return;
      _refreshVersion++;
      final stores = rows(result, 'stores');
      final selected = preferred ?? _store?['id'];
      final store =
          stores.where((s) => s['id'] == selected).firstOrNull ??
          stores.firstOrNull;
      if (store?['id'] != _store?['id']) _clearProductSearch();
      setState(() {
        _email = result['email'] as String;
        _imageAdmin = result['imageAdmin'] == true;
        _appAdmin = result['appAdmin'] == true;
        _emailInvitations = result['emailInvitations'] == true;
        _expiryWarningDays =
            result['expiryWarningDays'] as int? ?? _defaultExpiryWarningDays;
        _stores = stores;
        _store = store;
        _pantry = const Pantry.empty();
        _listId = null;
        _loading = store != null;
        _error = null;
      });
      if (store != null) await _refresh();
    } catch (error) {
      if (!mounted) return;
      if (error is ApiError && error.status == 401) {
        await widget.onLogout(revoke: false);
        return;
      }
      setState(() {
        _loading = false;
        _error = _message(error);
      });
    }
  }

  Future<void> _refresh() async {
    if (_store == null) return;
    final version = ++_refreshVersion;
    try {
      final data = await widget.api.get('$_storePath/snapshot');
      final pantry = Pantry.fromJson(data);
      if (!mounted || version != _refreshVersion) return;
      setState(() {
        _pantry = pantry;
        if (data['owner'] case final int owner) {
          _store = {..._store!, 'owner': owner};
          _stores = _stores
              .map((store) => store['id'] == _store!['id'] ? _store! : store)
              .toList();
        }
        _listId ??= pantry.lists.firstOrNull?['id'] as int?;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || version != _refreshVersion) return;
      if (error is ApiError && error.status == 404) {
        await _loadStores();
        return;
      }
      if (error is ApiError && error.status == 401) {
        Navigator.of(context).popUntil((route) => route.isFirst);
        await widget.onLogout(revoke: false);
        return;
      }
      setState(() {
        _error = _message(error);
        _loading = false;
      });
    }
  }

  String _message(Object error) =>
      error is ApiError ? error.message : 'Kunne ikke fullføre handlingen.';

  void _notify(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _write(Future<void> Function() action) async {
    if (_writing) return;
    setState(() => _writing = true);
    try {
      await action();
    } catch (error) {
      _notify(_message(error));
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Future<void> _createOrJoin({required bool join}) async {
    final val = await _ask(
      join ? 'Bli med i en bod' : 'Opprett bod',
      join ? 'Invitasjonskode' : 'Navn på boden',
    );
    if (val == null || !mounted) return;
    await _write(() async {
      final result = await widget.api.post(join ? '/join' : '/stores', {
        join ? 'code' : 'name': val,
      });
      await _loadStores(result['id'] as int);
      if (mounted) setState(() => _tab = 0);
    });
  }

  Future<void> _chooseStore() async {
    final choice = await showModalBottomSheet<({int? storeId})>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final store in _stores)
              ListTile(
                leading: Icon(
                  store['id'] == _store?['id']
                      ? Icons.check_circle_outline
                      : Icons.kitchen_outlined,
                ),
                title: Text(store['name'] as String),
                selected: store['id'] == _store?['id'],
                onTap: () =>
                    Navigator.pop(context, (storeId: store['id'] as int)),
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('Opprett bod'),
              onTap: () => Navigator.pop(context, (storeId: null)),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice.storeId == null) {
      await _createOrJoin(join: false);
    } else if (choice.storeId != _store?['id']) {
      await _loadStores(choice.storeId);
    }
  }

  Future<void> _invite(int storeId, BuildContext pageContext) async {
    if (_emailInvitations) {
      final viaEmail = await showDialog<bool>(
        context: pageContext,
        builder: (context) => SimpleDialog(
          title: const Text('Inviter til boden'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send invitasjon på e-post'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vis invitasjonskode'),
            ),
          ],
        ),
      );
      if (!pageContext.mounted || viaEmail == null) return;
      if (viaEmail) {
        final email = await showDialog<String>(
          context: pageContext,
          builder: (_) => const _TextDialog(
            title: 'Send invitasjon',
            label: 'E-postadresse',
            initial: '',
            number: false,
          ),
        );
        if (email == null || !pageContext.mounted) return;
        await widget.api.post('/stores/$storeId/invite/email', {
          'email': email,
        });
        if (pageContext.mounted) _notify('Invitasjonen er sendt.');
        return;
      }
    }
    final result = await widget.api.post('/stores/$storeId/invite');
    if (!pageContext.mounted) return;
    final code = result['code'] as String;
    await showDialog<void>(
      context: pageContext,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Inviter til boden'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Den andre brukeren velger «Bli med i en bod». Koden kan brukes én gang og gjelder i 24 timer.',
            ),
            const SizedBox(height: 14),
            SelectableText(
              code,
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Lukk'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));
              if (!dialogContext.mounted) return;
              Navigator.pop(dialogContext);
              _notify('Invitasjonskoden er kopiert.');
            },
            icon: const Icon(Icons.content_copy),
            label: const Text('Kopier'),
          ),
        ],
      ),
    );
  }

  Json? _knownProduct(String barcode) => _pantry.products
      .where((product) => product['barcode'] == barcode)
      .firstOrNull;

  Future<_StockInput?> _chooseScanSource({required bool manualBarcode}) {
    return showModalBottomSheet<_StockInput>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
                title: const Text('Telefonkamera'),
                onTap: () => Navigator.pop(context, _StockInput.camera),
              ),
              ListTile(
                leading: const Icon(Icons.barcode_reader),
                title: const Text('Ekstern strekkodeskanner'),
                subtitle: const Text('Bluetooth eller USB i tastaturmodus'),
                onTap: () => Navigator.pop(context, _StockInput.external),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(
                  manualBarcode ? 'Skriv inn strekkode' : 'Registrer manuelt',
                ),
                onTap: () => Navigator.pop(context, _StockInput.manual),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _scan(ScanMode mode, {int? shoppingListId}) async {
    final manualBarcode = mode == ScanMode.take || shoppingListId != null;
    final source = await _chooseScanSource(manualBarcode: manualBarcode);
    if (!mounted || source == null || _store == null) return;
    final path = _storePath;
    if (source == _StockInput.manual) {
      if (manualBarcode) {
        final barcode = await showManualBarcode(context);
        if (!mounted || barcode == null) return;
        await _write(() async {
          final message = mode == ScanMode.take
              ? await _moveStock(path, {'barcode': barcode}, taking: true)
              : await _addScanned(
                  context,
                  path,
                  barcode,
                  _knownProduct(barcode),
                  shoppingListId: shoppingListId,
                );
          if (message != null) _notify(message);
        });
        return;
      }
      final message = await showDialog<String>(
        context: context,
        builder: (_) => _AddBatchDialog(
          onSave: (details) => _moveStock(path, details, taking: false),
        ),
      );
      if (mounted && message != null) _notify(message);
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ScannerPage(
          mode: shoppingListId == null ? mode : ScanMode.shopping,
          source: source == _StockInput.camera
              ? ScanSource.camera
              : ScanSource.external,
          onScan: (context, barcode) => mode == ScanMode.take
              ? _moveStock(path, {'barcode': barcode}, taking: true)
              : _addScanned(
                  context,
                  path,
                  barcode,
                  _knownProduct(barcode),
                  shoppingListId: shoppingListId,
                ),
        ),
      ),
    );
  }

  Future<void> _scanForSearch() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final barcode = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => ScannerPage(
          mode: ScanMode.search,
          source: ScanSource.camera,
          onScan: (context, barcode) async {
            Navigator.pop(context, barcode);
            return 'Strekkode lest.';
          },
        ),
      ),
    );
    if (mounted && barcode != null) _searchBarcode(barcode);
  }

  Future<String?> _addScanned(
    BuildContext context,
    String path,
    String barcode,
    Json? existing, {
    int? shoppingListId,
  }) async {
    final request = <String, dynamic>{'barcode': barcode};
    final shoppingItems = shoppingListId == null
        ? const <Json>[]
        : _pantry.items
              .where((item) => item['listId'] == shoppingListId)
              .toList();
    final automaticList =
        shoppingListId != null &&
        _pantry.lists.any(
          (list) => list['id'] == shoppingListId && list['automatic'] == 1,
        );
    String? suggestedName;
    if (existing == null) {
      try {
        final lookup = await widget.api.lookupProduct(path, barcode);
        if (lookup['name'] case final String name) {
          if (lookup['source'] == 'matbod') {
            existing = {'name': name};
          } else if (lookup['source'] == 'open-food-facts') {
            suggestedName = name;
          }
        }
      } on ApiError {
        // Manuell registrering fungerer også uten et katalogtreff.
      }
    }
    if (!context.mounted) return null;
    final name = existing?['name'] as String? ?? suggestedName;
    if (shoppingListId != null && name != null) {
      final matching = _matchingListItems(shoppingItems, name);
      final productId = existing?['id'];
      final automaticMatch =
          automaticList &&
          productId != null &&
          _pantry.lowStock.any((item) => item['productId'] == productId);
      if (matching.length == 1 || (matching.isEmpty && automaticMatch)) {
        return _moveStock(
          path,
          {
            ...request,
            'name': name,
            'quantity': 1,
            if (matching.length == 1) 'shoppingItem': matching.single,
          },
          taking: false,
          refreshNow: true,
        );
      }
    }
    final details = await showDialog<Json>(
      context: context,
      builder: (_) => _AddBatchDialog(
        barcode: barcode,
        product: existing,
        suggestedName: suggestedName,
        shoppingItems: shoppingItems,
      ),
    );
    if (details == null) return null;
    request.addAll(details);
    return _moveStock(
      path,
      request,
      taking: false,
      refreshNow: shoppingListId != null,
    );
  }

  Future<String> _moveStock(
    String path,
    Json details, {
    required bool taking,
    bool refreshNow = false,
  }) async {
    final route = '$path/stock/${taking ? 'take' : 'add'}';
    final result = await _saveStock(route, details);
    if (mounted && _store != null && _storePath == path) {
      final refresh = _refresh();
      if (refreshNow) {
        await refresh;
      } else {
        unawaited(refresh);
      }
    }
    final name = result['name'];
    final date = result['expiresOn'] as String?;
    final dateLabel = date == null ? '' : ', ${displayDate(date)}';
    return taking
        ? 'Tok ut 1 × $name$dateLabel.'
        : 'La inn ${result['quantity']} × $name$dateLabel.';
  }

  Future<Json> _saveStock(String route, Json details) async {
    final request = {...details};
    request['operationKey'] ??= newOperationKey();
    try {
      return await widget.api.post(route, request);
    } on ApiError catch (error) {
      if (error.status != null) rethrow;
      // Reuse the operation key if the first request reached the server.
      return widget.api.post(route, request);
    }
  }

  Future<String?> _ask(
    String title,
    String label, {
    String initial = '',
    bool number = false,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _TextDialog(
      title: title,
      label: label,
      initial: initial,
      number: number,
    ),
  );

  Future<void> _minimum(Json product) async {
    final value = await _ask(
      product['name'] as String,
      'Minimum på lager',
      initial: '${product['minimum']}',
      number: true,
    );
    if (value == null || !mounted) return;
    await _write(() async {
      await widget.api.post('$_storePath/minimum', {
        'id': product['id'],
        'minimum': int.tryParse(value),
      });
      await _refresh();
    });
  }

  Future<void> _changeQuantity(Json product) async {
    final path = _storePath;
    final current = product['quantity'] as int;
    final value = await _ask(
      product['name'] as String,
      'Nytt antall på lager',
      initial: '$current',
      number: true,
    );
    if (!mounted || value == null || int.parse(value) == current) return;
    await _write(() async {
      try {
        final result = await _saveStock('$path/stock/quantity', {
          'productId': product['id'],
          'expectedQuantity': current,
          'quantity': int.parse(value),
        });
        if (mounted) {
          _notify(
            '${result['name']} har nå ${result['quantity']} stk på lager.',
          );
        }
      } finally {
        if (mounted && _store != null && _storePath == path) await _refresh();
      }
    });
  }

  Future<void> _editProduct(Json product, List<Json> batches) async {
    final choice =
        await showModalBottomSheet<({_StockEdit field, Json? batch})>(
          context: context,
          showDragHandle: true,
          builder: (context) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(title: Text(product['name'] as String)),
                ListTile(
                  leading: const Icon(Icons.numbers),
                  title: const Text('Endre antall'),
                  subtitle: Text('${product['quantity']} stk på lager'),
                  onTap: () => Navigator.pop(context, (
                    field: _StockEdit.quantity,
                    batch: null,
                  )),
                ),
                ListTile(
                  leading: const Icon(Icons.tune),
                  title: const Text('Minimum på lager'),
                  subtitle: Text('${product['minimum']} stk'),
                  onTap: () => Navigator.pop(context, (
                    field: _StockEdit.minimum,
                    batch: null,
                  )),
                ),
                if (batches.isNotEmpty) ...[
                  const Divider(),
                  const ListTile(title: Text('Utløpsdato per parti')),
                  for (final batch in batches)
                    ListTile(
                      leading: const Icon(Icons.event_outlined),
                      title: Text(displayDate(batch['expiresOn'] as String?)),
                      subtitle: Text('${batch['quantity']} stk'),
                      onTap: () => Navigator.pop(context, (
                        field: _StockEdit.expiry,
                        batch: batch,
                      )),
                      trailing: batch['expiresOn'] == null
                          ? null
                          : IconButton(
                              tooltip: 'Fjern utløpsdato',
                              icon: const Icon(Icons.event_busy_outlined),
                              onPressed: () => Navigator.pop(context, (
                                field: _StockEdit.clearExpiry,
                                batch: batch,
                              )),
                            ),
                    ),
                ],
              ],
            ),
          ),
        );
    if (!mounted || choice == null) return;
    switch (choice.field) {
      case _StockEdit.quantity:
        await _changeQuantity(product);
      case _StockEdit.minimum:
        await _minimum(product);
      case _StockEdit.expiry:
      case _StockEdit.clearExpiry:
        await _editBatchExpiry(
          product['id'] as int,
          choice.batch!,
          clear: choice.field == _StockEdit.clearExpiry,
        );
    }
  }

  Future<void> _editBatchExpiry(
    int productId,
    Json batch, {
    required bool clear,
  }) async {
    final path = _storePath;
    final current = batch['expiresOn'] as String?;
    String? date;
    if (!clear) {
      final initialDate = current == null
          ? DateTime.now()
          : DateTime.parse(current);
      final firstDate = DateTime(2000);
      final lastDate = DateTime(2100, 12, 31);
      final selected = await showDatePicker(
        context: context,
        initialDate: initialDate,
        firstDate: initialDate.isBefore(firstDate) ? initialDate : firstDate,
        lastDate: initialDate.isAfter(lastDate) ? initialDate : lastDate,
        initialEntryMode: DatePickerEntryMode.input,
      );
      if (selected == null || !mounted) return;
      date = selected.toIso8601String().split('T').first;
    }
    if (date == current) return;
    await _write(() async {
      try {
        await widget.api.post('$path/stock/expiry', {
          'productId': productId,
          'batchId': batch['id'],
          'expectedExpiresOn': current,
          'expiresOn': date,
        });
        if (mounted) _notify('Utløpsdatoen er oppdatert.');
      } finally {
        if (mounted && _store != null && _storePath == path) await _refresh();
      }
    });
  }

  Future<void> _deleteProduct(Json product) async {
    final path = _storePath;
    final quantity = product['quantity'] as int;
    final name = product['name'] as String;
    final choice = await showDialog<_DeleteStockChoice>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Slette $name?'),
        content: Text(
          quantity > 0
              ? 'Du har $quantity stk på lager. «Slett alle» fjerner hele varen og eventuell automatisk oppføring på handlelisten.'
              : 'Varen er utsolgt. «Slett alle» fjerner varekortet og den automatiske oppføringen på handlelisten.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Avbryt'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, _DeleteStockChoice.all),
            child: const Text('Slett alle'),
          ),
          if (quantity > 0)
            FilledButton(
              onPressed: () => Navigator.pop(context, _DeleteStockChoice.one),
              child: const Text('Slett én'),
            ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    await _write(() async {
      if (choice == _DeleteStockChoice.one) {
        final message = await _moveStock(
          path,
          {'productId': product['id']},
          taking: true,
          refreshNow: true,
        );
        if (mounted) _notify(message);
        return;
      }
      try {
        await _saveStock('$path/stock/delete', {
          'productId': product['id'],
          'quantity': quantity,
        });
      } finally {
        if (mounted && _store != null && _storePath == path) await _refresh();
      }
      if (mounted && _store != null && _storePath == path) {
        _notify('$name ble slettet fra boden.');
      }
    });
  }

  Future<void> _editExpiryWarning() async {
    final value = await _ask(
      'Datovarsler',
      'Dager før utløpsdato',
      initial: '$_expiryWarningDays',
      number: true,
    );
    if (!mounted || value == null) return;
    await _write(() async {
      final result = await widget.api.post('/profile/expiry-warning', {
        'days': int.parse(value),
      });
      if (mounted) {
        setState(() => _expiryWarningDays = result['expiryWarningDays'] as int);
      }
    });
  }

  Future<void> _newList() async {
    final name = await _ask('Opprett delt liste', 'Listenavn');
    if (!mounted || name == null) return;
    await _write(() async {
      final result = await widget.api.post('$_storePath/lists', {'name': name});
      await _refresh();
      if (mounted && _pantry.lists.any((list) => list['id'] == result['id'])) {
        setState(() => _listId = result['id'] as int);
      }
    });
  }

  Future<void> _addItem() async {
    final listId = _listId;
    final item = await showDialog<Json>(
      context: context,
      builder: (_) => const _AddItemDialog(),
    );
    if (!mounted || item == null || listId == null) return;
    await _write(() async {
      await widget.api.post('$_storePath/items', {...item, 'listId': listId});
      await _refresh();
    });
  }

  Future<void> _updateItem(int id, Json change) => _write(() async {
    await widget.api.post('$_storePath/items/$id', change);
    await _refresh();
  });

  Future<void> _setRestockDismissed(
    int productId,
    int quantity,
    bool dismissed,
  ) => _write(() async {
    try {
      await widget.api.post('$_storePath/restock', {
        'id': productId,
        'quantity': quantity,
        'dismissed': dismissed,
      });
    } finally {
      await _refresh();
    }
    if (mounted) {
      _notify(
        dismissed
            ? 'Fjernet fra handlelisten.'
            : 'Lagt tilbake på handlelisten.',
      );
    }
  });

  Widget _errorNotice() => Card(
    color: Theme.of(context).colorScheme.errorContainer,
    child: ListTile(
      title: Text(_error!),
      trailing: IconButton(
        onPressed: _store == null ? () => _loadStores() : _refresh,
        icon: const Icon(Icons.refresh),
        tooltip: 'Prøv igjen',
      ),
    ),
  );

  Widget _inventory() {
    final stocks = _pantry.products.where((p) => p['quantity'] != 0).length;
    final visibleProducts = _pantry.products
        .where((p) => p['quantity'] != 0 || (p['minimum'] as int) > 0)
        .toList();
    final query = _productSearch.text.trim().toLowerCase();
    final now = DateTime.now();
    final today = DateTime.utc(now.year, now.month, now.day);
    final batchesByProduct = <int, List<Json>>{};
    for (final batch in _pantry.batches) {
      batchesByProduct
          .putIfAbsent(batch['productId'] as int, () => [])
          .add(batch);
    }
    final urgent = <Widget>[];
    final other = <Widget>[];
    final outOfStock = <Widget>[];
    for (final product in visibleProducts) {
      final name = (product['name'] as String).toLowerCase();
      final barcode = (product['barcode'] as String? ?? '').toLowerCase();
      final matches = _exactBarcode != null
          ? product['barcode'] == _exactBarcode
          : name.startsWith(query) || _matchesBarcode(barcode, query);
      if (!matches) {
        continue;
      }
      final batches = batchesByProduct[product['id']] ?? const <Json>[];
      final trackedDates = batches
          .where((batch) => batch['ignoreExpiry'] != 1)
          .map((batch) => batch['expiresOn'] as String?)
          .nonNulls;
      final firstDate = trackedDates.firstOrNull;
      final warning = _expiryWarning(firstDate, today, _expiryWarningDays);
      final nextDate = warning == _ExpiryWarning.expired
          ? trackedDates.where((date) {
              final status = _expiryWarning(date, today, _expiryWarningDays);
              return status != null && status != warning;
            }).firstOrNull
          : null;
      final card = _productCard(
        product,
        batches,
        today,
        firstDate,
        warning,
        nextDate,
      );
      if (product['quantity'] == 0) {
        outOfStock.add(card);
      } else if (warning != null) {
        urgent.add(card);
      } else {
        other.add(card);
      }
    }
    return _content([
      Card(
        color: _pine,
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: DefaultTextStyle(
            style: const TextStyle(color: Colors.white),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.inventory_2_outlined,
                  color: Color(0xFFCBE5CB),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _store!['name'] as String,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _writing ? null : _chooseStore,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.expand_more),
                      label: const Text('Boder'),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  stocks == 1
                      ? '1 varetype på lager'
                      : '$stocks varetyper på lager',
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: () => _scan(ScanMode.add),
              icon: const Icon(Icons.add),
              label: const Text('Legg inn'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _scan(ScanMode.take),
              icon: const Icon(Icons.remove),
              label: const Text('Ta ut'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 18),
      Text('Varer', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      TextField(
        key: const ValueKey('product-search'),
        controller: _productSearch,
        focusNode: _searchFocus,
        textInputAction: TextInputAction.search,
        onChanged: _onSearchChanged,
        onSubmitted: (value) {
          final barcode = normalizeBarcode(value);
          if (_looksLikeBarcode(barcode)) _searchBarcode(barcode);
        },
        decoration: InputDecoration(
          labelText: 'Varenavn eller strekkode',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_productSearch.text.isNotEmpty)
                IconButton(
                  onPressed: () => setState(_clearProductSearch),
                  tooltip: 'Tøm søk',
                  icon: const Icon(Icons.clear),
                ),
              IconButton(
                onPressed: _scanForSearch,
                tooltip: 'Søk med kamera',
                icon: const Icon(Icons.camera_alt_outlined),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      if (visibleProducts.isEmpty)
        const Card(
          child: ListTile(
            title: Text('Boden er tom'),
            subtitle: Text('Velg «Legg inn» for å fylle på boden.'),
          ),
        )
      else if (urgent.isEmpty && other.isEmpty && outOfStock.isEmpty)
        const ListTile(title: Text('Ingen varer matcher søket.')),
      ...urgent,
      ...other,
      if (outOfStock.isNotEmpty) ...[
        const SizedBox(height: 16),
        Text('Utsolgt', style: Theme.of(context).textTheme.titleMedium),
        ...outOfStock,
      ],
    ]);
  }

  bool _matchesBarcode(String barcode, String query) {
    if (barcode.startsWith('#manual:')) return false;
    if (barcode.startsWith(query)) return true;
    // Also match the UPC-A form of a stored zero-prefixed GTIN.
    return RegExp(r'^0\d{12}$').hasMatch(barcode) &&
        barcode.substring(1).startsWith(query);
  }

  Color _expiryColor(_ExpiryWarning? warning) => switch (warning) {
    _ExpiryWarning.expired => Theme.of(context).colorScheme.error,
    _ExpiryWarning.today || _ExpiryWarning.soon => const Color(0xFFAB5000),
    null => const Color(0xFF23703D),
  };

  Future<void> _addProductImage(int productId) => _write(() async {
    final path = _storePath;
    final bytes = await pickProductImage(context);
    if (!mounted || bytes == null) return;
    await widget.api.post('$path/product-images/upload', {
      'productId': productId,
      'data': base64Encode(bytes),
    });
    if (mounted) {
      await _refresh();
      _notify('Varebildet er lagret privat og sendt til kontroll.');
    }
  });

  Widget _dateLabel(String date, _ExpiryWarning? warning) => Text(
    warning == null
        ? displayDate(date)
        : '${warning.label} · ${displayDate(date)}',
    style: TextStyle(color: _expiryColor(warning), fontWeight: FontWeight.w600),
  );

  Widget _productCard(
    Json product,
    List<Json> batches,
    DateTime today,
    String? firstDate,
    _ExpiryWarning? warning,
    String? nextDate,
  ) {
    final productId = product['id'] as int;
    final imageId = product['imageId'] as int?;
    final privateImageId = product['pendingImageId'] as int?;
    final pending = product['imagePending'] == true;
    final code = product['barcode'] as String? ?? '';
    final findCatalogImage =
        !pending &&
        imageId == null &&
        RegExp(r'^(?:\d{8}|\d{13,14})$').hasMatch(code);
    final quantity = product['quantity'] as int;
    final minimum = product['minimum'] as int;
    final low = quantity < minimum;
    final restockDismissed = low && product['restockDismissed'] == 1;
    return Card(
      key: ValueKey(product['id']),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        key: PageStorageKey('product-${product['id']}'),
        shape: const Border(),
        leading: ProductThumbnail(
          api: widget.api,
          imageId: imageId ?? privateImageId,
          showSource: true,
          cacheUpload: product['imageOrigin'] == 'upload',
          productId: productId,
          catalogPath: findCatalogImage
              ? '$_storePath/product-images/catalog'
              : null,
          placeholder: warning != null
              ? Icon(Icons.warning_amber_rounded, color: _expiryColor(warning))
              : Icon(
                  low
                      ? Icons.shopping_cart_outlined
                      : Icons.inventory_2_outlined,
                  color: _pine,
                ),
        ),
        title: Text(product['name'] as String),
        subtitle: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              low
                  ? '$quantity stk · under minimum ($minimum)'
                  : '$quantity stk',
            ),
            if (restockDismissed)
              const Text('Fjernet fra handlelisten')
            else if (quantity == 0 && low)
              Text(
                product['restockChecked'] == 1
                    ? 'Krysset av i handlelisten'
                    : 'Automatisk på handlelisten',
              ),
            if (firstDate != null) _dateLabel(firstDate, warning),
            if (nextDate != null)
              _dateLabel(
                nextDate,
                _expiryWarning(nextDate, today, _expiryWarningDays),
              ),
          ],
        ),
        children: [
          if (imageId == null) ...[
            if (pending)
              ListTile(
                leading: const Icon(Icons.hourglass_empty),
                title: Text(
                  product['imageAiState'] == 'queued'
                      ? 'Varebildet ligger i kø til AI-kontroll'
                      : 'Varebildet venter på godkjenning',
                ),
              )
            else ...[
              if (product['imageAiState'] == 'block')
                const ListTile(
                  leading: Icon(Icons.info_outline),
                  title: Text(
                    'Forrige bilde ble avvist. Du kan sende et nytt.',
                  ),
                ),
              ListTile(
                leading: const Icon(Icons.add_a_photo_outlined),
                title: const Text('Legg til varebilde'),
                onTap: _writing ? null : () => _addProductImage(productId),
              ),
            ],
          ],
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 16, 4),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Wrap(
                spacing: 8,
                children: [
                  if (quantity > 0)
                    OutlinedButton.icon(
                      icon: const Icon(Icons.remove, size: 18),
                      label: const Text('Ta ut én'),
                      onPressed: _writing
                          ? null
                          : () => _write(() async {
                              final message = await _moveStock(_storePath, {
                                'productId': product['id'],
                              }, taking: true);
                              if (mounted) _notify(message);
                            }),
                    ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                    ),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Slett vare'),
                    onPressed: _writing ? null : () => _deleteProduct(product),
                  ),
                ],
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Endre vare'),
            onTap: _writing ? null : () => _editProduct(product, batches),
          ),
          for (final batch in batches) _batchTile(batch, today),
          if (restockDismissed)
            ListTile(
              leading: const Icon(Icons.add_shopping_cart_outlined),
              title: const Text('Legg tilbake på handlelisten'),
              onTap: _writing
                  ? null
                  : () => _setRestockDismissed(
                      productId,
                      minimum - quantity,
                      false,
                    ),
            ),
        ],
      ),
    );
  }

  Widget _batchTile(Json batch, DateTime today) {
    final date = batch['expiresOn'] as String?;
    final ignored = batch['ignoreExpiry'] == 1;
    final warning = ignored
        ? null
        : _expiryWarning(date, today, _expiryWarningDays);
    final title = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: displayDate(date),
            style: date == null || ignored
                ? null
                : TextStyle(color: _expiryColor(warning)),
          ),
          TextSpan(text: ' · ${batch['quantity']} stk'),
        ],
      ),
    );
    if (date == null && !ignored) {
      return ListTile(
        dense: true,
        leading: const Icon(Icons.event_outlined),
        title: title,
      );
    }
    return CheckboxListTile(
      key: ValueKey('expiry-${batch['id']}'),
      dense: true,
      title: title,
      subtitle: Text(
        warning == null ? 'Ignorer dato' : '${warning.label} · Ignorer dato',
      ),
      value: ignored,
      onChanged: _writing
          ? null
          : (value) => _write(() async {
              await widget.api.post('$_storePath/stock/ignore-expiry', {
                'batchId': batch['id'],
                'ignoreExpiry': value!,
              });
              await _refresh();
            }),
    );
  }

  Widget _shopping() {
    final active = _pantry.lists
        .where((list) => list['id'] == _listId)
        .firstOrNull;
    final automatic = active?['automatic'] == 1;
    final items = _pantry.items
        .where((item) => item['listId'] == _listId)
        .toList();
    return _content([
      Row(
        children: [
          Expanded(
            child: Text(
              'Lister',
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
          OutlinedButton.icon(
            onPressed: _writing ? null : _newList,
            icon: const Icon(Icons.add),
            label: const Text('Ny liste'),
          ),
        ],
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final list in _pantry.lists)
            ChoiceChip(
              label: Text(list['name'] as String),
              selected: list['id'] == _listId,
              onSelected: (_) => setState(() => _listId = list['id'] as int),
            ),
        ],
      ),
      const SizedBox(height: 12),
      if (active != null)
        Wrap(
          spacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _writing
                  ? null
                  : () => _scan(
                      ScanMode.add,
                      shoppingListId: active['id'] as int,
                    ),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Skann til bod'),
            ),
            FilledButton.tonalIcon(
              onPressed: _writing ? null : _addItem,
              icon: const Icon(Icons.add),
              label: const Text('Legg til på listen'),
            ),
            TextButton.icon(
              onPressed: _writing ? null : _chooseStore,
              icon: const Icon(Icons.expand_more),
              label: Text(_store!['name'] as String),
            ),
          ],
        ),
      if (automatic && _pantry.lowStock.isNotEmpty) ...[
        Text('Under minimum', style: Theme.of(context).textTheme.titleMedium),
        for (final item in _pantry.lowStock)
          Card(
            color: const Color(0xFFE6F1E6),
            child: Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(
                      item['name'] as String,
                      style: TextStyle(
                        decoration: item['checked'] == 1
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    subtitle: Text('${item['quantity']} stk til påfyll'),
                    value: item['checked'] == 1,
                    onChanged: _writing
                        ? null
                        : (checked) => _write(() async {
                            try {
                              await widget.api.post('$_storePath/restock', {
                                'id': item['productId'],
                                'quantity': item['quantity'],
                                'checked': checked,
                              });
                            } finally {
                              await _refresh();
                            }
                          }),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: 'Fjern ${item['name']} fra handlelisten',
                  onPressed: _writing
                      ? null
                      : () => _setRestockDismissed(
                          item['productId'] as int,
                          item['quantity'] as int,
                          true,
                        ),
                ),
                const SizedBox(width: 6),
              ],
            ),
          ),
        const SizedBox(height: 12),
      ],
      if (items.isEmpty && (!automatic || _pantry.lowStock.isEmpty))
        const Card(child: ListTile(title: Text('Listen er tom'))),
      for (final item in items)
        Card(
          child: Row(
            children: [
              Expanded(
                child: CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    item['name'] as String,
                    style: TextStyle(
                      decoration: item['checked'] == 1
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                  ),
                  subtitle: Text('${item['quantity']} stk'),
                  value: item['checked'] == 1,
                  onChanged: _writing
                      ? null
                      : (checked) => _updateItem(item['id'] as int, {
                          'checked': checked,
                        }),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Fjern ${item['name']} fra handlelisten',
                onPressed: _writing
                    ? null
                    : () => _updateItem(item['id'] as int, {'remove': true}),
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
    ]);
  }

  Widget _content(List<Widget> children) => RefreshIndicator(
    onRefresh: _store == null ? _loadStores : _refresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
      children: [
        if (_error != null) _errorNotice(),
        if (widget.invitationCode case final String code)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Du har en invitasjon til en bod'),
                  Wrap(
                    spacing: 8,
                    children: [
                      FilledButton(
                        onPressed: _writing
                            ? null
                            : () => _write(() async {
                                final result = await widget.api.post(
                                  '/join/email',
                                  {'token': code},
                                );
                                if (!mounted) return;
                                widget.onInvitationDone?.call(code);
                                await _loadStores(result['id'] as int);
                                if (mounted) setState(() => _tab = 0);
                              }),
                        child: const Text('Bli med i boden'),
                      ),
                      TextButton(
                        onPressed: _writing
                            ? null
                            : () => widget.onInvitationDone?.call(code),
                        child: const Text('Avvis'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ...children,
      ],
    ),
  );

  Future<void> _openHousehold(Json store) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (pageContext) => HouseholdPage(
          api: widget.api,
          store: store,
          onInvite: () => _invite(store['id'] as int, pageContext),
        ),
      ),
    );
    if (mounted && changed == true) await _loadStores();
  }

  Future<void> _openProfile() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ProfilePage(
        api: widget.api,
        onDeleted: () => widget.onLogout(revoke: false),
        onHousehold: _openHousehold,
      ),
    ),
  );

  Widget _account() => _content([
    Text('Husstand', style: Theme.of(context).textTheme.headlineMedium),
    const SizedBox(height: 10),
    if (_email.isNotEmpty)
      ListTile(
        leading: const Icon(Icons.person_outline),
        title: const Text('Profil'),
        subtitle: Text(_email),
        trailing: const Icon(Icons.chevron_right),
        onTap: _openProfile,
      ),
    if (_email.isNotEmpty)
      ExpansionTile(
        leading: const Icon(Icons.tune),
        title: const Text('Innstillinger'),
        children: [
          ListTile(
            title: const Text('Datovarsler'),
            subtitle: Text(
              _expiryWarningDays == 0
                  ? 'På utløpsdagen'
                  : '$_expiryWarningDays dager før utløpsdato',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _writing ? null : _editExpiryWarning,
          ),
          SwitchListTile(
            title: const Text('Ekstern strekkodeskanner'),
            subtitle: const Text('Lytt automatisk på denne enheten'),
            value: _externalScanner,
            onChanged: _writing || !_scannerPreferenceReady
                ? null
                : _changeScannerPreference,
          ),
        ],
      ),
    if (_appAdmin || _imageAdmin)
      ListTile(
        leading: Icon(
          _appAdmin ? Icons.admin_panel_settings_outlined : Icons.flag_outlined,
        ),
        title: Text(_appAdmin ? 'Administrasjon' : 'Bildemoderering'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => _appAdmin
                  ? AdminPage(api: widget.api)
                  : ImageModerationPage(api: widget.api),
            ),
          );
          if (mounted) await _refresh();
        },
      ),
    for (final store in _stores)
      Card(
        child: ListTile(
          leading: Icon(
            store['id'] == _store?['id']
                ? Icons.check_circle
                : Icons.kitchen_outlined,
            color: _pine,
          ),
          title: Text(store['name'] as String),
          subtitle: Text(store['owner'] == 1 ? 'Eier' : 'Medlem'),
          onTap: _writing ? null : () => _loadStores(store['id'] as int),
          trailing: IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Innstillinger for ${store['name']}',
            onPressed: _writing ? null : () => _openHousehold(store),
          ),
        ),
      ),
    const SizedBox(height: 12),
    FilledButton.tonalIcon(
      onPressed: _writing ? null : () => _createOrJoin(join: false),
      icon: const Icon(Icons.add),
      label: const Text('Opprett bod'),
    ),
    OutlinedButton.icon(
      onPressed: _writing ? null : () => _createOrJoin(join: true),
      icon: const Icon(Icons.group_add_outlined),
      label: const Text('Bli med i en bod'),
    ),
    TextButton(
      onPressed: _writing ? null : () => _write(() => widget.onLogout()),
      child: const Text('Logg ut'),
    ),
  ]);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Tooltip(
        message: 'Gå til hovedsiden',
        child: TextButton(
          onPressed: () => setState(() => _tab = 0),
          style: TextButton.styleFrom(
            foregroundColor: _pine,
            padding: const EdgeInsets.symmetric(horizontal: 6),
          ),
          child: Text(
            'Matbod',
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
        ),
      ),
      actions: [
        if (_appAdmin)
          IconButton(
            tooltip: 'Administrasjon',
            icon: const Icon(Icons.admin_panel_settings_outlined),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => AdminPage(api: widget.api)),
            ),
          ),
        if (_store != null)
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'Oppdater',
          ),
      ],
    ),
    body: SafeArea(
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _store == null
          ? _account()
          : switch (_tab) {
              0 => _inventory(),
              1 => _shopping(),
              _ => _account(),
            },
    ),
    bottomNavigationBar: _store == null
        ? null
        : NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (tab) => setState(() => _tab = tab),
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.kitchen_outlined),
                label: 'Bod',
              ),
              NavigationDestination(
                icon: Icon(Icons.shopping_basket_outlined),
                label: 'Lister',
              ),
              NavigationDestination(
                icon: Icon(Icons.group_outlined),
                label: 'Husstand',
              ),
            ],
          ),
  );
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.label,
    required this.initial,
    required this.number,
  });
  final String title;
  final String label;
  final String initial;
  final bool number;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _input = TextEditingController(text: widget.initial);
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _save() {
    final value = _input.text.trim();
    final number = int.tryParse(value);
    if (value.isEmpty ||
        (widget.number && (number == null || number < 0 || number > 9999))) {
      setState(
        () => _error = widget.number ? 'Oppgi 0–9999.' : 'Fyll inn feltet.',
      );
      return;
    }
    Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      autofocus: true,
      controller: _input,
      keyboardType: widget.number ? TextInputType.number : TextInputType.text,
      inputFormatters: widget.number
          ? [FilteringTextInputFormatter.digitsOnly]
          : null,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _save(),
      decoration: InputDecoration(labelText: widget.label, errorText: _error),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Avbryt'),
      ),
      FilledButton(onPressed: _save, child: const Text('Lagre')),
    ],
  );
}

class _AddBatchDialog extends StatefulWidget {
  const _AddBatchDialog({
    this.barcode,
    this.product,
    this.suggestedName,
    this.onSave,
    this.shoppingItems = const [],
  });
  final String? barcode;
  final Json? product;
  final String? suggestedName;
  final Future<String> Function(Json details)? onSave;
  final List<Json> shoppingItems;

  @override
  State<_AddBatchDialog> createState() => _AddBatchDialogState();
}

class _AddBatchDialogState extends State<_AddBatchDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.suggestedName);
  final _barcode = TextEditingController();
  final _quantity = TextEditingController(text: '1');
  final _minimum = TextEditingController(text: '0');
  DateTime? _date;
  bool _ignoreExpiry = false;
  bool _saving = false;
  String? _error;
  String? _operationKey;
  late int? _shoppingItemId = _initialShoppingItem();

  int? _initialShoppingItem() {
    final name = widget.product?['name'] as String? ?? widget.suggestedName;
    if (name == null) return null;
    final matches = _matchingListItems(widget.shoppingItems, name);
    return matches.length == 1 ? matches.single['id'] as int : null;
  }

  bool get _manual => widget.onSave != null;

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final barcode = normalizeBarcode(_barcode.text);
    final details = <String, dynamic>{
      if (_manual && barcode.isNotEmpty) 'barcode': barcode,
      'quantity': int.parse(_quantity.text),
      'expiresOn': _date?.toIso8601String().split('T').first,
      'ignoreExpiry': _ignoreExpiry,
      if (_shoppingItemId != null)
        'shoppingItem': widget.shoppingItems.firstWhere(
          (item) => item['id'] == _shoppingItemId,
        ),
      if (widget.product == null) ...{
        'name': _name.text.trim(),
        'minimum': int.parse(_minimum.text),
      },
    };
    final save = widget.onSave;
    if (save == null) {
      Navigator.pop(context, details);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final message = await save({
        ...details,
        'operationKey': _operationKey ??= newOperationKey(),
      });
      if (mounted) Navigator.pop(context, message);
    } on ApiError catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _saving = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Kunne ikke lagre varen. Prøv igjen.';
        _saving = false;
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _barcode.dispose();
    _quantity.dispose();
    _minimum.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final result = await showDatePicker(
      context: context,
      initialDate: _date ?? DateTime.now(),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialEntryMode: _manual
          ? DatePickerEntryMode.input
          : DatePickerEntryMode.calendar,
    );
    if (mounted && result != null) {
      _setExpiryDate(result);
    }
  }

  void _setExpiryDate(DateTime? date) {
    setState(() {
      _operationKey = null;
      _date = date;
    });
  }

  void _setExpiryOffset(int months) {
    final today = DateTime.now();
    final target = DateUtils.addMonthsToMonthDate(today, months);
    final lastDay = DateUtils.getDaysInMonth(target.year, target.month);
    _setExpiryDate(
      DateTime(target.year, target.month, today.day.clamp(1, lastDay)),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(widget.product?['name'] as String? ?? 'Registrer ny vare'),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          onChanged: () => _operationKey = null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_manual)
                TextFormField(
                  controller: _barcode,
                  enabled: !_saving,
                  decoration: const InputDecoration(
                    labelText: 'Strekkode (valgfritt)',
                  ),
                  validator: (value) {
                    final code = value?.trim() ?? '';
                    if (code.isEmpty ||
                        RegExp(r'^[0-9A-Za-z._-]{1,64}$').hasMatch(code)) {
                      return null;
                    }
                    return 'Sjekk strekkoden.';
                  },
                )
              else
                Text('Strekkode ${widget.barcode}'),
              const SizedBox(height: 12),
              if (widget.product == null) ...[
                _nameField(_name, autofocus: _manual, enabled: !_saving),
                if (widget.suggestedName != null)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('Navneforslag fra Open Food Facts'),
                  ),

                const SizedBox(height: 12),
              ],
              _numberField(_quantity, 'Antall', minimum: 1, enabled: !_saving),
              const SizedBox(height: 12),
              if (widget.shoppingItems.isNotEmpty) ...[
                DropdownButtonFormField<int>(
                  initialValue: _shoppingItemId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Vare på handlelisten',
                  ),
                  hint: const Text('Ingen oppføring'),
                  items: [
                    const DropdownMenuItem<int>(child: Text('Ingen oppføring')),
                    for (final item in widget.shoppingItems)
                      DropdownMenuItem<int>(
                        value: item['id'] as int,
                        child: Text(
                          '${item['name']} · ${item['quantity']} stk',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: _saving
                      ? null
                      : (value) => setState(() {
                          _shoppingItemId = value;
                          _operationKey = null;
                          if (value != null && _name.text.trim().isEmpty) {
                            _name.text =
                                widget.shoppingItems.firstWhere(
                                      (item) => item['id'] == value,
                                    )['name']
                                    as String;
                          }
                        }),
                ),
                const SizedBox(height: 12),
              ],
              if (widget.product == null) ...[
                _numberField(
                  _minimum,
                  'Minimum på lager',
                  minimum: 0,
                  enabled: !_saving,
                ),
                const SizedBox(height: 12),
              ],
              OutlinedButton.icon(
                onPressed: _saving ? null : _pickDate,
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _date == null
                      ? 'Velg utløpsdato'
                      : displayDate(_date!.toIso8601String().split('T').first),
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: _saving ? null : () => _setExpiryOffset(6),
                    child: const Text('+6 måneder'),
                  ),
                  OutlinedButton(
                    onPressed: _saving ? null : () => _setExpiryOffset(12),
                    child: const Text('+1 år'),
                  ),
                ],
              ),
              if (_date != null)
                TextButton(
                  onPressed: _saving ? null : () => _setExpiryDate(null),
                  child: const Text('Fjern dato'),
                )
              else
                const Text('Dato er valgfri.'),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ignorer dato'),
                subtitle: const Text('Skjul datovarsler for dette partiet.'),
                value: _ignoreExpiry,
                onChanged: _saving
                    ? null
                    : (value) => setState(() {
                        _operationKey = null;
                        _ignoreExpiry = value!;
                      }),
              ),
              if (_error case final String error)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Avbryt'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Lagrer …' : 'Legg inn'),
        ),
      ],
    ),
  );
}

class _AddItemDialog extends StatefulWidget {
  const _AddItemDialog();

  @override
  State<_AddItemDialog> createState() => _AddItemDialogState();
}

class _AddItemDialogState extends State<_AddItemDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _quantity = TextEditingController(text: '1');

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Legg til på listen'),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _nameField(_name, autofocus: true),
          const SizedBox(height: 12),
          _numberField(_quantity, 'Antall', minimum: 1),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Avbryt'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, <String, dynamic>{
              'name': _name.text.trim(),
              'quantity': int.parse(_quantity.text),
            });
          }
        },
        child: const Text('Legg til'),
      ),
    ],
  );
}

Widget _nameField(
  TextEditingController controller, {
  bool autofocus = false,
  bool enabled = true,
}) => TextFormField(
  controller: controller,
  autofocus: autofocus,
  enabled: enabled,
  decoration: const InputDecoration(labelText: 'Varenavn'),
  validator: (value) {
    final name = value?.trim() ?? '';
    return name.isEmpty || name.length > 100
        ? 'Oppgi et navn på 1–100 tegn.'
        : null;
  },
);

Widget _numberField(
  TextEditingController controller,
  String label, {
  required int minimum,
  bool enabled = true,
}) => TextFormField(
  controller: controller,
  enabled: enabled,
  keyboardType: TextInputType.number,
  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
  decoration: InputDecoration(labelText: label),
  validator: (value) {
    final number = int.tryParse(value ?? '');
    return number == null || number < minimum || number > 9999
        ? 'Oppgi $minimum–9999.'
        : null;
  },
);
