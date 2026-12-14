import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge to the tiny bit of native code the app cannot avoid:
/// the private books directory, the system document picker, keep-screen-on,
/// and files pushed in from other apps ("open with" / share sheet).
class NativeBridge {
  NativeBridge._();

  static const MethodChannel _channel = MethodChannel('moyu/reader');

  /// Fires when the app is handed a file from outside (warm start).
  static final ValueNotifier<String?> incomingFile =
      ValueNotifier<String?>(null);

  static void initialise() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'fileOpened') {
        final args = call.arguments;
        if (args is Map && args['path'] is String) {
          incomingFile.value = args['path'] as String;
        }
      }
      return null;
    });
  }

  /// Directory where imported books live (app private storage on mobile).
  static Future<String> booksDirectory() async {
    try {
      final dir = await _channel.invokeMethod<String>('booksDir');
      if (dir != null && dir.isNotEmpty) {
        await Directory(dir).create(recursive: true);
        return dir;
      }
    } on MissingPluginException {
      // Running on a host without the Android side (unit tests, desktop).
    } catch (error) {
      debugPrint('booksDirectory failed: $error');
    }
    final fallback = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}moyu_books');
    await fallback.create(recursive: true);
    return fallback.path;
  }

  /// Opens the system document picker and copies the chosen file into the
  /// app's books directory. Returns the new absolute path, or null if cancelled.
  static Future<String?> pickAndImport() async {
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('pickAndImport');
      final path = result?['path'];
      return path is String && path.isNotEmpty ? path : null;
    } on MissingPluginException {
      return null;
    } catch (error) {
      rethrow;
    }
  }

  /// A file that arrived with the launch intent (cold start).
  static Future<String?> takePendingFile() async {
    try {
      final result =
          await _channel.invokeMapMethod<String, dynamic>('pendingFile');
      final path = result?['path'];
      return path is String && path.isNotEmpty ? path : null;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> brightness(double value) async {
    try {
      await _channel.invokeMethod<void>('brightness', value);
    } on MissingPluginException {
      return;
    } on PlatformException catch (e) {
      debugPrint('brightness: $e');
    }
  }

  static Future<void> setKeepScreenOn(bool on) async {
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', on);
    } on MissingPluginException {
      // no-op on hosts without the plugin
    } catch (_) {
      // never let a comfort feature crash the reader
    }
  }
}
