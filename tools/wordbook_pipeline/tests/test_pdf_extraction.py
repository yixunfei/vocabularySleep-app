"""Run with bundled PDF runtime; optional in the core converter venv."""
import hashlib
import importlib.util
import json
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
PDF_AVAILABLE = all(importlib.util.find_spec(name) for name in ('pdfplumber', 'reportlab'))

@unittest.skipUnless(PDF_AVAILABLE, 'Requires bundled PDF runtime')
class PdfExtractionTests(unittest.TestCase):
  def test_numbered_four_column_candidate(self):
    from extract_pdf import candidate
    self.assertEqual(candidate('| 1 | bullet train | /sound/ | 高铁 |')['lemma'], 'bullet train')
    self.assertEqual(candidate('| 1 | bullet train | /sound/ | 高铁 |')['source_number'], 1)
    self.assertIsNone(candidate('| 序号 | 单词 | 音标 | 释义 |'))

  def test_rotated_text_retained_and_blank_page_flagged(self):
    from extract_pdf import extract
    from reportlab.pdfgen import canvas
    with tempfile.TemporaryDirectory() as tmp:
      root = pathlib.Path(tmp); source = root/'test.pdf'
      c = canvas.Canvas(str(source))
      c.drawString(50, 700, '| bullet train | sound | translation |')
      c.saveState(); c.translate(170, 695); c.rotate(35)
      c.drawString(0, 0, 'WATERMARK'); c.restoreState()
      c.showPage(); c.showPage(); c.save()
      data = source.read_bytes()
      blob = hashlib.sha1(b'blob '+str(len(data)).encode()+b'\0'+data).hexdigest()
      output = root/'pages.jsonl'
      result = extract(source, output, {'sha':blob, 'path':'test.pdf'})
      pages = [json.loads(line) for line in output.read_text(encoding='utf-8').splitlines()]
      self.assertEqual(result['pages'], 2)
      self.assertEqual(result['ocr_pages'], [2])
      self.assertTrue(pages[0]['rotated_characters'])
      candidates = [r['candidate_entry'] for r in pages[0]['rows'] if r['candidate_entry']]
      self.assertEqual(candidates[0]['lemma'], 'bullet train')
      self.assertEqual(candidates[0]['status'], 'unreviewed')
      self.assertIsNone(pages[0]['confidence'])
      self.assertTrue(result['source_unchanged'])

if __name__=='__main__': unittest.main()
