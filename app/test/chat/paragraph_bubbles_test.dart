import 'package:dsh_app/ui/chat/render/paragraph_bubbles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ordinary prose splits at blank lines, keeping each paragraph as written', () {
    expect(splitReplyParagraphs('第一段，有 **粗体** 和 `代码`。\n\n第二段。'), ['第一段，有 **粗体** 和 `代码`。', '第二段。']);
    expect(splitReplyParagraphs('第一段。\n\n\n第二段。\n第三段。\n'), ['第一段。', '第二段。\n第三段。']);
    expect(splitReplyParagraphs('一\r\n\r\n二'), ['一', '二']);
  });

  test('a short single paragraph and soft line breaks stay one render', () {
    expect(splitReplyParagraphs('好的。'), isNull);
    expect(splitReplyParagraphs('第一行。\n第二行。'), isNull);
    expect(splitReplyParagraphs('   \n\n  '), isNull);
  });

  test('block structure falls back to the single renderer instead of being cut', () {
    for (final text in [
      '先看代码：\n\n```dart\nprint("a\\n\\nb");\n```',
      '列一下：\n\n- one\n- two',
      '步骤：\n\n1. 先做这个\n2. 再做那个',
      '表格：\n\n| a | b |\n| --- | --- |\n| 1 | 2 |',
      '公式：\n\n\$\$\na = b\n\nc = d\n\$\$',
      '# 标题\n\n正文。',
      '> 引用\n\n正文。',
      '<div>块</div>\n\n正文。',
      '  [ref]: https://example.com\n\n正文。',
      '第一段。\n\n---\n\n第二段。',
      '第一段。\n\n    indented code\n\n第二段。',
      '第一段。\n\n```dsh-ui\n{"type":"text","text":"x"}\n```',
    ]) {
      expect(splitReplyParagraphs(text), isNull, reason: text);
    }
  });
}
