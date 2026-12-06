import 'package:flutter_test/flutter_test.dart';

import 'package:tawir_app/main.dart';

/// n messages, user first, alternating ("m0" = question 1, "m1" = its answer, ...).
List<Map<String, String>> chat(int n) => [
      for (var i = 0; i < n; i++) {"role": i.isEven ? "user" : "assistant", "text": "m$i"}
    ];

List<String> texts(List<Map<String, String>> msgs) => [for (final m in msgs) m["text"]!];

void main() {
  test('the window is 16 messages', () {
    expect(kMaxHistoryTurns, 16);
  });

  test('up to 16 messages are sent whole', () {
    expect(texts(historyWindow(chat(15), 16)), [for (var i = 0; i < 15; i++) "m$i"]);
  });

  test('question 10: the cut drops questions 1-2 and never starts on an answer', () {
    // 19 messages; the last 16 would start on answer 2 (m3), which goes with its question
    expect(texts(historyWindow(chat(19), 16)), [for (var i = 4; i < 19; i++) "m$i"]);
    expect(historyWindow(chat(19), 16).first["role"], "user");
  });

  test('the old 8-message window started on an answer; the new rule does not', () {
    // question 5 (9 messages): the old cut sent answer 1 first, without question 1
    expect(texts(historyWindow(chat(9), 8)), [for (var i = 2; i < 9; i++) "m$i"]);
  });

  test('the new question is always kept', () {
    final odd = [
      {"role": "assistant", "text": "a"},
      {"role": "assistant", "text": "b"},
      {"role": "user", "text": "q"},
    ];
    expect(texts(historyWindow(odd, 2)), ["q"]);
  });
}
