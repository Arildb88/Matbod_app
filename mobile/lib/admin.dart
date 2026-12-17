import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'product_images.dart';

class AdminPage extends StatefulWidget {
  const AdminPage({super.key, required this.api});
  final MatbodApi api;

  @override
  State<AdminPage> createState() => _AdminPageState();
}

enum _UserAction {
  reset('reset-password', 'Nullstill passord'),
  signOut('sign-out', 'Logg ut fra alle enheter'),
  suspend('suspend', 'Sperr konto'),
  restore('restore', 'Opphev sperring');

  const _UserAction(this.value, this.label);
  final String value;
  final String label;
}

class _AdminPageState extends State<AdminPage> {
  static const _path = '/admin/users';
  List<Json> _users = const [];
  String _query = '';
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final result = await widget.api.get(_path);
      if (!mounted) return;
      setState(() {
        _users = rows(result, 'users');
        _error = null;
        _busy = false;
      });
    } catch (error) {
      _showError(error);
    }
  }

  void _showError(Object error) {
    if (!mounted) return;
    setState(() {
      _error = error is ApiError
          ? error.message
          : 'Kunne ikke fullføre handlingen.';
      _busy = false;
    });
  }

  Future<void> _manage(Json user, _UserAction action) async {
    final email = user['email'] as String;
    final explanation = switch (action) {
      _UserAction.reset => 'Det gamle passordet slutter å virke, og alle økter avsluttes. Du får en engangskode som brukeren kan bruke til å velge nytt passord.',
      _UserAction.signOut =>
        'Alle aktive økter avsluttes. Brukeren kan logge inn igjen.',
      _UserAction.suspend => 'Alle aktive økter avsluttes, og brukeren kan først logge inn igjen når sperringen er opphevet.',
      _UserAction.restore => 'Brukeren får tilgang til å logge inn igjen.',
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(action.label),
        content: Text('$email\n\n$explanation'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Avbryt'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action.label),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    setState(() => _busy = true);
    try {
      final result = await widget.api.post(_path, {
        'userId': user['id'],
        'action': action.value,
      });
      if (!mounted) return;
      if (result['code'] case final String code) {
        await _showCode(email, code);
      }
      await _load();
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _showCode(String email, String code) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Tilbakestillingskode'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Gi koden til $email. Den kan brukes én gang innen én time.'),
          const SizedBox(height: 12),
          SelectableText(code),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (context.mounted) Navigator.pop(context);
          },
          child: const Text('Kopier og lukk'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Lukk'),
        ),
      ],
    ),
  );

  Widget _userTile(Json user) {
    final blocked = user['suspended'] == 1;
    final administrator = user['administrator'] == 1;
    final status = blocked
        ? 'Sperret'
        : administrator
        ? 'Administrator'
        : 'Aktiv';
    return Card(
      child: ListTile(
        title: Text(user['email'] as String),
        subtitle: Text(
          '$status · ${user['sessions']} aktive økter · ${user['stores']} boder'
          '${user['passwordResetPending'] == 1 ? '\nPassordresetting pågår' : ''}',
        ),
        trailing: administrator
            ? null
            : PopupMenuButton<_UserAction>(
                tooltip: 'Brukerhandlinger',
                enabled: !_busy,
                onSelected: (action) => _manage(user, action),
                itemBuilder: (_) => [
                  for (final action in [
                    if (!blocked) ...[
                      if (user['hasPassword'] == 1) _UserAction.reset,
                      _UserAction.signOut,
                      _UserAction.suspend,
                    ] else
                      _UserAction.restore,
                  ])
                    PopupMenuItem(value: action, child: Text(action.label)),
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final blocked = _users.where((user) => user['suspended'] == 1).length;
    final results = _users.where(
      (user) => (user['email'] as String).toLowerCase().contains(_query),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Administrasjon'),
        actions: [
          IconButton(
            onPressed: _busy
                ? null
                : () {
                    setState(() => _busy = true);
                    unawaited(_load());
                  },
            icon: const Icon(Icons.refresh),
            tooltip: 'Oppdater brukere',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_busy) const LinearProgressIndicator(),
          if (_error case final String error)
            ListTile(
              leading: const Icon(Icons.error_outline),
              title: Text(error),
            ),
          ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: const Text('Bildemoderering'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => ImageModerationPage(api: widget.api),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text('Brukere', style: Theme.of(context).textTheme.titleLarge),
          Text('${_users.length - blocked} aktive kontoer · $blocked sperret'),
          const SizedBox(height: 12),
          TextField(
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
            decoration: const InputDecoration(
              labelText: 'Søk etter e-post',
              prefixIcon: Icon(Icons.search),
            ),
          ),
          const SizedBox(height: 12),
          if (!_busy && results.isEmpty) const Text('Ingen brukere funnet.'),
          for (final user in results) _userTile(user),
        ],
      ),
    );
  }
}

class PasswordRecoveryPage extends StatefulWidget {
  const PasswordRecoveryPage({
    super.key,
    required this.api,
    required this.email,
  });
  final MatbodApi api;
  final String email;

  @override
  State<PasswordRecoveryPage> createState() => _PasswordRecoveryPageState();
}

class _PasswordRecoveryPageState extends State<PasswordRecoveryPage> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _code = TextEditingController();
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.api.post('/auth/reset-password', {
        'email': _email.text.trim(),
        'code': _code.text.trim(),
        'newPassword': _password.text,
      });
      if (mounted) Navigator.pop(context, result['token'] as String);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error is ApiError
            ? error.message
            : 'Kunne ikke endre passordet.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Sett nytt passord')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            const Text(
              'Skriv inn engangskoden du fikk fra Matbod-administratoren.',
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _email,
              enabled: !_busy,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'E-post'),
              validator: (value) =>
                  value!.trim().isEmpty ? 'Oppgi e-post.' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _code,
              enabled: !_busy,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Tilbakestillingskode',
              ),
              validator: (value) =>
                  value!.trim().isEmpty ? 'Oppgi koden.' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              enabled: !_busy,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Nytt passord'),
              validator: (value) => value!.length < 8 || value.length > 200
                  ? 'Bruk et passord på 8–200 tegn.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _repeat,
              enabled: !_busy,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Gjenta passord'),
              validator: (value) =>
                  value != _password.text ? 'Passordene er ulike.' : null,
              onFieldSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            if (_error case final String error)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: const Text('Lagre passord'),
            ),
          ],
        ),
      ),
    ),
  );
}
