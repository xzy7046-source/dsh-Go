import 'package:dsh_app/ui/chat/render/markdown_body.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:dsh_app/ui/chat/widgets/message_selection.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/sample_chat.dart';

Widget _app(AssistantChatItem item, {bool paragraphs = true}) => testApp(
  Scaffold(
    body: SingleChildScrollView(
      child: AssistantMessage(item: item, paragraphBubbles: paragraphs),
    ),
  ),
);

List<String> _bodies(WidgetTester tester) => [
  for (final body in tester.widgetList<MarkdownBody>(find.byType(MarkdownBody))) body.text,
];

void main() {
  setUpAll(loadTestFonts);

  testWidgets('one original reply draws each ordinary paragraph as its own bubble', (tester) async {
    final item = assistant(2, '第一段。\n\n第二段。');
    await tester.pumpWidget(_app(item));
    await tester.pump();

    expect(find.byType(AssistantMessage), findsOneWidget);
    expect(find.byType(MarkdownBody), findsNWidgets(2));
    expect(_bodies(tester), ['第一段。', '第二段。']);
    // Selection, copy, regenerate and the message identity keep the whole text.
    expect(tester.widget<MessageSelection>(find.byType(MessageSelection)).text, item.text);
  });

  testWidgets('turning paragraph bubbles off leaves the same single rendering', (tester) async {
    final item = assistant(2, '第一段。\n\n第二段。');
    await tester.pumpWidget(_app(item, paragraphs: false));
    await tester.pump();

    expect(find.byType(AssistantMessage), findsOneWidget);
    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(_bodies(tester), [item.text]);
    expect(tester.widget<MessageSelection>(find.byType(MessageSelection)).text, item.text);
  });

  testWidgets('a block structure falls back to one body', (tester) async {
    final item = assistant(2, '开场。\n\n```dart\nprint("x");\n```\n\n结尾。');
    await tester.pumpWidget(_app(item));
    await tester.pump();

    expect(find.byType(MarkdownBody), findsOneWidget);
    expect(_bodies(tester), [item.text]);
  });

  testWidgets('streaming paragraphs appear in order without a new model message', (tester) async {
    final first = assistant(2, '第一段。', streaming: true);
    await tester.pumpWidget(_app(first));
    await tester.pump();
    expect(_bodies(tester), ['第一段。']);

    final next = assistant(2, '第一段。\n\n第二段。', streaming: true);
    await tester.pumpWidget(_app(next));
    await tester.pump();
    expect(find.byType(AssistantMessage), findsOneWidget);
    expect(_bodies(tester), ['第一段。', '第二段。']);
    expect(tester.widget<MessageSelection>(find.byType(MessageSelection)).text, next.text);

    final done = assistant(2, '第一段。\n\n第二段。');
    await tester.pumpWidget(_app(done));
    await tester.pump();
    expect(_bodies(tester), ['第一段。', '第二段。']);
  });
}
