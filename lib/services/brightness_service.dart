import 'package:flutter/services.dart';

class BrightnessService {
  static const MethodChannel _channel =
      MethodChannel('com.runjin6422.rea/brightness');

  static Future<double> getBrightness() async {
    try {
      final value = await _channel.invokeMethod<num>('getBrightness');
      if (value != null) {
        return value.toDouble().clamp(0.01, 1.0);
      }
    } catch (_) {}
    return 0.6;
  }

  static Future<void> setBrightness(double value) async {
    try {
      await _channel.invokeMethod<void>(
        'setBrightness',
        {'value': value.clamp(0.01, 1.0)},
      );
    } catch (_) {}
  }

  static Future<void> resetBrightness() async {
    try {
      await _channel.invokeMethod<void>('resetBrightness');
    } catch (_) {}
  }
}
