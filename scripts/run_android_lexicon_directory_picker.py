"""Exercise DocumentsUI and verify the resulting book in an offline Android AVD."""

import argparse
import re
import time
from pathlib import Path
from xml.etree import ElementTree

from run_android_lexicon_directory_update_recovery import (
    assert_pid, await_marker, capture, sidecars, start as start_update,
)
from run_lexicon_directory_update_recovery import stop_test_tree
from local_capacity_android import APP, PRIVATE, Device, package_files, relative_path, scope, stopped, write
from local_directory_android import stage
from verify_directory_version import BOOK, digest, read, verify_closed


SHARED = '/sdcard/Documents'
VALID = 'LexiconValid'
INVALID = 'LexiconInvalid'
MOVED = 'LexiconPickerMoved'


def prepare(device, args):
    for name in (VALID, INVALID, MOVED):
        status = device.read('shell', f'test ! -e {SHARED}/{name} && echo absent')
        if status != 'absent':
            raise ValueError('use fresh shared folders on a dedicated emulator')
    device.read('shell', 'mkdir', '-p', f'{SHARED}/{VALID}', f'{SHARED}/{INVALID}')
    device.private('mkdir', '-p', PRIVATE)
    rows = {}
    for label, fixture in (('old', args.baseline), ('new', args.catalog)):
        row = next(row for row in read(fixture)['books'] if row['bookId'] == BOOK)
        directory = fixture.parent / relative_path(row['package'])
        stage(device, scope(f'dircrash{label}'), fixture, digest(fixture),
              {BOOK: (row, directory)}, args.out / f'staged-{label}.json')
        rows[label] = row
    expected = {}
    selected = args.catalog.parent / relative_path(rows['new']['package'])
    for name in package_files(args.catalog, rows['new']):
        host = selected / name
        remote = f'{SHARED}/{VALID}/{name}'
        device.read('push', str(host), remote)
        actual, _ = device.read('shell', 'sha256sum', remote).split(maxsplit=1)
        assert actual == digest(host)
        expected[name] = actual
    invalid = args.out / 'invalid-manifest.json'
    invalid.write_text('{"files":[]}', encoding='utf-8')
    device.read('push', str(invalid), f'{SHARED}/{INVALID}/manifest.json')
    device.read('push', str(invalid), f'{SHARED}/{VALID}/ignored.txt')
    return rows, expected


class DocumentsUi:
    def __init__(self, device, output):
        self.device = device
        self.output = output
        self.remote = '/data/local/tmp/lexicon-picker-window.xml'
        self.sequence = 0

    def wait_for(self, matches):
        deadline = time.monotonic() + 30
        last = ''
        while time.monotonic() < deadline:
            try:
                self.device.read('shell', 'uiautomator', 'dump', self.remote)
                last = self.device.read('exec-out', 'cat', self.remote)
                nodes = list(ElementTree.fromstring(last).iter('node'))
            except (OSError, ElementTree.ParseError):
                time.sleep(.3)
                continue
            node = next((item for item in nodes if matches(item.attrib)), None)
            if node is not None:
                return node.attrib, last
        self.save('unmatched', last)
        raise TimeoutError('Android DocumentsUI element was unavailable; inspect window XML')

    def save(self, label, xml):
        self.sequence += 1
        (self.output / f'window-{self.sequence:02d}-{label}.xml').write_text(xml, encoding='utf-8')

    def tap_node(self, label, node, xml):
        self.save(label, xml)
        x1, y1, x2, y2 = map(int, re.findall(r'\d+', node['bounds']))
        sent = time.monotonic_ns()
        self.device.read('shell', 'input', 'tap', str((x1+x2)//2), str((y1+y2)//2))
        return sent

    def tap(self, label, matches):
        return self.tap_node(label, *self.wait_for(matches))

    @staticmethod
    def documents(node):
        return 'documentsui' in node['package']

    def cancel(self):
        _, xml = self.wait_for(self.documents)
        self.save('before-cancel', xml)
        deadline = time.monotonic() + 30
        picker = None
        while time.monotonic() < deadline:
            windows = self.device.read('shell', 'dumpsys', 'window')
            focus = next((line for line in windows.splitlines() if 'mCurrentFocus=' in line), '')
            if self.documents({'package': focus}):
                window = focus.split('Window{', 1)[-1].split()[0]
                if picker is not None and window != picker:
                    return
                picker = window
                self.device.read('shell', 'input', 'keyevent', 'KEYCODE_BACK')
            elif APP in focus:
                return
            time.sleep(.35)
        raise TimeoutError('Android DocumentsUI did not return to the test app')

    def open_documents(self):
        def is_documents(node):
            return self.documents(node) and node['text'] == 'Documents'

        node, xml = self.wait_for(
            lambda n: is_documents(n) or
            (self.documents(n) and n['content-desc'] == 'Show roots')
        )
        if not is_documents(node):
            self.tap_node('roots', node, xml)
            model = self.device.read('shell', 'getprop', 'ro.product.model')
            self.tap('internal', lambda n: self.documents(n) and n['text'] in (model, 'Internal storage'))
            node, xml = self.wait_for(is_documents)
        self.tap_node('documents', node, xml)

    def choose(self, folder):
        self.open_documents()
        for segment in folder.split('/'):
            self.tap(segment, lambda n: self.documents(n) and n['text'] == segment)
        self.tap('use-folder', lambda n: self.documents(n) and n['text'].casefold() == 'use this folder')
        return self.tap('allow', lambda n: self.documents(n) and n['text'].casefold() == 'allow')


def exercise(device, args, target):
    ui = DocumentsUi(device, args.out)
    for phase in ('android-picker', 'reopen'):
        label = 'install' if phase == 'android-picker' else phase
        with (args.out / f'{label}.log').open('x', encoding='utf-8') as log:
            app = start_update(args, target, phase, log)
            try:
                if phase == 'android-picker':
                    def ready(name):
                        probe = await_marker(device, target, f'android-picker-{name}.json', app)
                        assert_pid(device, target, probe['pid'])

                    ready('cancel')
                    ui.cancel()
                    ready('invalid')
                    ui.choose(INVALID)
                    ready('valid')
                    ui.choose(VALID)
                    ready('preview')
                    assert not device.private('ls', '-A', 'cache/lexicon-package-picker')
                    device.read('shell', 'mv', f'{SHARED}/{VALID}', f'{SHARED}/{MOVED}')
                    assert device.read('shell', f'test ! -e {SHARED}/{VALID} && echo absent') == 'absent'
                    device.private('touch', f'{target}/android-picker-source-removed')
                assert app.wait(timeout=420) == 0
            finally:
                stop_test_tree(app)
        device.read('shell', 'am', 'force-stop', APP)
        stopped(device)
        print(f'Completed Android {phase}', flush=True)


def main():
    if not __debug__:
        raise RuntimeError('verification requires assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb', 'flutter', 'out', 'baseline', 'catalog'):
        parser.add_argument(f'--{key}', required=True, type=lambda value: Path(value).resolve())
    parser.add_argument('--device', required=True)
    parser.add_argument('--avd', required=True)
    args = parser.parse_args()
    args.out.mkdir()
    device = Device(args.adb, args.device, args.avd)
    rows, selected = prepare(device, args)
    target = scope('dirpickapp')
    device.private('mkdir', target)
    device.private('touch', f'{target}/.practice-process-test')
    exercise(device, args, target)
    assert not sidecars(device, target)
    names = ['directory-update-install.json', 'directory-update-reopen.json', 'support/vocabulary.db']
    for label, fixture in (('old', args.baseline), ('new', args.catalog)):
        row = rows[label]
        prefix = f"content/versions/{BOOK}/{row['packageSha256']}"
        names.extend(f'{prefix}/{name}' for name in package_files(fixture, row))
    closed = args.out / 'closed'
    captured = capture(device, target, names, closed)
    result = verify_closed(closed, args.out, 'android', args.baseline, args.catalog)
    assert result['runs'][0]['entryPoint'] == 'android-system-directory-picker'
    result.update(
        device=dict(serial=args.device, avd=args.avd, physicalAndroidDevice=False,
                    sdk=device.read('shell', 'getprop', 'ro.build.version.sdk'),
                    abi=device.read('shell', 'getprop', 'ro.product.cpu.abi')),
        picker=dict(cancelled=True, invalidManifestRejected=True, nativeCacheReleased=True,
                    sourceMovedBeforeConfirm=True, selectedPayloadSha256=selected,
                    windowsSha256={path.name: digest(path) for path in sorted(args.out.glob('window-*.xml'))}),
        closedFilesSha256=captured,
    )
    write(args.out / 'evidence.json', result)


if __name__ == '__main__':
    main()
