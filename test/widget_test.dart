import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizlens/main.dart';
import 'package:quizlens/services/quiz_ai_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('QuizAiService parses JSON coordinates and short answer accurately', () {
    final fakeResponse = jsonEncode({
      'candidates': [
        {
          'content': {
            'parts': [
              {
                'text': jsonEncode({
                  'shortAnswer': 'Б) 1991',
                  'explanation': 'Незалежність проголошено 24 серпня 1991.',
                  'targets': [
                    {
                      'x': 480,
                      'y': 620,
                      'xmin': 100,
                      'ymin': 580,
                      'xmax': 900,
                      'ymax': 660,
                    },
                  ],
                }),
              },
            ],
          },
        },
      ],
    });

    final parsed = QuizAiService.parseModelResponse(
      fakeResponse,
      latencyMs: 640,
      modelUsed: 'gemini-2.5-flash-lite',
    );
    expect(parsed.ok, isTrue);
    expect(parsed.shortAnswer, 'Б) 1991');
    expect(parsed.targets.length, 1);
    expect(parsed.targets.first.x, 480);
    expect(parsed.targets.first.y, 620);
  });

  testWidgets('QuizLens UI renders all 3 customization tabs cleanly', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const QuizLensApp());
    await tester.pump();

    expect(find.text('QuizLens'), findsOneWidget);
    expect(find.text('Старт'), findsOneWidget);
    expect(find.text('Кнопка'), findsOneWidget);
    expect(find.text('Відповідь і ШІ'), findsOneWidget);

    await tester.tap(find.text('Кнопка'));
    await tester.pump();
    expect(find.text('Живий перегляд кнопки'), findsOneWidget);

    await tester.tap(find.text('Відповідь і ШІ'));
    await tester.pump();
    expect(find.text('Точка на відповіді'), findsWidgets);
    expect(find.text('Підсвічування рамкою'), findsOneWidget);
  });
}
