// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: MIT
// See THIRD_PARTY_NOTICES.md.

/// Splits ordinary reply prose into natural paragraphs for separate bubbles.
///
/// Only blank-line-separated prose is split. A reply containing Markdown
/// structure (fences, headings, lists, tables, display maths, quotes, HTML,
/// reference definitions) or a visual reply is left to the existing single
/// renderer, so no block is cut at a blank line inside it.
List<String>? splitReplyParagraphs(String text) {
  if (text.trimRight().isEmpty) return null;
  if (text.contains('dsh-ui') || text.contains('dsh-app')) return null;

  final paragraphs = <String>[];
  final current = <String>[];
  var unsafe = false;

  void flush() {
    if (current.isEmpty) return;
    final paragraph = current.join('\n').trim();
    if (paragraph.isNotEmpty) paragraphs.add(paragraph);
    current.clear();
  }

  for (final raw in text.split('\n')) {
    final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
    if (line.trim().isEmpty) {
      flush();
      continue;
    }
    if (_isBlockLine(line)) {
      unsafe = true;
      break;
    }
    current.add(raw);
  }
  flush();
  if (unsafe || paragraphs.length < 2) return null;
  return paragraphs;
}

bool _isBlockLine(String line) {
  var lead = 0;
  while (lead < line.length && (line[lead] == ' ' || line[lead] == '\t')) {
    lead++;
  }
  // Indented code or a continuation line; only 0-3 spaces are plain prose.
  if (lead >= 4 || line.startsWith('\t')) return true;
  final body = line.substring(lead);

  if (body.startsWith('```') || body.startsWith('~~~')) return true;
  if (_heading.hasMatch(body) || body.startsWith('>') || body.startsWith('<')) return true;
  if (_listItem.hasMatch(body) || body.startsWith('|')) return true;
  if (_thematicBreak.hasMatch(body) || _setextUnderline.hasMatch(body)) return true;
  if (_tableDelimiter.hasMatch(body)) return true;
  if (body.contains(r'$$') || body.contains(r'\[') || body.contains(r'\begin{')) return true;
  if (_definition.hasMatch(body)) return true;
  return false;
}

final _heading = RegExp(r'^#{1,6}(?:\s|$)');
final _listItem = RegExp(r'^(?:[-+*]|\d{1,9}[.)])(?:\s|$)');
final _thematicBreak = RegExp(r'^(?:-[ \t]*){3,}$|^(?:\*[ \t]*){3,}$|^(?:_[ \t]*){3,}$');
final _setextUnderline = RegExp(r'^=+\s*$');
final _tableDelimiter = RegExp(r'^\|?\s*:?-{3,}:?\s*(?:\|\s*:?-{3,}:?\s*)+\|?$');
final _definition = RegExp(r'^\[[^\]]+\]:');
