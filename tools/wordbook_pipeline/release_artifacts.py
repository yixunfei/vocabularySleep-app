"""Read retained build outputs without extracting, installing or signing them."""
import hashlib
import os
import pathlib
import stat
import unicodedata
import zipfile


BUNDLED = 'assets/en_zh_15000_wordbook.json'
APK_ASSETS = 'assets/flutter_assets/'
WINDOWS_ASSETS = 'data/flutter_assets/'


def digest(path):
  with path.open('rb') as stream:
    return hashlib.file_digest(stream, 'sha256').hexdigest()


def unique_name(name, seen, *, fold=True):
  if ('\\' in name or ':' in name or '\0' in name
      or any(part in ('', '.', '..') for part in name.split('/'))):
    raise ValueError(f'noncanonical_artifact_path: {name!r}')
  key = unicodedata.normalize('NFC', name).casefold() if fold else name
  if key in seen:
    raise ValueError(f'duplicate_artifact_path: {name!r}')
  seen.add(key)


def regular(path, *, directory=False):
  info = path.lstat()
  predicate = stat.S_ISDIR if directory else stat.S_ISREG
  if (not predicate(info.st_mode)
      or getattr(info, 'st_file_attributes', 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT):
    raise ValueError(f'artifact_contains_nonregular_path: {path}')
  return info


def android_artifact(path):
  info = regular(path)
  records = {}
  seen = set()
  seen_assets = set()
  with zipfile.ZipFile(path) as archive:
    for member in archive.infolist():
      name = member.orig_filename
      canonical = name[:-1] if member.is_dir() else name
      unique_name(canonical, seen, fold=False)
      # Android's generated native resource names are case-sensitive.
      if canonical.casefold().startswith(APK_ASSETS):
        unique_name(canonical, seen_assets)
      mode = member.external_attr >> 16
      if stat.S_IFMT(mode) not in (0, stat.S_IFDIR, stat.S_IFREG):
        raise ValueError(f'artifact_contains_nonregular_path: {name}')
      if member.is_dir() or not name.startswith(APK_ASSETS):
        continue
      with archive.open(member) as asset:
        sha = hashlib.file_digest(asset, 'sha256').hexdigest()
      records[name] = {'bytes': member.file_size, 'sha256': sha}
  sha = digest(path)
  current = regular(path)
  if (info.st_size, info.st_mtime_ns) != (current.st_size, current.st_mtime_ns):
    raise ValueError('android_artifact_changed_while_reading')
  return {'sha256': sha, 'bytes': info.st_size, 'zip_members': len(seen), 'files': records}


def windows_artifact(root):
  regular(root, directory=True)
  records = {}
  seen = set()

  def walk_error(error):
    raise error

  for parent, dirs, names in os.walk(root, onerror=walk_error, followlinks=False):
    for name in dirs + names:
      path = pathlib.Path(parent) / name
      relative = path.relative_to(root).as_posix()
      unique_name(relative, seen)
      if name in dirs:
        regular(path, directory=True)
        continue
      info = regular(path)
      sha = digest(path)
      current = regular(path)
      if (info.st_size, info.st_mtime_ns) != (current.st_size, current.st_mtime_ns):
        raise ValueError(f'windows_artifact_changed_while_reading: {relative}')
      records[relative] = {'bytes': info.st_size, 'sha256': sha}
  return {'files': records}


def compare_artifact(platform, observed, locked, bundled):
  prefix = {'android': APK_ASSETS, 'windows': WINDOWS_ASSETS}[platform]
  remaining = {k: value for k, value in observed.items() if k != 'files'}
  envelope_matches = remaining == {k: value for k, value in locked.items() if k != 'files'}
  actual = observed['files']
  expected = locked['files']
  added = sorted(actual.keys() - expected.keys())
  missing = sorted(expected.keys() - actual.keys())
  changed = sorted(key for key in actual.keys() & expected.keys() if actual[key] != expected[key])
  baseline = actual.get(prefix + BUNDLED)
  baseline_matches = baseline == {k: bundled[k] for k in ('bytes', 'sha256')}
  return {
    'status': 'retained_artifact_matches' if (
      envelope_matches and baseline_matches and not (added or missing or changed)
    ) else 'boundary_mismatch',
    'identity': remaining,
    'files_observed': len(actual),
    'flutter_assets_observed': sum(path.startswith(prefix) for path in actual),
    'bundled_wordbook': baseline,
    'bundled_wordbook_matches_inventory': baseline_matches,
    'added': added,
    'missing': missing,
    'changed': changed,
  }
