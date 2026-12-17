import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'thumbnail_cache.dart';

Future<Uint8List?> pickProductImage(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.camera_alt_outlined),
            title: const Text('Ta bilde'),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Velg bilde'),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;
  final file = await ImagePicker().pickImage(
    source: source,
    maxWidth: 512,
    maxHeight: 512,
    imageQuality: 72,
    requestFullMetadata: false,
  );
  if (file == null || !context.mounted) return null;
  if (await file.length() > 700000) {
    throw const ApiError('Velg et mindre bilde på maksimalt 700 kB.');
  }
  final bytes = await file.readAsBytes();
  if (!context.mounted) return null;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Send inn varebilde'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.memory(bytes, width: 144, height: 144, fit: BoxFit.contain),
          const SizedBox(height: 12),
          const Text(
            'Velg et bilde du selv har tatt av bare varen. Bildet deles med andre etter godkjenning.',
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Avbryt'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Send til godkjenning'),
        ),
      ],
    ),
  );
  return confirmed == true ? bytes : null;
}

class ProductThumbnail extends StatefulWidget {
  const ProductThumbnail({
    super.key,
    required this.api,
    required this.imageId,
    this.size = 44,
    this.placeholder = const Icon(Icons.image_outlined),
    this.catalogPath,
    this.productId,
    this.showSource = false,
    this.cacheUpload = false,
  });

  final MatbodApi api;
  final int? imageId;
  final double size;
  final Widget placeholder;
  final String? catalogPath;
  final int? productId;
  final bool showSource;
  final bool cacheUpload;

  @override
  State<ProductThumbnail> createState() => _ProductThumbnailState();
}

typedef _ImageContent = ({Uint8List? bytes, String? url});

class _ProductThumbnailState extends State<ProductThumbnail> {
  late Future<_ImageContent?> _image;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ProductThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.api != oldWidget.api ||
        widget.imageId != oldWidget.imageId ||
        widget.cacheUpload != oldWidget.cacheUpload ||
        widget.catalogPath != oldWidget.catalogPath) {
      _load();
    }
  }

  void _load() {
    final id = widget.imageId;
    _image = id == null ? Future.value() : _readImage(id);
    final path = widget.catalogPath;
    if (id == null && path != null) {
      unawaited(_findCatalogImage(path, widget.productId!));
    }
  }

  Future<_ImageContent> _readImage(int id) async {
    if (widget.api.token case final String session when widget.cacheUpload) {
      final bytes = await cachedThumbnail(
        widget.api.base.toString(),
        session,
        id,
        () => widget.api.productThumbnail(id),
      );
      return (bytes: bytes, url: null);
    }
    final image = await widget.api.get('/product-images/$id');
    final data = image['data'] as String?;
    return (
      bytes: data == null ? null : base64Decode(data),
      url: image['url'] as String?,
    );
  }

  Future<void> _findCatalogImage(String path, int productId) async {
    try {
      await widget.api.post(path, {'productId': productId});
    } on ApiError {
      // A catalog photo is optional, so the item stays usable offline.
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_ImageContent?>(
    key: ValueKey(widget.imageId),
    future: _image,
    builder: (context, snapshot) {
      final data = snapshot.data?.bytes;
      final url = snapshot.data?.url;
      final image = data != null
          ? Image.memory(
              data,
              width: widget.size,
              height: widget.size,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => widget.placeholder,
            )
          : url != null
          ? Image.network(
              url,
              width: widget.size,
              height: widget.size,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => widget.placeholder,
            )
          : widget.placeholder;
      final thumbnail = SizedBox.square(
        dimension: widget.size,
        child: ClipRRect(borderRadius: BorderRadius.circular(6), child: image),
      );
      if (!widget.showSource || url == null) return thumbnail;
      return Semantics(
        button: true,
        label: 'Bildekilde',
        child: Tooltip(
          message: 'Bildekilde',
          child: InkWell(
            borderRadius: BorderRadius.circular(6),
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Bildekilde'),
                content: const Text('Open Food Facts · CC BY-SA'),
                actions: [
                  TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse(url),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: const Text('Åpne originalbildet'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Lukk'),
                  ),
                ],
              ),
            ),
            child: thumbnail,
          ),
        ),
      );
    },
  );
}

typedef _ReportablePhoto = ({
  int storeId,
  String storeName,
  int productId,
  String name,
  int imageId,
  String? barcode,
  bool cacheUpload,
});

class ReportProductImagePage extends StatefulWidget {
  const ReportProductImagePage({
    super.key,
    required this.api,
    required this.stores,
  });

  final MatbodApi api;
  final List<Json> stores;

  @override
  State<ReportProductImagePage> createState() => _ReportProductImagePageState();
}

class _ReportProductImagePageState extends State<ReportProductImagePage> {
  late Future<List<_ReportablePhoto>> _photos = _loadPhotos();
  final _reportedImages = <int>{};
  var _query = '';
  var _sending = false;

  Future<List<_ReportablePhoto>> _loadPhotos() async {
    final byStore = await Future.wait(
      widget.stores.map((store) async {
        final storeId = store['id'] as int;
        try {
          final snapshot = await widget.api.get('/stores/$storeId/snapshot');
          return <_ReportablePhoto>[
            for (final product in rows(snapshot, 'products'))
              if (product['imageId'] case final int imageId)
                (
                  storeId: storeId,
                  storeName: store['name'] as String,
                  productId: product['id'] as int,
                  name: product['name'] as String,
                  imageId: imageId,
                  barcode: product['barcode'] as String?,
                  cacheUpload: product['imageOrigin'] == 'upload',
                ),
          ];
        } on ApiError catch (error) {
          if (error.status != 404) rethrow;
          // Store membership can change after the profile was opened.
          return <_ReportablePhoto>[];
        }
      }),
    );
    return byStore.expand((photos) => photos).toList()..sort((a, b) {
      final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return byName != 0 ? byName : a.storeName.compareTo(b.storeName);
    });
  }

  Future<void> _report(_ReportablePhoto photo) async {
    final barcode = photo.barcode;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Upassende eller feil bilde?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ProductThumbnail(
              api: widget.api,
              imageId: photo.imageId,
              cacheUpload: photo.cacheUpload,
              size: 128,
            ),
            const SizedBox(height: 8),
            Text(photo.name),
            Text(photo.storeName),
            if (barcode != null && !barcode.startsWith('#manual:'))
              Text('Strekkode $barcode'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Avbryt'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send rapport'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _sending) return;
    setState(() => _sending = true);
    try {
      final result = await widget.api.post(
        '/stores/${photo.storeId}/product-images/report',
        {'productId': photo.productId, 'imageId': photo.imageId},
      );
      if (!mounted) return;
      setState(() => _reportedImages.add(photo.imageId));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result['hidden'] == true
                ? 'Varebildet er skjult.'
                : 'Bildet er rapportert.',
          ),
        ),
      );
    } on ApiError catch (error) {
      if (!mounted) return;
      if (error.status == 404) setState(() => _photos = _loadPhotos());
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Rapporter varebilde')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
            decoration: const InputDecoration(
              labelText: 'Søk etter varenavn',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        if (_sending) const LinearProgressIndicator(),
        Expanded(
          child: FutureBuilder<List<_ReportablePhoto>>(
            future: _photos,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return ListTile(
                  title: Text(
                    snapshot.error is ApiError
                        ? (snapshot.error! as ApiError).message
                        : 'Kunne ikke hente varer.',
                  ),
                  trailing: TextButton(
                    onPressed: () => setState(() => _photos = _loadPhotos()),
                    child: const Text('Prøv igjen'),
                  ),
                );
              }
              final options = (snapshot.data ?? const <_ReportablePhoto>[])
                  .where((photo) => !_reportedImages.contains(photo.imageId))
                  .toList();
              if (options.isEmpty) {
                return const ListTile(
                  title: Text('Ingen varebilder å rapportere.'),
                );
              }
              final matches = options
                  .where((photo) => photo.name.toLowerCase().contains(_query))
                  .toList();
              if (matches.isEmpty) {
                return const ListTile(
                  title: Text('Ingen varer matcher søket.'),
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: matches.length,
                itemBuilder: (context, index) {
                  final photo = matches[index];
                  return ListTile(
                    title: Text(photo.name),
                    subtitle: Text(photo.storeName),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _sending ? null : () => _report(photo),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

class ImageModerationPage extends StatefulWidget {
  const ImageModerationPage({super.key, required this.api});
  final MatbodApi api;

  @override
  State<ImageModerationPage> createState() => _ImageModerationPageState();
}

class _ImageModerationPageState extends State<ImageModerationPage> {
  static const _path = '/admin/product-images';
  List<Json> _images = const [];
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
      if (mounted) {
        setState(() {
          _images = rows(result, 'images');
          _error = null;
          _busy = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is ApiError
              ? error.message
              : 'Kunne ikke hente bildene.';
          _busy = false;
        });
      }
    }
  }

  Future<void> _moderate(int id, String action) async {
    if (_busy) return;
    if (action == 'delete') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Fjern varebildet?'),
          content: const Text('Bildet fjernes fra varen for alle brukere.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Avbryt'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Fjern bilde'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted || _busy) return;
    }
    setState(() => _busy = true);
    try {
      await widget.api.post(_path, {'imageId': id, 'action': action});
      await _load();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error is ApiError
              ? error.message
              : 'Kunne ikke oppdatere bildet.';
          _busy = false;
        });
      }
    }
  }

  Widget _row(Json image) {
    final id = image['id'] as int;
    final status = switch (image['status']) {
      'pending' => 'Venter på godkjenning',
      'hidden' => 'Skjult',
      _ => 'Publisert',
    };
    final aiStatus = switch (image['aiState']) {
      'queued' => 'I kø til lokal AI-kontroll',
      'pass' => 'Passert lokal AI-kontroll',
      'review' => 'Trenger manuell vurdering',
      'block' => 'Avvist av lokal AI-kontroll. Bildet er slettet.',
      'skipped' => 'Godkjent manuelt før AI-kontroll',
      _ => null,
    };
    return Card(
      key: ValueKey(id),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(image['name'] as String),
            Text('$status · ${image['reports']} rapporter'),
            if (aiStatus != null) Text(aiStatus),
            if (image['aiState'] != 'block')
              ProductThumbnail(
                api: widget.api,
                imageId: id,
                size: 120,
                showSource: true,
              ),
            Wrap(
              spacing: 8,
              children: [
                if (image['status'] == 'pending')
                  FilledButton(
                    onPressed: _busy ? null : () => _moderate(id, 'approve'),
                    child: Text(
                      image['aiState'] == 'queued' ? 'Godkjenn nå' : 'Godkjenn',
                    ),
                  ),
                OutlinedButton(
                  onPressed: _busy ? null : () => _moderate(id, 'delete'),
                  child: const Text('Fjern'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Bildemoderering'),
      actions: [
        IconButton(
          tooltip: 'Oppdater bilder',
          icon: const Icon(Icons.refresh),
          onPressed: _busy
              ? null
              : () {
                  setState(() => _busy = true);
                  unawaited(_load());
                },
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_busy) const LinearProgressIndicator(),
        if (_error case final String error)
          ListTile(
            title: Text(error),
            trailing: TextButton(
              onPressed: _busy ? null : _load,
              child: const Text('Prøv igjen'),
            ),
          ),
        if (!_busy && _error == null && _images.isEmpty)
          const ListTile(title: Text('Ingen bilder til gjennomgang')),
        for (final image in _images) _row(image),
      ],
    ),
  );
}
