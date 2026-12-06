/// Fallback in-memory storage for non-web platforms
class StorageHelper {
  static final Map<String, String> _memory = {};

  static String? get(String key) => _memory[key];

  static void set(String key, String value) {
    _memory[key] = value;
  }
}
