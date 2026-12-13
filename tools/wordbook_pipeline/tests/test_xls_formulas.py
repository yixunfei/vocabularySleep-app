import pathlib
from struct import pack
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from inventory import digest
from model import sha
from package import build
from pipeline import convert, records, validate


def record(code, payload=b''):
  return pack('<HH', code, len(payload)) + payload


def bof(kind):
  return record(0x0809, pack('<4H2I', 0x0600, kind, 0x0DBB, 1997, 0, 6))


def label(row, col, value):
  return record(0x0204, pack('<4HB', row, col, 0, len(value), 1) + value.encode('utf-16le'))


def formula(row, col, cached, tokens):
  return record(0x0006, pack('<3H8sHIH', row, col, 0, cached, 0, 0, len(tokens)) + tokens)


def text_formula(row, col, value):
  encoded = value.encode('utf-16le')
  return (formula(row, col, b'\0'*6+b'\xff\xff', b'\x17'+bytes([len(value), 1])+encoded)
          + record(0x0207, pack('<HB', len(value), 1)+encoded))


def workbook(*sheets):
  def boundary(name, offset):
    return record(0x0085, pack('<IBBBB', offset, 0, 0, len(name), 0)+name.encode('ascii'))

  offset = len(bof(5)) + sum(len(boundary(name, 0)) for name, _ in sheets) + len(record(0x000a))
  boundaries = []
  bodies = []
  for name, rows in sheets:
    body = bof(0x0010) + rows + record(0x000a)
    boundaries.append(boundary(name, offset))
    bodies.append(body)
    offset += len(body)
  return bof(5) + b''.join(boundaries) + record(0x000a) + b''.join(bodies)


def biff4_bof(kind):
  return record(0x0409, pack('<HHH', 0x0400, kind, 0))


def legacy_worksheet():
  cached = pack('<d', 42.0)
  tokens = b'\x1f'+cached
  return (biff4_bof(0x0010) + record(0x0042, pack('<H', 1252))
          + record(0x0204, pack('<4H', 0, 0, 0, 3) + b'old')
          + record(0x0406, pack('<3H8sHH', 0, 1, 0, cached, 0, len(tokens))+tokens)
          + record(0x000a))


class XlsFormulaTests(unittest.TestCase):
  def setUp(self):
    temporary = tempfile.TemporaryDirectory()
    self.addCleanup(temporary.cleanup)
    self.root = pathlib.Path(temporary.name)
    self.source = self.root/'source.xls'

  def read_report(self, **options):
    stage = self.root/'stage'
    manifest = convert(self.source, stage, 'xls-fixture', **options)
    return stage, manifest, {row['location']: row for row in records(stage/'report.jsonl')}

  def test_caches_are_quarantined_and_literal_boolean_review_still_works(self):
    numeric = pack('<d', 42.0)
    chart = bof(0x0020) + formula(0, 1, numeric, b'\x1f'+numeric) + record(0x000a)
    first = (label(0, 0, 'cached text') + text_formula(0, 1, '已经计算')
             + formula(1, 0, b'\x01\0\x01\0\0\0\xff\xff', b'\x1d\x01') + label(1, 1, '真的')
             + label(2, 0, 'cached number') + formula(2, 1, numeric, b'\x1f'+numeric)
             + label(3, 0, 'cached empty') + formula(3, 1, b'\x03'+b'\0'*5+b'\xff\xff', b'\x17\0\0')
             + record(0x0205, pack('<3H2B', 4, 0, 0, 1, 0)) + label(4, 1, '真的'))
    second = label(0, 0, 'independent') + label(0, 1, '单独的') + chart
    self.source.write_bytes(workbook(('First', first), ('Second', second)))
    original = {'word': 1, 'meaning': '真的'}
    review = {'action': 'restore_boolean_lemma', 'column': 1, 'lemma': 'true', 'before_sha256': sha(original)}
    stage, manifest, report = self.read_report(columns=['word', 'meaning'], table_profile={
        'sha256': digest(self.source), 'rows': {'First!5': review}})
    self.assertEqual(validate(stage, strict=False), manifest)
    self.assertEqual(manifest['counts'], {'quarantined': 4, 'accepted': 2})
    for row, column, cache in ((1, 2, '已经计算'), (2, 1, 1), (3, 2, 42.0), (4, 2, '')):
      result = report[f'First!{row}']
      self.assertEqual(result['reason'], 'formula_not_evaluated')
      self.assertEqual(result['raw']['formula_columns'], [column])
      self.assertEqual(result['raw']['cells'][column - 1], cache)
    self.assertEqual(report['First!5']['raw'], original)
    self.assertEqual([row['lemma'] for row in records(stage/'entries.jsonl')], ['true', 'independent'])
    with self.assertRaisesRegex(ValueError, 'incomplete_conversion'):
      build(stage, self.root/'package')

  def test_cached_header_cannot_supply_column_names(self):
    self.source.write_bytes(workbook(('Vocabulary', text_formula(0, 0, 'word') + label(0, 1, 'meaning')
                                      + label(1, 0, 'sample') + label(1, 1, '样例'))))
    _, manifest, report = self.read_report()
    self.assertFalse(manifest['complete'])
    self.assertEqual(manifest['entries'], 0)
    self.assertIn('formula_header:Vocabulary!1', str(report))
    self.assertEqual(report['Vocabulary!1']['raw']['formula_columns'], [1])

  def test_review_of_a_cached_boolean_cannot_restore_a_lemma(self):
    cached = b'\x01\0\x01\0\0\0\xff\xff'
    self.source.write_bytes(workbook(('Vocabulary', formula(0, 0, cached, b'\x1d\x01') + label(0, 1, '真的'))))
    original = {'word': 1, 'meaning': '真的'}
    review = {'action': 'restore_boolean_lemma', 'column': 1, 'lemma': 'true', 'before_sha256': sha(original)}
    stage, manifest, report = self.read_report(columns=['word', 'meaning'], table_profile={
        'sha256': digest(self.source), 'rows': {'Vocabulary!1': review}})
    self.assertFalse(manifest['complete'])
    self.assertEqual(report['Vocabulary!1']['reason'], 'formula_not_evaluated')
    self.assertIn('table_review_unsupported_xls_formula:Vocabulary!1', str(report))
    with self.assertRaisesRegex(ValueError, 'table_review_report_mismatch'):
      validate(stage, strict=False)

  def test_legacy_workbook_stream_is_audited_after_eager_load(self):
    self.source.write_bytes(legacy_worksheet())
    _, manifest, report = self.read_report(columns=['word', 'meaning'])
    self.assertEqual(manifest['counts'], {'quarantined': 1})
    self.assertEqual(report['Sheet 1!1']['raw']['formula_columns'], [2])

  def test_biff4_embedded_worksheets_keep_their_distinct_locations(self):
    names = (b'First', b'Second')
    prefix = biff4_bof(0x0100) + record(0x0042, pack('<H', 1252))
    names_on_disk = [bytes([len(name)])+name for name in names]
    boundaries = b''.join(record(0x0085, name) for name in names_on_disk)
    position = len(prefix) + len(boundaries) + len(record(0x008e, pack('<I', 0)))
    sheet = legacy_worksheet()
    children = b''.join(record(0x008f, pack('<I', len(sheet))+name)+sheet for name in names_on_disk)
    self.source.write_bytes(prefix + record(0x008e, pack('<I', position)) + boundaries
                            + children + record(0x000a))
    _, manifest, report = self.read_report(columns=['word', 'meaning'])
    self.assertEqual(manifest['counts'], {'quarantined': 2})
    self.assertEqual({row: result['raw']['formula_columns'] for row, result in report.items()},
                     {'First!1': [2], 'Second!1': [2]})
