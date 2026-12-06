import 'storage/storage_helper.dart';

/// Per-user request limiting with an unlock passcode. The passcode is given at build time
/// (--dart-define=TAWIR_PASSCODE=...); without one, nothing is limited.
class RequestLimiter {
  static const int maxFreeRequests = 5;
  static const String secretCode = String.fromEnvironment('TAWIR_PASSCODE');

  /// Whether requests are limited at all (only when a passcode was built in).
  static bool get enabled => secretCode.isNotEmpty;
  static const String _keyCount = "tawir_request_count";
  static const String _keyUnlimited = "tawir_is_unlimited";

  /// Gets current request count for the user.
  static int getRequestCount() {
    final val = StorageHelper.get(_keyCount);
    if (val == null) return 0;
    return int.tryParse(val) ?? 0;
  }

  /// Checks if the user has unlocked unlimited requests.
  static bool isUnlimited() {
    final val = StorageHelper.get(_keyUnlimited);
    return val == "true";
  }

  /// Sets whether the user has unlocked unlimited requests.
  static void setUnlimited(bool unlimited) {
    StorageHelper.set(_keyUnlimited, unlimited ? "true" : "false");
  }

  /// Increments the request counter and returns the new count.
  static int incrementRequestCount() {
    final current = getRequestCount() + 1;
    StorageHelper.set(_keyCount, current.toString());
    return current;
  }

  /// Checks whether an input string matches the unlock passphrase.
  static bool isPassphrase(String input) {
    return enabled && input.trim().toUpperCase() == secretCode.toUpperCase();
  }

  /// Returns true if the user is allowed to send a request.
  static bool canSendRequest() {
    if (!enabled || isUnlimited()) return true;
    return getRequestCount() < maxFreeRequests;
  }

  /// Returns the number of remaining free requests (0 if exhausted, -1 if unlimited).
  static int remainingRequests() {
    if (!enabled || isUnlimited()) return -1;
    final remaining = maxFreeRequests - getRequestCount();
    return remaining > 0 ? remaining : 0;
  }
}
