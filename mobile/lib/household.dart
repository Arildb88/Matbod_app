import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'api.dart';

class HouseholdPage extends StatefulWidget {
  const HouseholdPage({
    super.key,
    required this.api,
    required this.store,
    required this.onInvite,
  });

  final MatbodApi api;
  final Json store;
  final Future<void> Function() onInvite;

  @override
  State<HouseholdPage> createState() => _HouseholdPageState();
}

class _HouseholdPageState extends State<HouseholdPage> {
  List<Json>? _members;
  bool _busy = false;
  String? _error;

  String get _path => '/stores/${widget.store['id']}';
  bool get _owner => widget.store['owner'] == 1;

  @override
  void initState() {
    super.initState();
    if (_owner) unawaited(_run(_loadMembers));
  }

  Future<void> _loadMembers() async {
    final list = rows(await widget.api.get('$_path/members'), 'members');
    if (mounted) setState(() => _members = list);
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ApiError
              ? error.message
              : 'Handlingen kunne ikke fullføres.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirm(String title, String description, String label) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(description),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Avbryt'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(label),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _remove(Json member) async {
    if (!await _confirm(
          'Fjerne medlem?',
          '${member['email']} mister tilgang til boden og de delte listene.',
          'Fjern medlem',
        ) ||
        !mounted) {
      return;
    }
    await _run(() async {
      await widget.api.post('$_path/members/remove', {'userId': member['id']});
      await _loadMembers();
    });
  }

  Future<void> _leave() async {
    int? successor;
    final members =
        _members?.where((member) => member['owner'] != 1).toList() ?? [];
    if (members.isNotEmpty) {
      successor = await showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Velg ny eier før du forlater boden'),
          children: [
            for (final member in members)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, member['id'] as int),
                child: Text(member['email'] as String),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context),
              child: const Text('Avbryt'),
            ),
          ],
        ),
      );
      if (!mounted || successor == null) return;
    }
    if (!await _confirm(
          'Forlate ${widget.store['name']}?',
          _owner && members.isEmpty
              ? 'Du er eneste medlem. Boden og innholdet blir slettet.'
              : 'Du mister tilgang til boden og de delte listene.',
          'Forlat bod',
        ) ||
        !mounted) {
      return;
    }
    await _run(() async {
      await widget.api.post('$_path/leave', {
        'confirm': true,
        'successor': successor,
      });
      if (mounted) Navigator.pop(context, true);
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.store['name'] as String)),
    body: ListView(
      padding: const EdgeInsets.all(18),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) ListTile(title: Text(_error!)),
        if (_owner) ...[
          FilledButton.icon(
            onPressed: _busy ? null : () => _run(widget.onInvite),
            icon: const Icon(Icons.person_add_alt_1),
            label: const Text('Inviter medlem'),
          ),
          const SizedBox(height: 12),
          Text('Medlemmer', style: Theme.of(context).textTheme.titleLarge),
          if (_members == null && !_busy)
            OutlinedButton(
              onPressed: () => _run(_loadMembers),
              child: const Text('Oppdater medlemslisten'),
            ),
          for (final member in _members ?? const <Json>[])
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(member['email'] as String),
              subtitle: Text(member['owner'] == 1 ? 'Eier' : 'Medlem'),
              trailing: member['owner'] == 1
                  ? null
                  : IconButton(
                      onPressed: _busy ? null : () => _remove(member),
                      icon: const Icon(Icons.person_remove_outlined),
                      tooltip: 'Fjern medlem',
                    ),
            ),
          const Divider(),
        ],
        ListTile(
          leading: const Icon(Icons.exit_to_app),
          title: const Text('Forlat bod'),
          onTap: _busy || (_owner && _members == null) ? null : _leave,
        ),
      ],
    ),
  );
}
