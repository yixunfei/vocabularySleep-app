"""Locate native formulas in the workbook stream decoded by pinned xlrd."""
from collections import defaultdict
from struct import unpack_from

from xlrd.biffh import XL_EOF, XL_FORMULA_OPCODES, XL_SHEETHDR, bofcodes
from xlrd.book import Book


def record_at(stream, offset, end):
  if offset < 0 or offset + 4 > end:
    raise ValueError('incomplete_biff_record')
  code, length = unpack_from('<HH', stream, offset)
  payload = offset + 4
  following = payload + length
  if following > end:
    raise ValueError('incomplete_biff_record')
  return code, payload, following


def worksheet_formulas(stream, offset, end):
  code, _, offset = record_at(stream, offset, end)
  if code not in bofcodes:
    raise ValueError('missing_biff_worksheet_start')
  rows = defaultdict(set)
  while True:
    code, payload, offset = record_at(stream, offset, end)
    if code == XL_EOF:
      return {row: sorted(columns) for row, columns in rows.items()}
    if code in bofcodes:
      # Follow xlrd's handling of embedded chart records up to their own EOF.
      while code != XL_EOF:
        code, _, offset = record_at(stream, offset, end)
    elif code in XL_FORMULA_OPCODES:
      if offset - payload < 4:
        raise ValueError('incomplete_biff_formula_address')
      row, column = unpack_from('<HH', stream, payload)
      rows[row + 1].add(column + 1)


def biff4_workbook_worksheets(stream, offset, end):
  # BIFF4 workbooks embed sheets inside the workbook stream after SHEETHDR.
  _, _, offset = record_at(stream, offset, end)
  while True:
    code, payload, offset = record_at(stream, offset, end)
    if code == XL_EOF:
      return
    if code == XL_SHEETHDR:
      if offset - payload < 4:
        raise ValueError('incomplete_biff_worksheet_header')
      length, = unpack_from('<I', stream, payload)
      following = offset + length
      if following > end:
        raise ValueError('incomplete_biff_worksheet')
      yield offset, following
      offset = following


def formula_rows(book, source):
  # xlrd retains the workbook stream with on_demand for BIFF5 and later.
  if book.biff_version >= 50:
    end = book.base + book.stream_len
    for offset in book._sh_abs_posn:
      yield worksheet_formulas(book.mem, offset, end)
    return

  # Older workbooks are loaded eagerly and xlrd has already released the stream.
  raw = Book()
  try:
    raw.biff2_8_load(filename=source)
    end = raw.base + raw.stream_len
    ranges = (biff4_workbook_worksheets(raw.mem, raw.base, end) if book.biff_version == 45
              else ((raw.base, end),))
    for offset, limit in ranges:
      yield worksheet_formulas(raw.mem, offset, limit)
  finally:
    raw.release_resources()
