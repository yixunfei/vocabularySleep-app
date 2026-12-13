"""Build deterministic package fixtures for isolated native acceptance."""

import argparse
import hashlib
import json
import math
import pathlib
import struct
import sys
import wave
import zlib

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[1] / 'tools/wordbook_pipeline'))
from package import build
from pipeline import convert, write_json


def image():
  def chunk(kind, payload):
    return struct.pack('>I', len(payload)) + kind + payload + struct.pack('>I', zlib.crc32(kind + payload))

  row = b'\0' + b'\x15\x8e\x75' * 16
  return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 16, 16, 8, 2, 0, 0, 0))
          + chunk(b'IDAT', zlib.compress(row * 16)) + chunk(b'IEND', b''))


def attachment(root, kind, suffix, payload, label):
  sha = hashlib.sha256(payload).hexdigest()
  name = f'media-{sha}.{suffix}'
  (root / name).write_bytes(payload)
  return dict(type=kind, source=f'package-media:{name}', label=label)


def main(output):
  output.mkdir()
  media = output / 'attachments'
  media.mkdir()
  tone = output / 'tone.wav'
  frequency, sample_rate = 440, 16000
  with wave.open(str(tone), 'wb') as audio:
    audio.setparams((1, 2, sample_rate, 0, 'NONE', 'not compressed'))
    audio.writeframes(b''.join(struct.pack('<h', int(3000*math.sin(2*math.pi*frequency*i/sample_rate)))
                               for i in range(sample_rate*3)))
  source = output / 'source.json'
  write_json(source, {'entries': [{'word': 'gift', 'meaning': '礼物', 'media': [
      attachment(media, 'image', 'png', image(), 'Fixture image'),
      attachment(media, 'audio', 'wav', tone.read_bytes(), 'Fixture audio'),
  ]}]})
  convert(source, output / 'stage', 'p4.media-fixture')
  build(output / 'stage', output / 'package', media_root=media)
  baseline = output / 'baseline.json'
  write_json(baseline, {'entries': [{'word': 'gift', 'meaning': '礼物'}]})
  convert(baseline, output / 'baseline-stage', 'p4.media-fixture',
          registry=output / 'stage' / 'identity_registry.json')
  build(output / 'baseline-stage', output / 'baseline')


def large_media(output):
  output.mkdir()
  media = output / 'inputs'
  media.mkdir()

  def write_member(label, kib):
    block = hashlib.shake_256(label.encode()).digest(min(kib, 128) * 1024)
    count = kib * 1024 // len(block)
    digest = hashlib.sha256()
    temporary = media / f'{label}.pending'
    with temporary.open('xb') as stream:
      for _ in range(count):
        stream.write(block)
        digest.update(block)
    name = f'media-{digest.hexdigest()}.bin'
    temporary.rename(media / name)
    return {'type': 'file', 'source': f'package-media:{name}'}

  rows = [{'word': 'plain', 'meaning': '释义'},
          {'word': 'attached', 'meaning': '释义', 'media': [write_member('attached', 4)]}]
  rows.extend({'word': f'large-{i}', 'meaning': '释义',
               'media': [write_member(f'large-{i}', 48 * 1024)]}
              for i in range(8))
  source = output / 'fixture.json'
  source.write_text(json.dumps({'entries': rows}, ensure_ascii=False), encoding='utf-8')
  convert(source, output / 'staging', 'benchmark.media.48m')
  build(output / 'staging', output / 'package', media_root=media)


if __name__ == '__main__':
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument('output', type=pathlib.Path)
  parser.add_argument('--large-media', action='store_true')
  args = parser.parse_args()
  (large_media if args.large_media else main)(args.output)
