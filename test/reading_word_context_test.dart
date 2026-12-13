import 'package:flutter_test/flutter_test.dart';
import 'package:vocabulary_sleep_app/src/models/reading_material.dart';
import 'package:vocabulary_sleep_app/src/services/learning/reading_word_context.dart';

void main() {
  test('quotes the requested occurrence around abbreviations and decimals', () {
    final paragraph = ReadingParagraph(const [
      ReadingSpan('Staff '),
      ReadingSpan('waited', target: 0),
      ReadingSpan(' outdoors. Dr. Ito '),
      ReadingSpan('waited', target: 0),
      ReadingSpan(' until 9.25 a.m. for the train. A bell rang.'),
    ]);
    expect(readingWordContextAt(paragraph, 1), (
      before: 'Staff ',
      form: 'waited',
      after: ' outdoors.',
    ));
    expect(readingWordContextAt(paragraph, 3), (
      before: 'Dr. Ito ',
      form: 'waited',
      after: ' until 9.25 a.m. for the train.',
    ));
  });

  test('keeps the original quote and delimiters in unspaced text', () {
    final japanese = ReadingParagraph(const [
      ReadingSpan('🧳前の列車が出ました。「ホームで'),
      ReadingSpan('待っています', target: 0),
      ReadingSpan('。」折り返しは九時です。'),
    ]);
    final chinese = ReadingParagraph(const [
      ReadingSpan('车站大门已开。'),
      ReadingSpan('站台', target: 0),
      ReadingSpan('在哪里？请查看指示牌。'),
    ]);
    expect(readingWordContextAt(japanese, 1), (
      before: '「ホームで',
      form: '待っています',
      after: '。」',
    ));
    expect(readingWordContextAt(chinese, 1), (
      before: '',
      form: '站台',
      after: '在哪里？',
    ));
  });

  test('uses the containing line when sentence punctuation is absent', () {
    final paragraph = ReadingParagraph(const [
      ReadingSpan('First entry\r\n\tPick up your '),
      ReadingSpan('ticket', target: 0),
      ReadingSpan(' at the counter\nNext entry'),
    ]);
    expect(readingWordContextAt(paragraph, 1), (
      before: 'Pick up your ',
      form: 'ticket',
      after: ' at the counter',
    ));
  });
}
