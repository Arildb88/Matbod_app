import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'api.dart';
import 'scanner_focus.dart'
    if (dart.library.js_interop) 'scanner_focus_web.dart';

enum ScanSource { camera, external }

enum ScanMode { add, take, search, shopping }

final _barcodePattern = RegExp(r'^[0-9A-Za-z._-]{1,64}$');

Future<String?> showManualBarcode(BuildContext context) => showDialog<String>(
  context: context,
  builder: (_) => const _ManualBarcode(),
);

bool isRetailBarcode(String code) {
  if (!RegExp(r'^(?:\d{8}|\d{12,14})$').hasMatch(code)) return false;
  var sum = 0;
  for (var offset = 0; offset < code.length; offset++) {
    sum +=
        (code.codeUnitAt(code.length - 1 - offset) - 48) *
        (offset.isEven ? 1 : 3);
  }
  return sum % 10 == 0;
}

class BarcodeKeyboardInput {
  BarcodeKeyboardInput(this.onBarcode);

  final bool Function(String barcode) onBarcode;
  String _buffer = '';
  Duration? _lastKey;
  Timer? _idle;

  void clear() {
    _idle?.cancel();
    _buffer = '';
    _lastKey = null;
  }

  bool handle(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed) {
      clear();
      return false;
    }
    final elapsed = event.timeStamp - (_lastKey ?? event.timeStamp);
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab) {
      final code = _buffer;
      clear();
      return elapsed <= const Duration(milliseconds: 400) &&
          code.length >= 3 &&
          code.length <= 64 &&
          onBarcode(normalizeBarcode(code));
    }
    if (key == LogicalKeyboardKey.shiftLeft ||
        key == LogicalKeyboardKey.shiftRight) {
      return false;
    }
    final char = event.character;
    if (char == null || !RegExp(r'^[0-9A-Za-z._-]$').hasMatch(char)) {
      clear();
      return false;
    }
    if (elapsed > const Duration(milliseconds: 100)) clear();
    _lastKey = event.timeStamp;
    if (_buffer.length <= 64) _buffer += char;
    _idle?.cancel();
    if (isRetailBarcode(_buffer)) {
      _idle = Timer(const Duration(milliseconds: 400), () {
        final code = _buffer;
        clear();
        onBarcode(normalizeBarcode(code));
      });
    }
    return false;
  }
}

class ScannerPage extends StatefulWidget {
  const ScannerPage({
    super.key,
    required this.mode,
    required this.source,
    required this.onScan,
  });

  final ScanMode mode;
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
  Rect? _barcodeArea;
  Size _barcodeFrame = Size.zero;
  Offset? _lastFocusPoint;
  final _focusClock = Stopwatch()..start();
  Duration? _lastFocusTime;

  @override
  void initState() {
    super.initState();
    _camera = widget.source == ScanSource.camera
        ? MobileScannerController(
            detectionSpeed: DetectionSpeed.normal,
            autoZoom: true,
          )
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
    if (!_barcodePattern.hasMatch(barcode)) {
      _setMessage('Ugyldig strekkode.', error: true);
      return;
    }
    if (widget.mode != ScanMode.take && _handling) return;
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
    if (!isRetailBarcode(code)) return;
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
    Rect? candidateArea;
    for (final barcode in capture.barcodes) {
      final area = barcodeArea(barcode.corners, capture.size);
      final raw = barcode.rawValue;
      if (raw != null && _barcodePattern.hasMatch(raw.trim())) {
        if (area != null) _focusOn(area.center);
        setState(() {
          _barcodeArea = area;
          _barcodeFrame = capture.size;
          _cameraReady = false;
        });
        _enqueue(raw);
        return;
      }
      candidateArea ??= area;
    }
    if (candidateArea != null) _focusOn(candidateArea.center);
  }

  void _focusOn(Offset point) {
    final camera = _camera;
    if (camera == null) return;
    final now = _focusClock.elapsed;
    final previousTime = _lastFocusTime;
    final previousPoint = _lastFocusPoint;
    if (previousTime != null &&
        previousPoint != null &&
        (now - previousTime < const Duration(milliseconds: 700) ||
            ((point - previousPoint).distance < 0.07 &&
                now - previousTime < const Duration(seconds: 2)))) {
      return;
    }
    _lastFocusTime = now;
    _lastFocusPoint = point;
    unawaited(_applyFocus(camera, point));
  }

  Future<void> _applyFocus(MobileScannerController camera, Offset point) async {
    try {
      await focusBarcode(camera, point);
    } catch (_) {
      // Camera focus is optional. Keep scanning on fixed-focus devices.
    }
  }

  Future<void> _enterManually() async {
    _idle?.cancel();
    _buffer = '';
    _textInput.clear();
    setState(() => _editing = true);
    final text = await showManualBarcode(context);
    if (!mounted) return;
    setState(() => _editing = false);
    if (text != null) _enqueue(text);
    if (_camera == null) _textFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    final colors = Theme.of(context).colorScheme;
    final action = switch (widget.mode) {
      ScanMode.add => 'Legg inn vare',
      ScanMode.take => 'Ta ut vare',
      ScanMode.search => 'Søk med kamera',
      ScanMode.shopping => 'Skann til bod',
    };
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
                        fit: BoxFit.contain,
                        overlayBuilder: (context, constraints) {
                          final area = _barcodeArea;
                          final image = _barcodeFrame;
                          if (area == null || image.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          final fitted = applyBoxFit(
                            BoxFit.contain,
                            image,
                            constraints.biggest,
                          );
                          final preview = Alignment.center.inscribe(
                            fitted.destination,
                            Offset.zero & constraints.biggest,
                          );
                          final highlight = Rect.fromLTRB(
                            preview.left + area.left * preview.width,
                            preview.top + area.top * preview.height,
                            preview.left + area.right * preview.width,
                            preview.top + area.bottom * preview.height,
                          ).inflate(5).intersect(preview);
                          return Stack(
                            children: [
                              Positioned.fromRect(
                                rect: highlight,
                                child: IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: const Color(0xFF56E5A5),
                                        width: 3,
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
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
                if (camera != null && _cameraReady && !_handling)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('Leter etter strekkode i kamerabildet …'),
                  ),
                const SizedBox(height: 16),
                Text(switch (widget.mode) {
                  ScanMode.add =>
                    'Skann strekkoden for å registrere antall og utløpsdato.',
                  ScanMode.take =>
                    'Ett skann tar ut én enhet med tidligste utløpsdato.',
                  ScanMode.search =>
                    'Skann strekkoden for å finne varen i boden.',
                  ScanMode.shopping =>
                    'Skann en vare på handlelisten for å legge inn én i boden.',
                }),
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
                            _lastFocusTime = null;
                            _lastFocusPoint = null;
                            setState(() {
                              _barcodeArea = null;
                              _cameraReady = true;
                            });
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

// The decoder supplies corners in the same pixel space as the captured frame.
Rect? barcodeArea(List<Offset> corners, Size frame) {
  if (frame.isEmpty || !frame.isFinite || corners.length < 2) return null;
  if (corners.any((point) => !point.isFinite)) return null;
  var bounds = corners
      .map(
        (point) => Rect.fromLTWH(
          point.dx / frame.width,
          point.dy / frame.height,
          0,
          0,
        ),
      )
      .reduce((first, second) => first.expandToInclude(second));
  // Some linear barcode decoders return two endpoints on a single line.
  if (bounds.width == 0 && bounds.height == 0) return null;
  if (bounds.isEmpty) bounds = bounds.inflate(0.02);
  final visible = bounds.intersect(const Rect.fromLTWH(0, 0, 1, 1));
  return visible.isEmpty ? null : visible;
}

class _ManualBarcode extends StatefulWidget {
  const _ManualBarcode();

  @override
  State<_ManualBarcode> createState() => _ManualBarcodeState();
}

class _ManualBarcodeState extends State<_ManualBarcode> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final barcode = normalizeBarcode(_controller.text);
    if (!_barcodePattern.hasMatch(barcode)) {
      setState(() => _error = 'Skriv inn en gyldig strekkode.');
      return;
    }
    Navigator.pop(context, barcode);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Strekkode'),
    content: TextField(
      autofocus: true,
      controller: _controller,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(labelText: 'Kode', errorText: _error),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Avbryt'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Bruk kode')),
    ],
  );
}
