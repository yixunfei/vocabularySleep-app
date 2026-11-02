"""Temporary APK wiring must preserve production files and external edits."""
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from android_ownership_fixture import ACTIVITY, ownership_fixture


class OwnershipFixtureTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.project = Path(self.temp.name).resolve()
        self.evidence = self.project / 'build/run/fixture'
        self.manifest = self.project / 'android/app/src/debug/AndroidManifest.xml'
        self.manifest.parent.mkdir(parents=True)
        self.original = b'<manifest xmlns:android="http://schemas.android.com/apk/res/android">\r\n</manifest>\r\n'
        self.manifest.write_bytes(self.original)
        self.source = self.project / 'android/app/src/main/kotlin/group/zn/xianyushengxi/MainActivity.kt'
        self.source.parent.mkdir(parents=True)
        self.native = 'class MainActivity : FlutterFragmentActivity() {\n fun example() = this@MainActivity\n override fun onCreate(savedInstanceState: Bundle?) {\n        super.onCreate(savedInstanceState)\n }\n}\n'
        self.source.write_text(self.native, encoding='utf-8')
        self.generated = self.project / f'android/app/src/debug/kotlin/group/zn/xianyushengxi/{ACTIVITY}.kt'

    def test_generated_entry_has_own_process_and_restores_exact_bytes(self):
        with ownership_fixture(self.project, self.evidence):
            text = self.generated.read_text(encoding='utf-8')
            self.assertIn('ownership_flutter_assets', text)
            self.assertIn(f'this@{ACTIVITY}', text)
            self.assertIn('getAppBundlePath', text)
            self.assertIn('FlutterLoader(OwnershipFlutterJNI(),', text)
            self.assertIn('Executors.newCachedThreadPool()', text)
            self.assertIn('super.init(context, args, kernel.absolutePath', text)
            self.assertLess(text.index('FlutterInjector.setInstance'), text.index('super.onCreate'))
            self.assertIn(b'android:process=":practice_contender"', self.manifest.read_bytes())
        self.assertEqual(self.manifest.read_bytes(), self.original)
        self.assertFalse(self.generated.exists())
        self.assertEqual(self.source.read_text(encoding='utf-8'), self.native)
        self.assertEqual((self.evidence / 'debug-manifest.original').read_bytes(), self.original)

    def test_test_failure_restores_native_inputs(self):
        with self.assertRaisesRegex(ValueError, 'test failed'):
            with ownership_fixture(self.project, self.evidence):
                raise ValueError('test failed')
        self.assertEqual(self.manifest.read_bytes(), self.original)
        self.assertFalse(self.generated.exists())

    def test_existing_source_is_never_overwritten(self):
        self.generated.parent.mkdir(parents=True)
        self.generated.write_bytes(b'user data')
        with self.assertRaises(RuntimeError):
            with ownership_fixture(self.project, self.evidence):
                self.fail('Unexpected entry')
        self.assertEqual(self.generated.read_bytes(), b'user data')
        self.assertEqual(self.manifest.read_bytes(), self.original)

    def test_external_manifest_change_is_preserved_but_owned_source_removed(self):
        with self.assertRaisesRegex(RuntimeError, 'manifest changed externally'):
            with ownership_fixture(self.project, self.evidence):
                self.manifest.write_bytes(b'external edit')
        self.assertEqual(self.manifest.read_bytes(), b'external edit')
        self.assertFalse(self.generated.exists())

    def test_external_source_change_is_preserved_but_manifest_restored(self):
        with self.assertRaisesRegex(RuntimeError, 'source changed externally'):
            with ownership_fixture(self.project, self.evidence):
                self.generated.write_bytes(b'external source')
        self.assertEqual(self.generated.read_bytes(), b'external source')
        self.assertEqual(self.manifest.read_bytes(), self.original)

    def test_changed_activity_contract_is_rejected_before_writes(self):
        self.source.write_text('class OtherActivity {}', encoding='utf-8')
        with self.assertRaises(RuntimeError):
            with ownership_fixture(self.project, self.evidence):
                self.fail('Unexpected entry')
        self.assertEqual(self.manifest.read_bytes(), self.original)
        self.assertFalse(self.generated.exists())

    def test_changed_initialization_contract_is_rejected_before_writes(self):
        self.source.write_text(self.native.replace('super.onCreate', 'changed.onCreate'), encoding='utf-8')
        with self.assertRaisesRegex(RuntimeError, 'onCreate changed'):
            with ownership_fixture(self.project, self.evidence):
                self.fail('Unexpected entry')
        self.assertEqual(self.manifest.read_bytes(), self.original)
        self.assertFalse(self.generated.exists())
