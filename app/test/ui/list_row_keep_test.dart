// A board row's line under the title keeps its agent and model whole
// (`claude · opus 5.5`) and cuts the place before them instead.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:herdr_mobile/ui/core/kit.dart';

import '../support/shot.dart' show loadAppFonts;

const _line = 'iki · herdr-mobile.feature-board-rows-keep-the-agent-and-model-whole · claude · opus 5.5';

Future<void> _row(WidgetTester tester, double width, {double scale = 1}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark(),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Material(
          child: Center(
            child: SizedBox(
              width: width,
              child: const ListRow(title: 'Parity', subtitle: _line, subtitleKeep: 'claude · opus 5.5'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a cut line keeps the agent and model whole', (tester) async {
    await _row(tester, 412);
    expect(find.text(' · claude · opus 5.5'), findsOneWidget);
    expect(find.text('iki · herdr-mobile.feature-board-rows-keep-the-agent-and-model-whole'), findsOneWidget);
  });

  testWidgets('a line that fits is one text', (tester) async {
    await _row(tester, 4000);
    expect(find.text(_line), findsOneWidget);
  });

  testWidgets('when the agent and model would take over half, the plain cut', (tester) async {
    await _row(tester, 260, scale: 1.6);
    expect(find.text(_line), findsOneWidget);
  });
}
