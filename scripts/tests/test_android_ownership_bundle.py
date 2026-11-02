from pathlib import Path
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from android_ownership_bundle import extract_bundle, staged_bundle


class OwnershipBundleTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.apk = self.root / 'contender.apk'
        self.source = self.root / 'source'
        self.target = self.root / 'android/app/src/debug/assets/ownership_flutter_assets'

    def make_apk(self, extra=None):
        with zipfile.ZipFile(self.apk, 'w') as archive:
            archive.writestr('assets/flutter_assets/kernel_blob.bin', b'kernel')
            archive.writestr('assets/flutter_assets/assets/test.json', b'{}')
            archive.writestr('classes.dex', b'not an asset')
            if extra:
                archive.writestr(extra, b'extra')

    def test_extracts_only_assets_and_removes_owned_staging_after_failure(self):
        self.make_apk()
        extract_bundle(self.apk, self.source)
        self.assertFalse((self.source / 'classes.dex').exists())
        with self.assertRaisesRegex(ValueError, 'build failed'):
            with staged_bundle(self.root, self.source):
                self.assertEqual((self.target / 'kernel_blob.bin').read_bytes(), b'kernel')
                raise ValueError('build failed')
        self.assertFalse(self.target.exists())
        self.assertTrue(self.source.exists())

    def test_unsafe_zip_paths_are_rejected_before_extracting(self):
        for path in ['../outside', '/absolute', 'C:/outside', 'a\\outside']:
            self.make_apk('assets/flutter_assets/' + path)
            if '\\' in path:
                # Windows ZipInfo normalizes separators while writing; patch
                # the raw local and central names to emulate an external ZIP.
                self.apk.write_bytes(self.apk.read_bytes().replace(
                    b'assets/flutter_assets/a/outside', b'assets/flutter_assets/a\\outside'))
            with self.subTest(path=path), self.assertRaises(RuntimeError):
                extract_bundle(self.apk, self.source)
            self.assertFalse(self.source.exists())

    def test_case_collisions_are_rejected(self):
        self.make_apk('assets/flutter_assets/KERNEL_BLOB.BIN')
        with self.assertRaises(RuntimeError):
            extract_bundle(self.apk, self.source)
        self.assertFalse(self.source.exists())

    def test_missing_kernel_is_rejected(self):
        with zipfile.ZipFile(self.apk, 'w') as archive:
            archive.writestr('classes.dex', b'dex')
        with self.assertRaises(RuntimeError):
            extract_bundle(self.apk, self.source)

    def test_existing_target_is_preserved(self):
        self.target.mkdir(parents=True)
        (self.target / 'user').write_text('keep')
        with self.assertRaises(RuntimeError):
            with staged_bundle(self.root, self.source):
                self.fail('Unexpected entry')
        self.assertEqual((self.target / 'user').read_text(), 'keep')

    def test_external_changes_are_preserved(self):
        self.make_apk()
        extract_bundle(self.apk, self.source)
        with self.assertRaisesRegex(RuntimeError, 'changed externally'):
            with staged_bundle(self.root, self.source):
                (self.target / 'user-empty-directory').mkdir()
        self.assertTrue((self.target / 'user-empty-directory').is_dir())
        self.assertTrue((self.target / 'kernel_blob.bin').exists())
