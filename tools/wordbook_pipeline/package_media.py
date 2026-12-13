"""Explicit, content-addressed media members of an offline package."""

import hashlib
import pathlib
import re


SCHEMA = 'pipeline.v2.1'
PREFIX = 'package-media:'
FILE_LIMIT = 64 * 1024 * 1024
PACKAGE_LIMIT = 1024 * 1024 * 1024
FORMATS = {
    'png': ('image', 'image/png'),
    'jpg': ('image', 'image/jpeg'),
    'webp': ('image', 'image/webp'),
    'wav': ('audio', 'audio/wav'),
    'mp3': ('audio', 'audio/mpeg'),
    'ogg': ('audio', 'audio/ogg'),
    'm4a': ('audio', 'audio/mp4'),
    'mp4': ('video', 'video/mp4'),
    'webm': ('video', 'video/webm'),
    'bin': ('file', 'application/octet-stream'),
}


def parse_name(name):
  match = re.fullmatch(r'media-([0-9a-f]{64})\.([a-z0-9]+)', name)
  if not match or match[2] not in FORMATS:
    raise ValueError('invalid_media_filename')
  return match[1], FORMATS[match[2]]


def references(entry):
  extensions = entry.get('extensions', {})
  source = extensions.get('source') if isinstance(extensions, dict) else None
  fields = source.get('fields') if isinstance(source, dict) else None
  groups = [entry.get('media')]
  if isinstance(fields, list):
    groups.extend(field.get('media') for field in fields if isinstance(field, dict))
  for group in groups:
    if not isinstance(group, list):
      continue
    for ref in group:
      value = ref.get('source') if isinstance(ref, dict) else None
      if not isinstance(value, str) or not value.startswith(PREFIX):
        continue
      name = value[len(PREFIX):]
      _, (kind, mime) = parse_name(name)
      if ref.get('type') != kind or ref.get('mimeType') not in (None, mime):
        raise ValueError('invalid_media_reference_type')
      yield name


def checked_file(path, *, expected_bytes=None, target=None, limit=FILE_LIMIT):
  path = pathlib.Path(path).absolute()
  expected_hash, _ = parse_name(path.name)
  if not path.is_file() or path.resolve() != path:
    raise ValueError('unsafe_media_source')
  size = path.stat().st_size
  if not 1 <= size <= limit or (expected_bytes is not None and size != expected_bytes):
    raise ValueError('media_size_limit')
  digest = hashlib.sha256()
  copied = 0
  with path.open('rb') as stream:
    while chunk := stream.read(64 * 1024):
      copied += len(chunk)
      if copied > size:
        raise ValueError('media_size_changed')
      digest.update(chunk)
      if target is not None:
        target.write(chunk)
  if copied != size or path.stat().st_size != size or digest.hexdigest() != expected_hash:
    raise ValueError('media_file_integrity')
  return dict(path=path.name, bytes=size, sha256=expected_hash, kind='media')


def build_members(root, out, names, remaining_bytes):
  if not names or not root:
    raise ValueError('package_media_requires_explicit_root_and_references')
  for name in sorted(names):
    with (out/name).open('xb') as destination:
      member = checked_file(pathlib.Path(root)/name, target=destination,
                            limit=min(remaining_bytes, FILE_LIMIT))
      remaining_bytes -= member['bytes']
      yield member
