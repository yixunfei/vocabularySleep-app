"""Resigned corruption must fail semantic checks, not only byte hashes."""
import json
import hashlib
import pathlib
import sys
import tempfile
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1]))
from inventory import digest
from model import uid, sha, validate_entry
from package import build, verify
from pipeline import convert, records, validate, write_json

class ValidationTests(unittest.TestCase):
  def setUp(self):
    self.temp = tempfile.TemporaryDirectory()
    self.root = pathlib.Path(self.temp.name)
    self.stage = self.root / 'stage'
    self.source = self.root / 'source.json'
    write_json(self.source, {'entries': [{'word': 'cat', 'meaning': '猫'}]})
    convert(self.source, self.stage, 'test')

  def tearDown(self): self.temp.cleanup()

  def resign(self, name, rows):
    path = self.stage / name
    path.write_text(''.join(json.dumps(r) + '\n' for r in rows), encoding='utf-8')
    m = json.loads((self.stage / 'manifest.json').read_text(encoding='utf-8'))
    for f in m['files']:
      if f['path'] == name: f.update(sha256=digest(path), bytes=path.stat().st_size)
    write_json(self.stage / 'manifest.json', m)

  def test_package_envelope_rejected(self):
    for key, value in [('release_allowed', True), ('extra', 1), ('entries', True), ('schema', 'pipeline.v3')]:
      with self.subTest(key=key):
        package = self.root / key
        build(self.stage, package)
        m = json.loads((package / 'manifest.json').read_text(encoding='utf-8'))
        m[key] = value
        write_json(package / 'manifest.json', m)
        with self.assertRaises(ValueError): verify(package)

  def test_media_requires_matching_explicit_payloads(self):
    payload = b'offline package attachment'
    digest_value = hashlib.sha256(payload).hexdigest()
    name = f'media-{digest_value}.bin'
    reference = {'type': 'file', 'source': f'package-media:{name}'}
    write_json(self.source, {'entries': [
        {'word': 'cat', 'meaning': '猫', 'media': [reference]},
        {'word': 'dog', 'meaning': '狗', 'media': [reference]},
    ]})
    stage = self.root / 'media-stage'
    convert(self.source, stage, 'test-media')
    with self.assertRaisesRegex(ValueError, 'explicit_root'):
      build(stage, self.root / 'unclaimed')
    media_root = self.root / 'attachments'
    media_root.mkdir()
    (media_root / name).write_bytes(payload)
    first, second = self.root / 'media1', self.root / 'media2'
    build(stage, first, media_root=media_root)
    build(stage, second, media_root=media_root)
    manifest = json.loads((first / 'manifest.json').read_bytes())
    self.assertEqual(manifest['schema'], 'pipeline.v2.1')
    self.assertEqual([row['path'] for row in manifest['files'] if row['kind'] == 'media'], [name])
    self.assertEqual({p.name: digest(p) for p in first.iterdir()},
                     {p.name: digest(p) for p in second.iterdir()})
    (first / name).write_bytes(payload[::-1])
    with self.assertRaisesRegex(ValueError, 'media_file_integrity'):
      verify(first)

  def test_item_types_and_provenance(self):
    original = next(records(self.stage / 'items.jsonl'))
    for changes in [{'ordinal': True}, {'ordinal': 0}, {'item_id': 'bad'}, {'extra': 1},
                    {'source_ref': dict(original['source_ref'], sha256='0' * 64)}]:
      with self.subTest(changes=changes):
        self.resign('items.jsonl', [dict(original, **changes)])
        with self.assertRaises(ValueError): validate(self.stage)

  def test_report_must_reference_real_output(self):
    r = next(records(self.stage / 'report.jsonl'))
    for changes in [{'entry_id': uid('wrong')}, {'item_id': uid('wrong')},
                    {'location': '/wrong'}, {'ordinal': 2}, {'source_sha256': '0' * 64}]:
      with self.subTest(changes=changes):
        self.resign('report.jsonl', [dict(r, **changes)])
        with self.assertRaises(ValueError): validate(self.stage)

  def test_registry_collision_and_bad_version(self):
    reg = json.loads((self.stage / 'identity_registry.json').read_text(encoding='utf-8'))
    eid = next(iter(reg['identities'].values()))
    for change in [dict(reg, schema='old'), dict(reg, identities={'a': eid, 'b': eid})]:
      with self.subTest(change=change):
        path = self.root / 'registry.json'
        write_json(path, change)
        with self.assertRaises(ValueError):
          convert(self.source, self.root / str(len(list(self.root.iterdir()))), 'test', registry=path)

  def test_registry_must_contain_outputs(self):
    self.resign('identity_registry.json', [{'schema': 'pipeline.v2.0', 'source_id': 'test', 'identities': {}}])
    with self.assertRaises(ValueError): validate(self.stage)

  def test_complete_flag_cannot_hide_quarantine(self):
    m = json.loads((self.stage / 'manifest.json').read_text(encoding='utf-8'))
    m['counts']['quarantined'] = 1
    write_json(self.stage / 'manifest.json', m)
    with self.assertRaises(ValueError): validate(self.stage)

  def test_invalid_explicit_ids_are_quarantined(self):
    for n, value in enumerate([True, False, '', '  ']):
      write_json(self.source, {'entries': [{'word': 'cat', 'meaning': '猫', 'id': value}]})
      m = convert(self.source, self.root / str(n), 'test')
      self.assertEqual(m['counts'], {'quarantined': 1})

  def test_invalid_sense_does_not_abort_following_rows(self):
    write_json(self.source, {'entries': [
      {'word': 'bad', 'parts_of_speech': [{'sense_groups': ['invalid']}]},
      {'word': 'badpos', 'parts_of_speech': [{'pos': 1, 'glosses': ['坏']}]},
      {'word': 'good', 'meaning': '好'}]})
    m = convert(self.source, self.root / 'mixed', 'test')
    self.assertEqual(m['counts'], {'quarantined': 2, 'accepted': 1})

  def test_resigned_empty_and_invalid_senses_rejected(self):
    e = next(records(self.stage / 'entries.jsonl'))
    for senses in [[{'glosses': []}], [None], [{'glosses': [1]}],
                   [{'glosses': [{'text': 'x', 'language': 'en'}], 'unknown': 1}]]:
      with self.subTest(senses=senses):
        changed = dict(e, senses=senses)
        changed['revision'] = sha({k: v for k, v in changed.items() if k not in ('entry_id', 'revision')})
        with self.assertRaises(ValueError): validate_entry(changed)

  def test_duplicate_content_keeps_repeated_arrangements(self):
    row = {'word': 'cat', 'meaning': '猫'}
    write_json(self.source, {'entries': [row, {'word': 'dog', 'meaning': '狗'}, row]})
    first = self.root / 'repeats'
    m = convert(self.source, first, 'test')
    self.assertEqual((m['entries'], m['items']), (2, 3))
    before = list(records(first / 'items.jsonl'))
    self.assertEqual(before[0]['entry_id'], before[2]['entry_id'])
    self.assertNotEqual(before[0]['item_id'], before[2]['item_id'])
    validate(first); build(first, self.root / 'package')
    write_json(self.source, {'entries': [row, row, {'word': 'dog', 'meaning': '狗'}]})
    after_dir = self.root / 'reordered'
    convert(self.source, after_dir, 'test', registry=first / 'identity_registry.json')
    after = list(records(after_dir / 'items.jsonl'))
    self.assertEqual(before[2]['item_id'], after[1]['item_id'])
    self.assertNotEqual(before[2]['ordinal'], after[1]['ordinal'])

  def test_header_is_reported_but_source_cannot_forge_it(self):
    source = self.root / 'source.csv'
    source.write_text('word,meaning\ncat,猫\n', encoding='utf-8')
    dest = self.root / 'csv'
    m = convert(source, dest, 'test')
    self.assertEqual(m['counts'], {'excluded': 1, 'accepted': 1})
    self.assertEqual([r['location'] for r in records(dest / 'report.jsonl')], ['records!1', 'records!2'])
    self.assertTrue(validate(dest)['complete'])
    write_json(self.source, {'entries': [{'_error': 'adapter_header'}, {'cells': ['word', 'meaning']}]})
    m = convert(self.source, self.root / 'forged', 'test')
    self.assertEqual(m['counts'], {'quarantined': 2})

if __name__ == '__main__': unittest.main()
