"""Drive the Android audio probe using a process-scoped Windows audio observer."""

import argparse
import csv
import json
import re
import subprocess
import time
from dataclasses import dataclass
from pathlib import Path


PACKAGE = 'group.zn.xianyushengxi'
FLOOR = 0.002


@dataclass(frozen=True)
class Device:
    adb: Path
    serial: str
    avd: str
    run_id: str

    @property
    def root(self):
        return f'/data/user/0/{PACKAGE}/files/lexicon-runtime/{self.run_id}'

    def call(self, *args, check=True):
        return subprocess.run([str(self.adb), '-s', self.serial, *args],
                              check=check, capture_output=True, timeout=15)

    def assert_isolated(self):
        actual_avd = self.call('emu', 'avd', 'name').stdout.splitlines()[0].decode()
        qemu = self.call('shell', 'getprop', 'ro.kernel.qemu').stdout.strip()
        booted = self.call('shell', 'getprop', 'sys.boot_completed').stdout.strip()
        if (actual_avd, qemu, booted) != (self.avd, b'1', b'1'):
            raise RuntimeError('A booted, dedicated emulator matching --avd is required')
        if self.call('shell', 'ip', 'route').stdout.strip():
            raise RuntimeError('The Android test device has network routes')
        for name, expected in [('airplane_mode_on', b'1'), ('wifi_on', b'0'), ('mobile_data', b'0')]:
            if self.call('shell', 'settings', 'get', 'global', name).stdout.strip() != expected:
                raise RuntimeError(f'The Android test device must be offline: {name}')
        self.call('shell', 'run-as', PACKAGE, 'test', '-f', f'{self.root}/.practice-process-test')

    def ack(self, phase, label):
        self.call('shell', 'run-as', PACKAGE, 'touch', f'{self.root}/audio-{phase}/{label}.ack')

    def marker(self, phase, name, folder, seconds=17):
        def read():
            result = self.call('shell', 'run-as', PACKAGE, 'cat',
                               f'{self.root}/audio-{phase}/{name}.json', check=False)
            if result.returncode == 0 and result.stdout.strip():
                (folder / f'{name}.json').write_bytes(result.stdout)
                return json.loads(result.stdout)
            return None

        return wait_for(read, f'{phase}:{name}', seconds=seconds)

    def compare_clocks(self):
        timing = []
        for _ in range(5):
            before = time.time_ns() // 1_000_000
            guest = int(self.call('shell', 'date', '+%s%3N').stdout)
            after = time.time_ns() // 1_000_000
            timing.append({'hostBeforeMs': before, 'guestMs': guest, 'hostAfterMs': after})
        return timing


def identify_qemu(launcher_pid, device):
    # Require an immediate child of the dedicated launcher and match both AVD and port.
    script = (
        '[Console]::OutputEncoding = [Text.Encoding]::UTF8; '
        f'Get-CimInstance Win32_Process -Filter "ParentProcessId={launcher_pid}" | '
        "Where-Object Name -eq 'qemu-system-x86_64-headless.exe' | "
        'Select-Object ProcessId,CommandLine | ConvertTo-Json -Compress'
    )
    raw = subprocess.check_output(['powershell.exe', '-NoProfile', '-Command', script])
    parsed = json.loads(raw)
    children = parsed if isinstance(parsed, list) else [parsed]
    port = device.serial.removeprefix('emulator-')
    matches = [child for child in children if re.search(r'\s-port\s+' + port + r'(?:\s|$)',
                                                        child['CommandLine'])
               and re.search(r'\s-avd\s+' + re.escape(device.avd) + r'(?:\s|$)',
                             child['CommandLine'])]
    [child] = matches
    return child['ProcessId']


def wait_for(get, label, seconds=17):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        value = get()
        if value:
            return value
        time.sleep(0.04)
    raise TimeoutError(label)


def rows(path, qemu):
    with path.open(encoding='utf-8') as stream:
        complete = [line for line in stream if line.endswith('\n')]
    values = []
    for moment, owner, frames, peak in csv.reader(complete):
        if int(owner) != qemu:
            raise ValueError('The audio sample does not belong to the dedicated emulator')
        values.append((int(moment), int(frames), float(peak)))
    return values


def heard(path, qemu, since):
    def sample():
        signal = [row for row in rows(path, qemu) if row[0] >= since and row[2] >= FLOOR and row[1] > 0]
        return signal[:3] if len(signal) >= 3 else None

    return wait_for(sample, f'speech signal since {since}')


def quiet(path, qemu, after):
    def compare():
        values = rows(path, qemu)
        if not values or values[-1][0] < after + 600:
            return None
        end = values[-1][0]
        window = [row for row in values if end - 600 <= row[0]]
        if len(window) >= 14 and all(row[2] < FLOOR for row in window):
            return window[0][0], window[-1][0]
        return None

    return wait_for(compare, f'quiet interval since {after}')


def capture_signals(device, phase, folder, qemu, offset):
    path = folder / 'audio-peaks.csv'

    def event(name):
        return device.marker(phase, name, folder)['epochMs'] + offset

    wait_for(lambda: len(rows(path, qemu)) >= 15, 'opening emulator audio', seconds=8)
    device.ack(phase, 'armed')
    preview = heard(path, qemu, event('preview'))
    device.ack(phase, 'heard-preview')
    preview_quiet = quiet(path, qemu, preview[0][0] + 1500)
    device.ack(phase, 'quiet-preview')
    event('preview-end')
    queue = heard(path, qemu, event('queue'))
    device.ack(phase, 'heard-queue')
    pause_quiet = quiet(path, qemu, event('paused') + 350)
    device.ack(phase, 'quiet-paused')
    resume = heard(path, qemu, event('resume'))
    device.ack(phase, 'heard-resume')
    stop_quiet = quiet(path, qemu, event('stopped') + 350)
    device.ack(phase, 'quiet-stopped')
    event('finished')
    return dict(preview=preview, preview_quiet=preview_quiet, queue=queue,
                pause_quiet=pause_quiet, resume=resume, stop_quiet=stop_quiet)


def capture_phase(device, phase, folder, qemu, meter):
    device.assert_isolated()
    folder.mkdir()
    ready = device.marker(phase, 'ready', folder, seconds=190)
    if ready['phase'] != phase or ready['pid'] != int(device.call('shell', 'pidof', PACKAGE).stdout):
        raise RuntimeError('The audio probe is not the current Android application process')
    samples = device.compare_clocks()
    best = min(samples, key=lambda value: value['hostAfterMs'] - value['hostBeforeMs'])
    offset = (best['hostBeforeMs'] + best['hostAfterMs']) // 2 - best['guestMs']
    stop = folder / 'meter.stop'
    with (folder / 'audio-peaks.csv').open('xb') as stdout, (folder / 'meter.stderr').open('xb') as stderr:
        observer = subprocess.Popen([str(meter), str(qemu), str(stop)], stdout=stdout,
                                    stderr=stderr, creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            events = capture_signals(device, phase, folder, qemu, offset)
            if 'selectedVoice' in ready:
                device.marker(phase, 'voice', folder)
        finally:
            stop.touch()
            if observer.wait(timeout=7) != 0:
                raise RuntimeError(f'Audio observer failed. See {folder / "meter.stderr"}')
    status = {'qemuPid': qemu, 'observerPid': observer.pid, 'clock': samples,
              'guestToHostMs': offset, 'events': events}
    (folder / 'capture.json').write_text(json.dumps(status, indent=2), encoding='utf-8')
    print(f'{phase} audio recorded for emulator process {qemu} and guest process {ready["pid"]}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--adb', type=Path, required=True)
    parser.add_argument('--serial', required=True)
    parser.add_argument('--avd', required=True)
    parser.add_argument('--launcher-pid', type=int, required=True)
    parser.add_argument('--run-id', required=True)
    parser.add_argument('--meter', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--phase', required=True, choices=['install', 'reopen'])
    args = parser.parse_args()
    if not re.fullmatch(r'emulator-\d+', args.serial):
        parser.error('An emulator serial is required')
    if not re.fullmatch(r'[a-z0-9]{1,24}', args.run_id) or args.launcher_pid <= 0:
        parser.error('A marked run ID and positive launcher PID are required')
    device = Device(args.adb.resolve(strict=True), args.serial, args.avd, args.run_id)
    device.assert_isolated()
    capture_phase(device, args.phase, args.out / args.phase, identify_qemu(args.launcher_pid, device),
                  args.meter.resolve(strict=True))


if __name__ == '__main__':
    main()
