import 'dart:ui';

import 'package:mobile_scanner/mobile_scanner.dart';

Future<void> focusBarcode(MobileScannerController camera, Offset point) =>
    camera.setFocusPoint(point);
