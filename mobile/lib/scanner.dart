import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'api.dart';

enum ScanSource { camera, external }

class ScannerPage extends StatefulWidget {
  const ScannerPage({
    super.key,
    required this.taking,
    required this.source,
    required this.onScan,
  });

  final bool taking;
  final ScanSource source;
  final Future<String?> Function(BuildContext context, String barcode) onScan;

  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  final _scannerFocus = FocusNode(debugLabel: 'Strekkodeskanner');
  final _textFocus = FocusNode(debugLabel: 'Tekst fra skanner');
  final _textInput = TextEditingController();
  final _queue = <String>[];
  Timer? _idle;
  late final MobileScannerController? _camera;
  bool _handling = false;
  bool _cameraReady = true;
  bool _editing = false;
  String _buffer = '';
  DateTime? _lastKey;
  String? _message;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _camera = widget.source == ScanSource.camera
        ? MobileScannerController(detectionSpeed: DetectionSpeed.normal)
        : null;
  }

  @override
  void dispose() {
    _scannerFocus.dispose();
    _textFocus.dispose();
    _textInput.dispose();
    _idle?.cancel();
    _camera?.dispose();
    super.dispose();
  }

  void _setMessage(String? message, {bool error = false}) {
    if (mounted) {
      setState(() {
        _message = message;
        _isError = error;
      });
    }
  }

  void _enqueue(String raw) {
    final barcode = normalizeBarcode(raw);
    if (barcode.isEmpty) return;
    if (!RegExp(r'^[0-9A-Za-z._-]{1,64}$').hasMatch(barcode)) {
      _setMessage('Ugyldig strekkode.', error: true);
      return;
    }
    if (!widget.taking && _handling) return;
    if (_queue.length >= 30) {
      _setMessage('Vent til pågående skann er ferdige.', error: true);
      return;
    }
    _queue.add(barcode);
    if (!_handling) unawaited(_drainQueue());
  }

  Future<void> _drainQueue() async {
    setState(() => _handling = true);
    while (mounted && _queue.isNotEmpty) {
      final barcode = _queue.removeAt(0);
      try {
        final message = await widget.onScan(context, barcode);
        _setMessage(message ?? 'Avbrutt.');
      } catch (error) {
        _setMessage(
          error is ApiError ? error.message : 'Kunne ikke registrere skannet.',
          error: true,
        );
      }
    }
    if (!mounted) return;
    setState(() => _handling = false);
    if (_camera == null) _textFocus.requestFocus();
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final now = DateTime.now();
    if (_lastKey == null ||
        now.difference(_lastKey!) > const Duration(seconds: 2)) {
      _buffer = '';
    }
    _lastKey = now;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      final raw = _buffer.isEmpty ? _textInput.text : _buffer;
      if (raw.isEmpty) return KeyEventResult.ignored;
      _submitExternal(raw);
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character == null || !RegExp(r'^[0-9A-Za-z._-]$').hasMatch(character)) {
      return KeyEventResult.ignored;
    }
    if (_buffer.length <= 64) _buffer += character;
    _scheduleRetailCode(_buffer);
    return KeyEventResult.handled;
  }

  void _scheduleRetailCode(String raw) {
    _idle?.cancel();
    final code = raw.trim();
    if (!RegExp(r'^(?:\d{8}|\d{12,14})$').hasMatch(code)) return;
    var sum = 0;
    for (var offset = 0; offset < code.length; offset++) {
      sum +=
          (code.codeUnitAt(code.length - 1 - offset) - 48) *
          (offset.isEven ? 1 : 3);
    }
    if (sum % 10 != 0) return;
    _idle = Timer(const Duration(milliseconds: 400), () {
      if (mounted && !_editing) _submitExternal(code);
    });
  }

  void _submitExternal(String raw) {
    _idle?.cancel();
    _buffer = '';
    _textInput.clear();
    _enqueue(raw);
  }

  void _detect(BarcodeCapture capture) {
    if (!_cameraReady || _handling || _editing) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null &&
          RegExp(r'^[0-9A-Za-z._-]{1,64}$').hasMatch(raw.trim())) {
        setState(() => _cameraReady = false);
        _enqueue(raw);
        break;
      }
    }
  }

  Future<void> _enterManually() async {
    _idle?.cancel();
    _buffer = '';
    _textInput.clear();
    setState(() => _editing = true);
    final text = await showDialog<String>(
      context: context,
      builder: (context) => const _ManualBarcode(),
    );
    if (!mounted) return;
    setState(() => _editing = false);
    if (text != null) _enqueue(text);
    if (_camera == null) _textFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    final colors = Theme.of(context).colorScheme;
    final action = widget.taking ? 'Ta ut vare' : 'Legg inn vare';
    return PopScope(
      canPop: !_handling,
      child: Scaffold(
        appBar: AppBar(title: Text(action)),
        body: SafeArea(
          child: Focus(
            focusNode: _scannerFocus,
            onKeyEvent: camera == null ? _key : null,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                if (camera != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: AspectRatio(
                      aspectRatio: 1.25,
                      child: MobileScanner(
                        controller: camera,
                        onDetect: _detect,
                        errorBuilder: (context, error) => ColoredBox(
                          color: colors.surfaceContainerHighest,
                          child: const Center(
                            child: Padding(
                              padding: EdgeInsets.all(20),
                              child: Text(
                                'Kameraet er utilgjengelig. Sjekk kameratilgang eller skriv inn koden.',
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  Card(
                    color: colors.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(26),
                      child: Column(
                        children: [
                          Icon(
                            Icons.barcode_reader,
                            size: 60,
                            color: colors.onPrimaryContainer,
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Klar for ekstern skanner',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Bruk Bluetooth eller USB i tastaturmodus. Enter eller Tab sender skannet med én gang.',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                if (camera == null) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _textInput,
                    focusNode: _textFocus,
                    autofocus: true,
                    keyboardType: TextInputType.none,
                    textInputAction: TextInputAction.done,
                    onChanged: (text) {
                      final end = text.indexOf(RegExp(r'[\r\n\t]'));
                      if (end >= 0) {
                        _submitExternal(text.substring(0, end));
                      } else {
                        _scheduleRetailCode(text);
                      }
                    },
                    onSubmitted: _submitExternal,
                    decoration: const InputDecoration(
                      labelText: 'Inndata fra skanner',
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Text(
                  widget.taking
                      ? 'Ett skann tar ut én enhet med tidligste utløpsdato.'
                      : 'Skann strekkoden for å registrere antall og utløpsdato.',
                ),
                if (_handling) ...[
                  const SizedBox(height: 16),
                  const LinearProgressIndicator(),
                ],
                if (_message != null) ...[
                  const SizedBox(height: 16),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _message!,
                      style: TextStyle(
                        color: _isError ? colors.error : colors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                if (camera != null && !_cameraReady)
                  FilledButton.icon(
                    onPressed: _handling
                        ? null
                        : () {
                            setState(() => _cameraReady = true);
                          },
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Skann neste'),
                  ),
                OutlinedButton.icon(
                  onPressed: _handling ? null : _enterManually,
                  icon: const Icon(Icons.keyboard_outlined),
                  label: const Text('Skriv inn strekkode'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ManualBarcode extends StatefulWidget {
  const _ManualBarcode();

  @override
  State<_ManualBarcode> createState() => _ManualBarcodeState();
}

class _ManualBarcodeState extends State<_ManualBarcode> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Strekkode'),
    content: TextField(
      autofocus: true,
      controller: _controller,
      textInputAction: TextInputAction.done,
      onSubmitted: (text) => Navigator.pop(context, text),
      decoration: const InputDecoration(labelText: 'Kode'),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Avbryt'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _controller.text),
        child: const Text('Bruk kode'),
      ),
    ],
  );
}
