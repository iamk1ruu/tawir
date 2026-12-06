import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tawir_app/starter_questions.dart';

void main() {
  testWidgets('shows the three starter questions and sends the tapped one', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StarterQuestions(isDark: true, onPick: sent.add))));
    expect(find.text('Anto ray sikat a pasalubong ed Pangasinan?'), findsOneWidget);
    expect(find.text('Anto so istorya na Manaoag Church?'), findsOneWidget);
    expect(find.text('Anto ray nayarin gawaen ed Lingayen?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('starter-1')));
    await tester.tap(find.byKey(const ValueKey('starter-2')));
    expect(sent, ['Anto so istorya na Manaoag Church?', 'Anto ray nayarin gawaen ed Lingayen?']);
  });

  testWidgets('wraps without overflow at phone width', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StarterQuestions(isDark: false, onPick: (_) {}))));
    expect(tester.takeException(), isNull);
    final first = tester.getTopLeft(find.byKey(const ValueKey('starter-0')));
    final third = tester.getTopLeft(find.byKey(const ValueKey('starter-2')));
    expect(first.dx, closeTo(third.dx, 0.5)); // left-aligned, like the layout asked for
  });
}
