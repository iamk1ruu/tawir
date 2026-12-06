// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

/// Browser localStorage implementation for Flutter Web
class StorageHelper {
  static String? get(String key) {
    try {
      return html.window.localStorage[key];
    } catch (_) {
      return null;
    }
  }

  static void set(String key, String value) {
    try {
      html.window.localStorage[key] = value;
    } catch (_) {}
  }
}
