import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'product_images.dart';

String providerName(String id) => id == 'google' ? 'Google' : 'Facebook';

Future<bool> openPublicPage(String address) async {
  final uri = Uri.tryParse(address);
  return uri != null &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      await launchUrl(uri, mode: LaunchMode.externalApplication);
}

Future<Json?> completeSocialLogin(
  MatbodApi api,
  Json flow,
  bool Function() isActive,
) async {
  if (!await openPublicPage(flow['url'] as String)) {
    throw const ApiError('Kunne ikke åpne nettleseren.');
  }
  final expires = DateTime.now().add(const Duration(minutes: 5));
  while (isActive() && DateTime.now().isBefore(expires)) {
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!isActive()) return null;
    final result = await api.post('/oauth/finish', {'ticket': flow['ticket']});
    if (result['pending'] != true) return isActive() ? result : null;
  }
  if (!isActive()) return null;
  throw const ApiError('Innloggingen har utløpt. Prøv igjen.');
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.api,
    required this.onDeleted,
    this.onHousehold,
  });

  final MatbodApi api;
  final Future<void> Function() onDeleted;
  final Future<void> Function(Json store)? onHousehold;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  Json? _profile;
  String? _notice;
  bool _busy = false;
  bool _loading = true;
  bool _social = false;
  int _operation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final data = await widget.api.get('/profile');
      if (mounted) setState(() => _profile = data);
    } on ApiError catch (error) {
      if (mounted) setState(() => _notice = error.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _perform(Future<void> Function(int operation) action) async {
    if (_busy || !mounted) return;
    final operation = ++_operation;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      await action(operation);
    } catch (error) {
      if (mounted && _operation == operation) {
        setState(
          () => _notice = error is ApiError
              ? error.message
              : 'Handlingen kunne ikke fullføres.',
        );
      }
    } finally {
      if (mounted && _operation == operation) {
        setState(() {
          _busy = false;
          _social = false;
        });
      }
    }
  }

  Future<void> _password() async {
    final values = await showDialog<Json>(
      context: context,
      builder: (_) => const _AccountDialog(
        title: 'Endre passord',
        label: 'Lagre passord',
        password: true,
        changePassword: true,
      ),
    );
    if (values == null) return;
    await _perform((_) async {
      await widget.api.post('/profile/password', values);
      if (mounted) {
        setState(
          () => _notice = 'Passordet er endret. Andre enheter er logget ut.',
        );
      }
    });
  }

  Future<void> _link(String provider, bool password) async {
    final values = password
        ? await showDialog<Json>(
            context: context,
            builder: (_) => _AccountDialog(
              title: 'Koble til ${providerName(provider)}',
              label: 'Fortsett',
              password: true,
            ),
          )
        : const <String, dynamic>{};
    if (values == null) return;
    await _perform((operation) async {
      final flow = await widget.api.post('/profile/link', {
        ...values,
        'provider': provider,
      });
      if (!mounted || operation != _operation) return;
      setState(() => _social = true);
      final result = await completeSocialLogin(
        widget.api,
        flow,
        () => mounted && operation == _operation,
      );
      if (result == null || !mounted) return;
      await _load();
      if (mounted) {
        setState(() => _notice = '${providerName(provider)} er koblet til.');
      }
    });
  }

  Future<void> _delete(bool password) async {
    final values = await showDialog<Json>(
      context: context,
      builder: (_) => _AccountDialog(
        title: 'Slett Matbod-konto',
        label: 'Slett konto',
        description:
            'Kontoen slettes permanent. Boder du eier alene slettes med varene og listene. '
            'Hvis en bod du eier har andre medlemmer, overtar den som ble med først av de gjenværende, og felles innhold beholdes.',
        password: password,
        destructive: true,
      ),
    );
    if (values == null) return;
    await _perform((_) async {
      await widget.api.post('/profile/delete', {...values, 'confirm': true});
      if (!mounted) return;
      Navigator.pop(context);
      await widget.onDeleted();
    });
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final hasPassword = profile?['hasPassword'] == true;
    final linked = (profile?['linked'] as List? ?? const []).cast<String>();
    final providers = (profile?['providers'] as List? ?? const [])
        .cast<String>();
    return PopScope(
      canPop: !_busy || _social,
      child: Scaffold(
        appBar: AppBar(title: const Text('Profil')),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            if (_loading || _busy) const LinearProgressIndicator(),
            if (_social)
              ListTile(
                title: const Text(
                  'Fullfør i nettleseren og gå tilbake til Matbod.',
                ),
                trailing: TextButton(
                  onPressed: () => setState(() {
                    _operation++;
                    _busy = false;
                    _social = false;
                  }),
                  child: const Text('Avbryt'),
                ),
              ),
            if (_notice != null) ListTile(title: Text(_notice!)),
            if (!_loading && profile == null)
              OutlinedButton(onPressed: _load, child: const Text('Prøv igjen')),
            if (profile != null) ...[
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(profile['email'] as String),
              ),
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Rapporter varebilde'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _busy
                    ? null
                    : () => Navigator.of(context).push<void>(
                        MaterialPageRoute(
                          builder: (_) => ReportProductImagePage(
                            api: widget.api,
                            stores: (profile['stores'] as List? ?? const [])
                                .cast<Json>(),
                          ),
                        ),
                      ),
              ),
              if (hasPassword)
                ListTile(
                  leading: const Icon(Icons.lock_outline),
                  title: const Text('Endre passord'),
                  enabled: !_busy,
                  onTap: _password,
                ),
              for (final provider in {
                ...linked,
                if (widget.api.supportsSocialLogin) ...providers,
              })
                ListTile(
                  leading: Icon(
                    provider == 'facebook' ? Icons.facebook : Icons.login,
                  ),
                  title: Text(
                    linked.contains(provider)
                        ? '${providerName(provider)} er tilkoblet'
                        : 'Koble til ${providerName(provider)}',
                  ),
                  onTap: _busy || linked.contains(provider)
                      ? null
                      : () => _link(provider, hasPassword),
                ),
              if (widget.onHousehold case final manage?)
                for (final store
                    in (profile['stores'] as List? ?? const []).cast<Json>())
                  ListTile(
                    leading: const Icon(Icons.group_outlined),
                    title: Text(store['name'] as String),
                    subtitle: Text(
                      store['owner'] == 1
                          ? 'Husstand · Eier'
                          : 'Husstand · Medlem',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _busy
                        ? null
                        : () async {
                            await manage(store);
                            if (mounted) await _load();
                          },
                  ),
              if (profile['privacyUrl'] case final String url)
                ListTile(
                  leading: const Icon(Icons.privacy_tip_outlined),
                  title: const Text('Personvern'),
                  onTap: _busy
                      ? null
                      : () => _perform((_) async {
                          if (!await openPublicPage(url)) {
                            throw const ApiError(
                              'Kunne ikke åpne personvernreglene.',
                            );
                          }
                        }),
                ),
              const Divider(),
              ListTile(
                iconColor: Theme.of(context).colorScheme.error,
                textColor: Theme.of(context).colorScheme.error,
                leading: const Icon(Icons.delete_outline),
                title: const Text('Slett konto'),
                enabled: !_busy,
                onTap: () => _delete(hasPassword),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AccountDialog extends StatefulWidget {
  const _AccountDialog({
    required this.title,
    required this.label,
    required this.password,
    this.changePassword = false,
    this.destructive = false,
    this.description,
  });

  final String title;
  final String label;
  final bool password;
  final bool changePassword;
  final bool destructive;
  final String? description;

  @override
  State<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<_AccountDialog> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _repeat = TextEditingController();

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Widget _field(
    TextEditingController controller,
    String label,
    String? Function(String?) validate,
  ) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextFormField(
        controller: controller,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        validator: validate,
        decoration: InputDecoration(labelText: label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.description case final String description)
              Text(description),
            if (widget.password)
              _field(
                _current,
                'Nåværende passord',
                (value) => (value?.length ?? 0) < 8
                    ? 'Oppgi nåværende passord.'
                    : null,
              ),
            if (widget.changePassword) ...[
              _field(_new, 'Nytt passord', (value) {
                final length = value?.length ?? 0;
                return length < 8 || length > 200 ? 'Bruk 8–200 tegn.' : null;
              }),
              _field(
                _repeat,
                'Gjenta nytt passord',
                (value) =>
                    value == _new.text ? null : 'Passordene må være like.',
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Avbryt'),
      ),
      FilledButton(
        style: widget.destructive
            ? FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              )
            : null,
        onPressed: () {
          if (!_form.currentState!.validate()) return;
          Navigator.pop(context, <String, dynamic>{
            if (widget.password) 'password': _current.text,
            if (widget.changePassword) 'newPassword': _new.text,
          });
        },
        child: Text(widget.label),
      ),
    ],
  );
}
