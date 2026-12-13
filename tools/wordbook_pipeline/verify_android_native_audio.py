"""Independently correlate Android speech tracks, emulator PCM peaks and closed databases."""

import argparse
import csv
import json
import math
import re
import sqlite3
from contextlib import closing
from datetime import datetime
from pathlib import Path

from release_artifacts import digest
from verify_android_native_ime import MANIFEST, fixture_order, read_json


FLOOR = 0.002
STAGES = ('preview', 'preview-end', 'queue', 'paused', 'resume', 'stopped', 'finished')
TRACK = re.compile(
    r'^(\d{2}-\d{2} \d{2}:\d{2}:\d{2}:\d{3}) new player piid:(\d+) uid/pid:\d+/(\d+) '
    r'package:com\.google\.android\.tts type:android\.media\.AudioTrack attr:.*CONTENT_TYPE_SPEECH',
    re.MULTILINE,
)


def sample_windows(folder, qemu, timeline, uncertainty):
    line = (folder / 'meter.stderr').read_text(encoding='utf-8')
    assert f'Process {qemu}: ' in line and 'qemu-system-x86_64-headless.exe' in line
    assert 'WASAPI process loopback: PCM16 stereo 44100 Hz' in line
    samples = []
    with (folder / 'audio-peaks.csv').open(encoding='utf-8', newline='') as stream:
        for stamp, pid, frames, peak in csv.reader(stream):
            stamp, frames, peak = int(stamp), int(frames), float(peak)
            assert int(pid) == qemu and frames >= 0 and math.isfinite(peak) and 0 <= peak <= 1
            assert peak == 0 or frames > 0
            samples.append((stamp, frames, peak))
    assert all(a[0] < b[0] for a, b in zip(samples, samples[1:]))
    t = timeline
    assert samples[0][0] < t['preview'] < t['finished'] < samples[-1][0]
    windows = (
        ('baselineQuiet', samples[0][0], t['preview'] - uncertainty, False),
        ('preview', t['preview'] + uncertainty, t['preview-end'] - uncertainty, True),
        ('queue', t['queue'] + uncertainty, t['paused'] - uncertainty, True),
        ('resume', t['resume'] + uncertainty, t['stopped'] - uncertainty, True),
        ('pausedQuiet', t['paused'] + 350 + uncertainty, t['resume'] - uncertainty, False),
        ('stoppedQuiet', t['stopped'] + 350 + uncertainty, t['finished'] - uncertainty, False),
    )
    result = {}
    for name, start, end, should_hear in windows:
        selected = [row for row in samples if start <= row[0] < end]
        positive = [row for row in selected if row[2] >= FLOOR]
        frames = sum(row[1] for row in selected)
        assert frames > 0 and len(selected) >= 8, name
        assert len(positive) >= 3 if should_hear else not positive, name
        result[name] = {
            'samples': len(selected), 'frames': frames, 'aboveFloor': len(positive),
            'peak': max(row[2] for row in selected), 'hostIntervalMs': [start, end],
        }
    return result


def verify_android_tracks(raw, offset, guest_timeline, timezone_offset):
    year = datetime.fromtimestamp(guest_timeline['preview'] / 1000).year
    found = []
    intervals = [('preview', 'preview-end'), ('queue', 'paused'), ('resume', 'stopped')]
    for stamp, player, engine in TRACK.findall(raw):
        event = datetime.strptime(f'{year}-{stamp}{timezone_offset}', '%Y-%m-%d %H:%M:%S:%f%z')
        guest_ms = int(event.timestamp() * 1000)
        if guest_timeline['preview'] <= guest_ms <= guest_timeline['finished']:
            assert f'player piid:{player} event:started' in raw
            assert f'player piid:{player} event:stopped' in raw
            found.append({'trackId': int(player), 'enginePid': int(engine), 'hostStartMs': guest_ms + offset})
    assert len(found) == 3 and len({record['trackId'] for record in found}) == 3
    for track, (start, end) in zip(found, intervals):
        assert guest_timeline[start] + offset <= track['hostStartMs'] < guest_timeline[end] + offset
    return found


def verify_application_log(path, ready, timeline, timezone_offset):
    raw = path.read_text(encoding='utf-8-sig')
    assert 'All tests passed!' in raw
    logs = [json.loads(line) for line in raw.splitlines() if line.startswith('{"time":')]
    assert not any(line['level'] == 'ERROR' and line['tag'] in ('tts', 'playback', 'word_detail')
                   for line in logs)
    details = [line for line in logs if line['message'] == 'Displaying word details']
    assert len(details) == 1 and details[0]['data']['entryUid'] == ready['studyItemId']
    starts = [line['data'] for line in logs if line['message'] == 'speakByLocal: BEGIN']
    assert len(starts) == 3
    selected = ready.get('selectedVoice')
    name, language = (selected['name'], 'auto') if selected else ('', 'en-US')
    assert all((value['textPreview'], value['language'], value['volume'], value['localVoice'])
               == ('everything', language, 0.25, name) for value in starts)
    expected = ['startHandler', 'completionHandler', 'startHandler',
                'cancelHandler', 'startHandler', 'cancelHandler']
    callbacks = [line for line in logs if line['tag'] == 'tts'
                 and line['message'] in {name + ' fired' for name in expected}]
    assert [line['message'] for line in callbacks] == [name + ' fired' for name in expected]
    times = [int(datetime.fromisoformat(line['time'] + timezone_offset).timestamp() * 1000)
             for line in callbacks]
    for first, end, begin_name, last_name in ((0, 1, 'preview', 'preview-end'),
                                             (2, 3, 'queue', 'paused'),
                                             (4, 5, 'resume', 'stopped')):
        assert timeline[begin_name] <= times[first] < times[end] <= timeline[last_name] + 50
    return [dict(callback=name, guestEpochMs=stamp) for name, stamp in zip(expected, times)]


def verify_database(path, ready, book, order):
    with closing(sqlite3.connect(path.resolve().as_uri() + '?mode=ro', uri=True)) as db:
        assert db.execute('PRAGMA integrity_check').fetchall() == [('ok',)]
        assert db.execute('PRAGMA foreign_key_check').fetchall() == []
        assert db.execute('SELECT book_id,package_id FROM v2_app_books WHERE wordbook_id=?',
                          (ready['wordbookId'],)).fetchall() == [(book, MANIFEST)]
        bindings = db.execute('''
            SELECT study_id,book_item_id,entry_id
            FROM v2_study_items WHERE book_id=? ORDER BY study_id
        ''', (book,)).fetchall()
        assert len(bindings) == 47 and {row[1:] for row in bindings} == {item[1:3] for item in order}
        [word] = [item for item in order if item[0] == 'everything']
        assert (ready['studyItemId'], *word[1:3]) in bindings
        [(config,)] = db.execute("SELECT value FROM settings WHERE key='playConfig'").fetchall()
        tts = json.loads(config)['tts']
        selected = ready.get('selectedVoice')
        name, language = (selected['name'], 'auto') if selected else ('', 'en-US')
        assert (tts['provider'], tts['language'], tts['speed'], tts['volume'], tts['localVoice']
                ) == ('local', language, 0.25, 0.25, name)
        database = {'sha256': digest(path), 'bindings': 47, 'wordItemId': word[1],
                    'entryId': word[2], 'integrity': 'ok', 'foreignKeys': 'ok'}
        if selected:
            database['localVoice'] = name
        return bindings, database


def verify_selected_voice(folder, ready):
    expected = ready['selectedVoice']
    assert expected['name'] != ready['defaultVoice']['name']
    assert expected['locale'] == 'en-US' and expected['network_required'] == '0'
    assert 'notInstalled' not in expected.get('features', '').split('\t')
    observations = read_json(folder / 'voice.json')
    assert observations.keys() == {'preview', 'queue', 'resume'}
    for voice in observations.values():
        assert (voice['name'], voice['locale'], voice['network_required']) == (
            expected['name'], expected['locale'], '0',
        )
    return observations


def verify_phase(run, phase, device, android_audio, book, order):
    folder = run / phase
    ready = read_json(folder / 'ready.json')
    runtime = read_json(run / f'{phase}.json')
    assert (runtime['pid'], runtime['platform'], runtime['words'], runtime['canonical']
            ) == (ready['pid'], 'android', 47, True)
    assert ready['phase'] == phase and ready['wordbookId'] == runtime['wordbookId']
    assert ready['engine'] == 'com.google.android.tts' and ready['installedEnUs'] is True
    assert ready['defaultVoice']['locale'] == 'en-US' and ready['defaultVoice']['network_required'] == '0'
    capture = read_json(folder / 'capture.json')
    assert capture['qemuPid'] == device['qemuPid'] != capture['observerPid']
    best = min(capture['clock'], key=lambda sample: sample['hostAfterMs'] - sample['hostBeforeMs'])
    round_trip = best['hostAfterMs'] - best['hostBeforeMs']
    offset = (best['hostAfterMs'] + best['hostBeforeMs']) // 2 - best['guestMs']
    assert 0 < round_trip < 150 and offset == capture['guestToHostMs']
    guest = {name: read_json(folder / f'{name}.json')['epochMs'] for name in STAGES}
    assert all(a < b for a, b in zip(guest.values(), list(guest.values())[1:]))
    host = {key: value + offset for key, value in guest.items()}
    windows = sample_windows(folder, device['qemuPid'], host, max(30, round_trip // 2 + 8))
    log = run / f'{phase}.log'
    callbacks = verify_application_log(log, ready, guest, device['timezoneOffset'])
    tracks = verify_android_tracks(android_audio, offset, guest, device['timezoneOffset'])
    bindings, database = verify_database(folder / 'vocabulary.db', ready, book, order)
    result = {**ready, 'windows': windows, 'androidSpeechTracks': tracks, 'callbacks': callbacks,
              'database': database, 'logSha256': digest(log),
              'captureSha256': digest(folder / 'audio-peaks.csv'),
              'clockRoundTripMs': round_trip, 'guestToHostMs': offset}
    if 'selectedVoice' in ready:
        result['appliedVoice'] = verify_selected_voice(folder, ready)
    return bindings, result


def verify_capture(run, fixture):
    book, order = fixture_order(fixture)
    device = read_json(run / 'device.json')
    assert re.fullmatch(r'emulator-\d+', device['serial']) and device['avd'] and device['qemuPid'] > 0
    assert (device['airplaneMode'], device['wifi'], device['mobileData'], device['routes']) == ('1', '0', '0', [])
    assert device['launcherPid'] != device['qemuPid']
    android_audio_path = run / 'audio-service.txt'
    android_audio = android_audio_path.read_text(encoding='utf-8-sig')
    phases = {}
    bindings = []
    for phase in ('install', 'reopen'):
        rows, phases[phase] = verify_phase(run, phase, device, android_audio, book, order)
        bindings.append(rows)
    assert phases['install']['pid'] != phases['reopen']['pid'] and bindings[0] == bindings[1]
    assert phases['install']['studyItemId'] == phases['reopen']['studyItemId']
    selected = phases['install'].get('selectedVoice')
    assert selected == phases['reopen'].get('selectedVoice')
    assert (run / 'artifacts-restored.status').read_text().strip() == 'passed'
    return {
        'format': ('wordbook.runtime.android-voice.v1' if selected
                   else 'wordbook.runtime.android-audio.v1'),
        'scope': 'offline_emulator_audio',
        'platform': 'android', 'physicalDevice': False, 'isolated': True, 'releaseAllowed': False,
        'fixtureManifestSha256': MANIFEST, 'device': device, 'signalFloor': FLOOR,
        'observer': 'WASAPI process loopback, dedicated emulator, PCM16 stereo 44100 Hz',
        'audioServiceSha256': digest(android_audio_path), 'hostArtifactsRestored': True, 'phases': phases,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run', type=Path, required=True)
    parser.add_argument('--fixture', type=Path, required=True)
    parser.add_argument('--out', type=Path, required=True)
    args = parser.parse_args()
    evidence = verify_capture(args.run, args.fixture)
    with args.out.open('x', encoding='utf-8', newline='\n') as output:
        output.write(json.dumps(evidence, ensure_ascii=False, indent=2) + '\n')
    print('Verified two Android processes, six Android audio tracks and 47 unchanged study bindings.')


if __name__ == '__main__':
    main()
