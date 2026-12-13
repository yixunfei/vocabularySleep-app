import pathlib
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))

from extract_pdf_notes import extract_section
from pdf_notes import classify_rows, lesson_ranges, primary_row, section_boundaries


def row(page, line, text):
  return {'page': page, 'line': line, 'bbox': [10, line * 10, 100, line * 10 + 5],
          'raw_text': text}


class PdfNotesTests(unittest.TestCase):
  def test_lesson_ranges_require_an_ordered_and_complete_outline(self):
    lesson_one = ('新概念3册完整讲义 Lesson 01', 5)
    lesson_two = ('新概念3册完整讲义 Lesson 02', 12)
    book = [lesson_one, ('词汇', 7), lesson_two]
    self.assertEqual(list(lesson_ranges(book, 25, 2)),
                     [(1, 5, 12, [('词汇', 7)]), (2, 12, 26, [])])
    with self.assertRaisesRegex(ValueError, 'outline_coverage'):
      list(lesson_ranges([lesson_two], 25, 2))
    with self.assertRaisesRegex(ValueError, 'outside_lesson'):
      list(lesson_ranges([lesson_one, ('词汇', 12), lesson_two], 25, 2))

  def test_printed_headings_cover_missing_bookmarks_without_using_earlier_prose(self):
    printed = [('课文', 5), ('词汇讲解', 7), ('课文讲解', 9)]
    self.assertEqual(section_boundaries(printed, []), (printed[1], printed[2]))
    with self.assertRaisesRegex(ValueError, 'bookmark_disagrees'):
      section_boundaries(printed, [('课文讲解', 8)])
    with self.assertRaisesRegex(ValueError, 'without_end'):
      section_boundaries(printed[:2], [])
    with self.assertRaisesRegex(ValueError, 'heading_count'):
      section_boundaries([*printed, ('词汇', 10)], [])

  def test_both_same_page_boundaries_are_checked_in_row_order(self):
    rows = [row(7, 1, '前言'), row(7, 2, '词汇'), row(7, 3, 'word [wɜ:d] n. 单词'),
            row(7, 4, '课文'), row(7, 5, '课文的内容')]
    section = {'lesson': 2, 'start': ('词汇', 7), 'end': ('课文', 7)}
    with patch('extract_pdf_notes.page_lines', return_value=rows):
      result = extract_section(None, section)
    self.assertEqual([r['line'] for r in result['rows']], [3])
    self.assertEqual(result['start']['line'], 2)
    self.assertEqual(result['end']['line'], 4)
    with patch('extract_pdf_notes.page_lines', return_value=[
      row(7, 1, '课文'), row(7, 2, '词汇'), row(7, 3, 'word [wɜ:d] n. 单词')
    ]):
      with self.assertRaisesRegex(ValueError, 'layout_order'):
        extract_section(None, section)

  def test_marked_spelling_and_pronunciation_variants_preserve_source_order(self):
    kind, candidate = primary_row(3, '1. archaeologist archeologist [ɑ:ki\'ɒlədʒi]n. 考古学家')
    self.assertEqual(kind, 'headword')
    self.assertEqual(candidate['lemmas'], ['archaeologist', 'archeologist'])
    _, candidate = primary_row(6, '• metre / meter [mi:tə] / [mitər] [C] n. 米')
    self.assertEqual(candidate['lemmas'], ['metre', 'meter'])
    self.assertEqual(candidate['pronunciations'], ['[mi:tə]', '[mitər]'])
    self.assertEqual(candidate['gloss'], '[C] n. 米')
    _, candidate = primary_row(16, '• theft [θeft] n. 盗窃')
    self.assertEqual(candidate['pronunciations'], ['[θeft]'])

  def test_supporting_and_unparsed_lines_keep_their_original_evidence(self):
    source = [row(8, 1, 'derivative [dɪrɪvətɪv] n. 派生词'),
              row(8, 2, '• a headline without pronunciation'),
              row(8, 3, '• chew [tʃu:]'), row(8, 4, 'v. 咀嚼'),
              row(8, 5, '• oven [ʌvn]')]
    rows = list(classify_rows(7, source))
    self.assertEqual([r['kind'] for r in rows],
                     ['supporting_text', 'marked_unparsed', 'headword', 'supporting_text', 'headword'])
    self.assertEqual([r['raw_text'] for r in rows], [r['raw_text'] for r in source])
    self.assertEqual(rows[2]['candidate']['gloss_location']['line'], 4)
    self.assertIsNone(rows[4]['candidate']['gloss'])


if __name__ == '__main__':
  unittest.main()
