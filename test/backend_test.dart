import 'package:flutter_test/flutter_test.dart';

import 'package:tawir_app/main.dart';
import 'package:tawir_app/request_limiter.dart';

// The app talks to the backend (backend/tawir_modal.py): /health, /v1/agent and /v1/chat/completions.
void main() {
  test('no server address or passcode is built in by default', () {
    expect(kDefaultServerUrl, isEmpty);
    expect(RequestLimiter.enabled, isFalse);
    expect(RequestLimiter.canSendRequest(), isTrue);
    expect(RequestLimiter.isPassphrase('anything'), isFalse);
  });

  test('the endpoints are those of the backend', () {
    expect(resolveBaseUrl('example.modal.run/v1/agent'), 'https://example.modal.run');
    expect(resolveBaseUrl('https://example.modal.run/v1/chat/completions/'), 'https://example.modal.run');
    expect(resolveAgentEndpoint('https://example.modal.run/'), 'https://example.modal.run/v1/agent');
    expect(resolveEndpoint('https://example.modal.run'), 'https://example.modal.run/v1/chat/completions');
  });

  test('the sampling sliders start at the backend settings', () {
    expect(
      [kDefaultTemperature, kDefaultTopP, kDefaultMinP, kDefaultRepeatPenalty, kDefaultFrequencyPenalty],
      [0.10, 0.85, 0.05, 1.03, 0.3],
    );
    expect(kDefaultMaxTokens, 1024);
    expect(kDefaultSeed, 42);
  });
}
