"""Uncompressed staging content with reversible field and value references."""

import base64
import hashlib
import json
import shutil
from collections import Counter
from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory
from uuid import UUID

from adapters import MAX_ROW
from model import dumps
from pipeline import validate, write_json
import validation

FORMAT = 'canonical-lexicon-jsonl-v1'
CONTENT = 'content.logical.jsonl'
AUDIT_FILES = ('report.jsonl', 'identity_registry.json')
HEADER_LIMIT = 32 * 1024 * 1024
ALPHABET = '0123456789abcdefghijklmnopqrstuvwxyz'
SYMBOL = '$'
ENTRY_IDENTITY_FIELDS = {'entry_id', 'revision'}
ENCODER = json.JSONEncoder(
  ensure_ascii=False, sort_keys=True, separators=(',', ':'), allow_nan=False,
)


def _code(number):
  digits = ALPHABET[number % 36]
  while number >= 36:
    number //= 36
    digits = ALPHABET[number % 36] + digits
  return digits


def _short_id(value):
  uuid = UUID(value)
  if str(uuid) != value:
    return value
  return base64.urlsafe_b64encode(uuid.bytes).decode('ascii').rstrip('=')


def _full_id(value):
  if not isinstance(value, str):
    raise ValueError('invalid_logical_id')
  if len(value) != 22:
    validation.identity(value)
    return value
  expanded = str(UUID(bytes=base64.b64decode(value + '==', altchars=b'-_', validate=True)))
  if _short_id(expanded) != value:
    raise ValueError('invalid_logical_id')
  return expanded


def _line(value):
  return dumps(value).encode('utf-8') + b'\n'


def _read(stream, limit=MAX_ROW):
  raw = stream.readline(limit + 1)
  if not raw or len(raw) > limit:
    raise ValueError('logical_line_missing_or_oversize')
  row = json.loads(raw)
  if _line(row) != raw:
    raise ValueError('noncanonical_logical_jsonl')
  return row


def _rows(path):
  with path.open('rb') as stream:
    while stream.peek(1):
      yield _read(stream)


def _details(entry):
  return {key: value for key, value in entry.items() if key not in ENTRY_IDENTITY_FIELDS}


def _count(value, fields, texts):
  if isinstance(value, dict):
    fields.update(value.keys())
    for child in value.values():
      _count(child, fields, texts)
  elif isinstance(value, list):
    for child in value:
      _count(child, fields, texts)
  elif isinstance(value, str):
    texts[value] += 1


def _lexicon(path):
  fields, texts = Counter(), Counter()
  for entry in _rows(path):
    _count(_details(entry), fields, texts)
  field_names = sorted(fields, key=lambda key: (-fields[key], key))
  sizes = {value: len(dumps(value).encode('utf-8')) for value, n in texts.items() if n > 1}
  ranked = sorted(sizes, key=lambda value: (-(sizes[value] - 6) * (texts[value] - 1), value))
  values = {}
  for value in ranked:
    reference = SYMBOL + _code(len(values))
    size = sizes[value]
    if (size - len(reference) - 2) * texts[value] > size + 1:
      values[value] = reference
  return field_names, values


def _encode(value, fields, values):
  if isinstance(value, dict):
    return {fields[key]: _encode(child, fields, values) for key, child in value.items()}
  if isinstance(value, list):
    return [_encode(child, fields, values) for child in value]
  if isinstance(value, str):
    return values.get(value, SYMBOL + value if value.startswith(SYMBOL) else value)
  return value


def _decode(value, fields, values):
  if isinstance(value, dict):
    return {fields[key]: _decode(child, fields, values) for key, child in value.items()}
  if isinstance(value, list):
    return [_decode(child, fields, values) for child in value]
  if isinstance(value, str) and value.startswith(SYMBOL):
    return value[1:] if value.startswith(SYMBOL * 2) else values[value]
  return value


def _limited_row(value):
  # Check expanded size while writing JSON. Many short references can expand
  # to the same long string, so a limit on the encoded row alone is insufficient.
  output = bytearray()
  for part in ENCODER.iterencode(value):
    output.extend(part.encode('utf-8'))
    if len(output) >= MAX_ROW:
      raise ValueError('logical_decoded_row_size_limit')
  return output


def _write_content(source, target, manifest):
  files = source / 'entries.jsonl'
  field_names, values = _lexicon(files)
  fields = {name: _code(i) for i, name in enumerate(field_names)}
  header = _line([FORMAT, manifest, field_names, list(values)])
  if len(header) > HEADER_LIMIT:
    raise ValueError('logical_header_size_limit')
  indices = {}
  with target.open('wb') as stream:
    stream.write(header)
    for index, entry in enumerate(_rows(files)):
      indices[entry['entry_id']] = index
      stream.write(_line([_short_id(entry['entry_id']), _encode(_details(entry), fields, values)]))
    for item in _rows(source / 'items.jsonl'):
      stream.write(_line([
        _short_id(item['item_id']), indices[item['entry_id']], item['ordinal'],
        item['source_ref']['location'],
      ]))


def _read_header(stream):
  codec, manifest, keys, texts = _read(stream, HEADER_LIMIT)
  if codec != FORMAT:
    raise ValueError('unsupported_logical_format')
  validation.manifest(manifest)
  for lexicon in (keys, texts):
    if not isinstance(lexicon, list) or any(not isinstance(value, str) for value in lexicon):
      raise ValueError('invalid_logical_lexicon')
    if len(set(lexicon)) != len(lexicon):
      raise ValueError('duplicate_logical_symbol')
  return manifest, {_code(i): key for i, key in enumerate(keys)}, {
    SYMBOL + _code(i): value for i, value in enumerate(texts)
  }


def _restore_content(source, target):
  with (source / CONTENT).open('rb') as stream:
    manifest, fields, values = _read_header(stream)
    entries = []
    with (target / 'entries.jsonl').open('wb') as out:
      for _ in range(manifest['entries']):
        key, encoded = _read(stream)
        identity = _full_id(key)
        detail = _decode(encoded, fields, values)
        if not isinstance(detail, dict) or ENTRY_IDENTITY_FIELDS.intersection(detail):
          raise ValueError('invalid_logical_entry')
        revision = hashlib.sha256(_limited_row(detail)).hexdigest()
        out.write(_limited_row(dict(detail, entry_id=identity, revision=revision)) + b'\n')
        entries.append(identity)
    common_ref = {key: manifest['source'][key] for key in ('sha256', 'source_id')}
    with (target / 'items.jsonl').open('wb') as out:
      for _ in range(manifest['items']):
        key, index, ordinal, location = _read(stream)
        if type(index) is not int or not 0 <= index < len(entries):
          raise ValueError('invalid_logical_entry_reference')
        out.write(_limited_row(dict(
          item_id=_full_id(key), book_id=manifest['book']['book_id'],
          entry_id=entries[index], ordinal=ordinal,
          source_ref=dict(common_ref, location=location),
        )) + b'\n')
    if stream.read(1):
      raise ValueError('unexpected_logical_rows')
  write_json(target / 'manifest.json', manifest)
  return manifest


def _copy_audit(source, target):
  for name in AUDIT_FILES:
    shutil.copyfile(source / name, target / name)


@contextmanager
def _new_output(path):
  out = Path(path)
  if out.exists() or out.is_symlink():
    raise FileExistsError(out)
  out.parent.mkdir(parents=True, exist_ok=True)
  with TemporaryDirectory(prefix='.wordbook-logical-', dir=out.parent) as work:
    stage = Path(work) / 'output'
    stage.mkdir()
    yield stage
    if out.exists() or out.is_symlink():
      raise FileExistsError(out)
    stage.rename(out)


def compact(source, out):
  source = Path(source)
  manifest = validate(source, strict=False)
  with _new_output(out) as target:
    _write_content(source, target / CONTENT, manifest)
    _copy_audit(source, target)
    with TemporaryDirectory(dir=target.parent) as proof:
      _restore_content(target, Path(proof))
      _copy_audit(target, Path(proof))
      validate(proof, strict=False)
  return dict(entries=manifest['entries'], items=manifest['items'],
              bytes=(Path(out) / CONTENT).stat().st_size, codec=FORMAT)


def expand(source, out):
  source = Path(source)
  with _new_output(out) as target:
    manifest = _restore_content(source, target)
    _copy_audit(source, target)
    validate(target, strict=False)
  return dict(entries=manifest['entries'], items=manifest['items'], codec=FORMAT)
