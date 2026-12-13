"""Apply reviewed spreadsheet decisions to the exact original typed row."""
from model import ReviewedSourceRow, sha
from validation import PLACEHOLDER_GLOSSES


def corrected_formula_fields(original, decision):
  if (original.get('_error') != 'formula_not_evaluated'
      or not isinstance(original.get('meaning'), str) or not original['meaning'].startswith('=')):
    raise ValueError('table_review_expected_formula_gloss')
  data = dict(original, meaning=decision['meaning'])
  del data['_error']
  return data


def corrected_placeholder_fields(original, decision):
  if '_error' in original or original.get('meaning') not in PLACEHOLDER_GLOSSES:
    raise ValueError('table_review_expected_placeholder_gloss')
  return dict(original, meaning=decision['meaning'])


def supplemented_empty_gloss_fields(original, decision):
  if ('_error' in original or 'glosses' in original or 'meaning' not in original
      or original['meaning'] is not None):
    raise ValueError('table_review_expected_empty_gloss')
  return dict(original, meaning=decision['meaning'])


def apply_table_review(original, fields, cells, decision, cell_kind):
  column = decision['column'] - 1
  if column >= len(cells) or sha(original) != decision['before_sha256']:
    raise ValueError('table_review_original_mismatch')
  cell = cells[column]
  kind = cell_kind(cell)
  action = decision['action']
  data = dict(original)
  if action == 'correct_placeholder_gloss':
    if (fields[column] != 'meaning' or kind not in (('xlsx', 's'), ('xlsx', 'inlineStr'))
        or cell.value != original.get('meaning')):
      raise ValueError('table_review_expected_placeholder_gloss')
    data = corrected_placeholder_fields(original, decision)
  elif action == 'supplement_empty_gloss':
    if fields[column] != 'meaning' or kind != ('xlsx', 'n') or cell.value is not None:
      raise ValueError('table_review_expected_empty_gloss')
    data = supplemented_empty_gloss_fields(original, decision)
  elif action in ('restore_literal_gloss', 'hold_formula', 'correct_formula_gloss'):
    formula_columns = [i for i, item in enumerate(cells) if cell_kind(item) == ('xlsx', 'f')]
    if (fields[column] != 'meaning' or formula_columns != [column]
        or original.get('_error') != 'formula_not_evaluated'
        or not isinstance(cell.value, str) or not cell.value.startswith('=')):
      raise ValueError('table_review_expected_formula_gloss')
    if action == 'hold_formula':
      data['_error'] = 'formula_semantic_review'
    elif action == 'correct_formula_gloss':
      data = corrected_formula_fields(original, decision)
    else:
      data['glosses'] = [{'language': decision['language'], 'text': data.pop('meaning')}]
      del data['_error']
  else:
    if fields[column] != 'word' or '_error' in original:
      raise ValueError('table_review_expected_lemma_cell')
    if action == 'restore_inline_lemma':
      if kind != ('xlsx', 'inlineStr') or cell.value is not None:
        raise ValueError('table_review_expected_empty_inline')
      if 'ipa_fix' in decision:
        old_ipa = original.get('ipa_uk')
        if not isinstance(old_ipa, str) or not old_ipa.strip() or old_ipa != original.get('ipa_us'):
          raise ValueError('table_review_expected_matching_ipa')
        data['ipa_uk'] = decision['ipa_fix']
        data['ipa_us'] = decision['ipa_fix']
    elif (kind != ('xls', 4) or cell.value not in (0, 1)
          or decision['lemma'] != ('true' if cell.value == 1 else 'false')):
      raise ValueError('table_review_expected_boolean_lemma')
    data['word'] = decision['lemma']
  return ReviewedSourceRow(data, original, {'table_review': decision})
