"""Temporarily install a second-process native entry only in a test debug APK."""
from contextlib import contextmanager
import hashlib
import json
import re


ACTIVITY = 'PracticeOwnershipContenderActivity'


@contextmanager
def ownership_fixture(project, evidence):
    manifest = project / 'android/app/src/debug/AndroidManifest.xml'
    source = project / 'android/app/src/main/kotlin/group/zn/xianyushengxi/MainActivity.kt'
    generated = project / f'android/app/src/debug/kotlin/group/zn/xianyushengxi/{ACTIVITY}.kt'
    if generated.exists():
        raise RuntimeError('Refusing an existing contender source; inspect prior fixture evidence')
    original = manifest.read_bytes()
    if ACTIVITY.encode() in original or original.count(b'</manifest>') != 1:
        raise RuntimeError('Debug manifest is not a clean fixture input')
    native = source.read_text(encoding='utf-8')
    declaration = 'class MainActivity : FlutterFragmentActivity() {'
    if native.count(declaration) != 1:
        raise RuntimeError('Production Activity declaration changed; review fixture generation')
    overrides = (declaration + '\n'
                 '    override fun getAppBundlePath(): String = "ownership_flutter_assets"\n')
    native = re.sub(r'\bMainActivity\b', ACTIVITY, native.replace(declaration, overrides))
    entry = '        super.onCreate(savedInstanceState)'
    if native.count(entry) != 1:
        raise RuntimeError('Production onCreate changed; review fixture initialization')
    native = native.replace(entry, '''        io.flutter.FlutterInjector.setInstance(
            io.flutter.FlutterInjector.Builder().setFlutterLoader(
                io.flutter.embedding.engine.loader.FlutterLoader(OwnershipFlutterJNI(),
                    java.util.concurrent.Executors.newCachedThreadPool())
            ).build()
        )
''' + entry)
    native += '''
private class OwnershipFlutterJNI : io.flutter.embedding.engine.FlutterJNI() {
    override fun init(context: android.content.Context, args: Array<String>,
        bundlePath: String?, appStoragePath: String, engineCachesPath: String,
        initTimeMillis: Long, apiLevel: Int) {
        // Debug engine selects its kernel independently from the asset bundle.
        val kernel = java.io.File.createTempFile("ownership-kernel-", ".bin", context.cacheDir)
        context.assets.open("ownership_flutter_assets/kernel_blob.bin").use { source ->
            kernel.outputStream().use { target -> source.copyTo(target) }
        }
        super.init(context, args, kernel.absolutePath, appStoragePath,
            engineCachesPath, initTimeMillis, apiLevel)
    }
}
'''
    native_bytes = native.replace('\r\n', '\n').encode('utf-8')
    addition = (f'<application><activity android:name=".{ACTIVITY}" '
                'android:exported="true" android:process=":practice_contender" '
                'android:taskAffinity="group.zn.xianyushengxi.practice_contender" '
                'android:theme="@style/LaunchTheme" /></application>\n')
    changed = original.replace(b'</manifest>', addition.encode() + b'</manifest>')
    evidence.mkdir(parents=True, exist_ok=True)
    saved = evidence / 'debug-manifest.original'
    if saved.exists():
        raise RuntimeError('Fixture evidence already exists; use a new isolated run')
    saved.write_bytes(original)
    (evidence / 'fixture.json').write_text(json.dumps({
        'manifest': str(manifest), 'generated': str(generated), 'assetBundle': 'ownership_flutter_assets',
        'originalSha256': hashlib.sha256(original).hexdigest(),
        'temporarySha256': hashlib.sha256(changed).hexdigest(),
        'generatedSha256': hashlib.sha256(native_bytes).hexdigest(),
    }, indent=2) + '\n', encoding='utf-8')
    generated.parent.mkdir(parents=True, exist_ok=True)
    generated.write_bytes(native_bytes)
    try:
        manifest.write_bytes(changed)
        yield
    finally:
        errors = []
        if manifest.read_bytes() == changed:
            manifest.write_bytes(original)
        else:
            errors.append('manifest changed externally; original retained in fixture evidence')
        if generated.exists() and generated.read_bytes() == native_bytes:
            generated.unlink()
        else:
            errors.append('generated source changed externally; preserved for inspection')
        if errors:
            raise RuntimeError('; '.join(errors))
