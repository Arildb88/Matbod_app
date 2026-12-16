import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui';

import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:web/web.dart' as web;

Future<void> focusBarcode(MobileScannerController camera, Offset point) async {
  // The scanner owns the preview stream. Reuse it rather than opening a second camera.
  final videos = web.document.querySelectorAll('video');
  final tracks = <web.MediaStreamTrack>[];
  for (var index = 0; index < videos.length; index++) {
    final video = videos.item(index) as web.HTMLVideoElement;
    final stream = video.srcObject;
    if (!video.paused &&
        video.videoWidth > 0 &&
        stream.isA<web.MediaStream>()) {
      tracks.addAll(
        (stream as web.MediaStream).getVideoTracks().toDart.where(
          (track) => track.readyState == 'live',
        ),
      );
    }
  }
  if (tracks.length != 1 || !camera.value.isRunning) return;
  final track = tracks.single;
  final focusModes =
      track
          .getCapabilities()
          .getProperty<JSArray<JSString>?>('focusMode'.toJS)
          ?.toDart ??
      const <JSString>[];
  final mode = ['single-shot', 'continuous']
      .where((mode) => focusModes.any((value) => value.toDart == mode))
      .firstOrNull;
  if (mode == null) return;

  // The plugin mirrors preview coordinates for user-facing cameras.
  final facing = track
      .getSettings()
      .getProperty<JSString?>('facingMode'.toJS)
      ?.toDart;
  final x = facing == 'user' || facing == null ? 1 - point.dx : point.dx;
  final focusPoint = {'x': x, 'y': point.dy}.jsify()! as JSObject;
  final properties = JSObject()
    ..setProperty('pointsOfInterest'.toJS, [focusPoint].toJS)
    ..setProperty('focusMode'.toJS, mode.toJS);
  final constraints = web.MediaTrackConstraints()
    ..setProperty('advanced'.toJS, [properties].toJS);
  await track.applyConstraints(constraints).toDart;
}
