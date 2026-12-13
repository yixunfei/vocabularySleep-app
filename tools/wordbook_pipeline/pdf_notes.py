"""Locate vocabulary sections and marked headwords in the locked third-volume notes."""
import re


LESSON = re.compile(r'新概念3册完整讲义 Lesson (\d{2})')
VOCABULARY = {'词汇', '词汇讲解'}
NEXT_SECTION = {'课文', '课文讲解', '课后', '课后答案'}
SECTION_NAMES = VOCABULARY | NEXT_SECTION
NUMBERED = re.compile(r'^\d+\.\s*')
BULLET = re.compile(r'^[•⚫●]\s*')
IPA = r"\[[a-z\u00c0-\u036fθ'’‘:.,\s()\-]+\]"
HEADLINE = re.compile(fr'(?P<head>.+?)\s*(?P<ipa>{IPA}(?:\s*/\s*{IPA})*)\s*(?P<gloss>.*)')
LEMMA = re.compile(r"[A-Za-zÀ-ÖØ-öø-ÿ][A-Za-zÀ-ÖØ-öø-ÿ.'’ -]*")
HAN = re.compile(r'[\u3400-\u9fff]')
CONTINUED_GLOSS = re.compile(r'^(?:adj|adv|n|v|vt|vi|prep|conj|pron|int|pl)\.\s*')


def outline_destinations(reader, nodes):
  for node in nodes:
    if isinstance(node, list):
      yield from outline_destinations(reader, node)
    elif LESSON.fullmatch(node.title) or node.title in SECTION_NAMES:
      page = reader.get_destination_page_number(node)
      if page is None or page < 0:
        raise ValueError('notes_outline_without_destination')
      yield node.title, page + 1


def lesson_ranges(destinations, page_count, expected_lessons):
  starts = []
  for title, page in destinations:
    match = LESSON.fullmatch(title)
    if match:
      starts.append((int(match[1]), page, []))
    elif not starts:
      raise ValueError('notes_section_before_first_lesson')
    else:
      starts[-1][2].append((title, page))
  if [n for n, _, _ in starts] != list(range(1, expected_lessons + 1)):
    raise ValueError('notes_lesson_outline_coverage')
  ends = [start for _, start, _ in starts[1:]] + [page_count + 1]
  for (lesson, start, headings), end in zip(starts, ends):
    if not 1 <= start < end <= page_count + 1:
      raise ValueError('notes_lesson_outline_order')
    if any(not start <= page < end for _, page in headings):
      raise ValueError('notes_heading_outside_lesson')
    yield lesson, start, end, headings


def section_boundaries(printed, bookmarks):
  starts = [i for i, (title, _) in enumerate(printed) if title in VOCABULARY]
  if len(starts) != 1:
    raise ValueError('notes_vocabulary_heading_count')
  start = starts[0]
  end = next((heading for heading in printed[start + 1:] if heading[0] in NEXT_SECTION), None)
  if end is None:
    raise ValueError('notes_vocabulary_without_end')
  if any(heading not in printed for heading in bookmarks):
    raise ValueError('notes_heading_bookmark_disagrees')
  return printed[start], end


def located_heading(rows, title):
  matches = [i for i, row in enumerate(rows) if row['raw_text'].strip() == title]
  if len(matches) != 1:
    raise ValueError('notes_heading_layout_mismatch')
  return matches[0]


def primary_row(lesson, raw_text):
  line = raw_text.strip()
  mark = NUMBERED.match(line) if lesson in (3, 4) else BULLET.match(line)
  if (lesson in (3, 4) or lesson >= 6) and mark is None:
    return 'supporting_text', None
  if mark:
    line = line[mark.end():]
  match = HEADLINE.fullmatch(line)
  if match is None:
    return ('marked_unparsed' if mark else 'supporting_text'), None
  head = ' '.join(match['head'].split())
  # The first numbered heading on Lesson 3 prints these two spellings side by side.
  alternatives = ['archaeologist', 'archeologist'] if head == 'archaeologist archeologist' else [
    part.strip() for part in head.split('/')
  ]
  if any(not LEMMA.fullmatch(part) for part in alternatives):
    return ('marked_unparsed' if mark else 'supporting_text'), None
  gloss = match['gloss'].strip()
  return 'headword', {'lemmas': alternatives, 'pronunciations': re.findall(IPA, match['ipa']),
                      'gloss': gloss if HAN.search(gloss) else None, 'status': 'unreviewed'}


def classify_rows(lesson, rows):
  for i, row in enumerate(rows):
    kind, candidate = primary_row(lesson, row['raw_text'])
    if candidate is not None:
      candidate['gloss_location'] = location(row) if candidate['gloss'] else None
      following = rows[i + 1] if i + 1 < len(rows) else None
      if not candidate['gloss'] and following is not None:
        text = following['raw_text'].strip()
        if CONTINUED_GLOSS.match(text) and HAN.search(text):
          candidate.update(gloss=text, gloss_location=location(following))
    yield dict(row, kind=kind, candidate=candidate)


def location(row):
  return {key: row[key] for key in ('page', 'line', 'bbox')}
