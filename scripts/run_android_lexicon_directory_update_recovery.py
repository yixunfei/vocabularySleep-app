"""Verify native directory update interruption on a dedicated offline Android AVD."""

import argparse
import json
import os
import sqlite3
import subprocess
import time
from contextlib import closing
from pathlib import Path
from urllib.parse import urlsplit

from run_android_practice_process_recovery import device_vm_uri, forwarded_vm_uri
from run_lexicon_directory_update_recovery import REPO, BOOK, digest, read, state, stop_test_tree, verify_closed, wait_for_file
from local_capacity_android import APP, PRIVATE, Device, extract_batch, package_files, relative_path, scope, stopped, write
from local_directory_android import stage


def start(args, target, phase, log):
    defines = dict(PRACTICE_PROCESS_TEST_BASE=PRIVATE, PRACTICE_PROCESS_TEST_ROOT=target,
                   PRACTICE_PROCESS_TEST_PHASE=phase, LEXICON_DIRECTORY_BASELINE=f'{scope("dircrashold")}/catalog.json',
                   LEXICON_DIRECTORY_BASELINE_SHA256=digest(args.baseline),
                   LEXICON_DIRECTORY_FIXTURE=f'{scope("dircrashnew")}/catalog.json',
                   LEXICON_DIRECTORY_FIXTURE_SHA256=digest(args.catalog))
    command = [str(args.flutter), 'test', 'integration_test/lexicon_directory_version_test.dart',
               '-d', args.device, '--no-pub', '--no-uninstall', '--reporter', 'expanded',
               *(f'--dart-define={key}={value}' for key, value in defines.items())]
    return subprocess.Popen(command, cwd=REPO, stdout=log, stderr=subprocess.STDOUT,
                            creationflags=subprocess.CREATE_NO_WINDOW)


def await_marker(device, target, name, process, *, timeout=420):
    deadline = time.monotonic() + timeout
    command = [*device.adb, 'shell', 'run-as', APP, 'cat', f'{target}/{name}']
    while process.poll() is None and time.monotonic()<deadline:
        result = subprocess.run(command, capture_output=True, timeout=15)
        if result.returncode == 0:
            return json.loads(result.stdout)
        time.sleep(.5)
    raise RuntimeError(f'Android phase ended or timed out before {name}')


def assert_pid(device, target, pid):
    device.private('test', '-f', f'{target}/.practice-process-test')
    if type(pid) is not int or pid < 1 or device.read('shell','pidof',APP) != str(pid):
        raise ValueError('Android marker no longer matches the integration app PID')
    command = device.private('cat', f'/proc/{pid}/cmdline')
    if command.split('\0')[0] != APP:
        raise ValueError('Android PID does not belong to integration application')


def sidecars(device, target):
    names = []
    for suffix in ('-wal','-shm','-journal'):
        relative = f'support/vocabulary.db{suffix}'
        result = subprocess.run([*device.adb, 'shell','run-as',APP,'test','-f',f'{target}/{relative}'],
                                capture_output=True, timeout=15)
        assert result.returncode in (0,1) and not result.stdout and not result.stderr
        if result.returncode == 0:
            names.append(relative)
    return names


def capture(device, target, names, destination):
    expected = device.hashes(target, names)
    destination.mkdir()
    extract_batch(device, target, names, expected, destination)
    return expected


def interrupt(args, device, root, target, point):
    ready_name, hit_name = 'directory-fault-ready.json', 'directory-fault-hit.json'
    with (root/'interrupt.log').open('x',encoding='utf8') as log, (root/'debugger.log').open('x',encoding='utf8') as debugger_log:
        app = start(args, target, 'interrupt', log)
        debugger = None
        forwarding = None
        try:
            ready = await_marker(device, target, ready_name, app)
            assert_pid(device, target, ready['pid'])
            logcat = device.read('logcat','-d',f"--pid={ready['pid']}",'-s','flutter')
            endpoint = device_vm_uri(logcat)
            port = device.read('forward','tcp:0',f'tcp:{urlsplit(endpoint).port}')
            uri = forwarded_vm_uri(endpoint, port)
            forwarding = f'tcp:{port}'
            write(root/ready_name, dict(ready, vm_service=uri))
            debugger = subprocess.Popen([str(args.dart),'run','scripts/lexicon_directory_update_breakpoint.dart',
                                         str(root),point],cwd=REPO,stdout=debugger_log,stderr=subprocess.STDOUT,
                                        env=os.environ | {'PRACTICE_PROCESS_TEST_BASE':str(root.parent)},
                                        creationflags=subprocess.CREATE_NO_WINDOW)
            go = 'directory-fault-go'
            wait_for_file(root/go,[app,debugger],36)
            device.private('touch',f'{target}/{go}')
            wait_for_file(root/hit_name,[app,debugger],75)
            marker = read(root/hit_name)
            assert marker['pid'] == ready['pid'] and marker['point'] == point
            assert_pid(device, target, marker['pid'])
            database = 'support/vocabulary.db'
            names = [database, *(name for name in sidecars(device, target) if name.endswith('-wal'))]
            observer_hashes = capture(device,target,names,root/'observer')
            with closing(sqlite3.connect((root/'observer'/database).as_uri()+'?mode=ro', uri=True)) as db:
                before = state(db)
            assert_pid(device, target, marker['pid'])
            device.private('kill','-9',str(marker['pid']))
            code = app.wait(timeout=60)
            assert code != 0
            stopped(device)
            return before,{key:marker[key] for key in ('pid','point','script','line','worker')},code,observer_hashes
        finally:
            if debugger is not None:
                stop_test_tree(debugger)
            stop_test_tree(app)
            if forwarding is not None:
                device.read('forward','--remove',forwarding)


def reopen(args, device, root, target, phase, old, new):
    log = root/f'{phase}.log'
    with log.open('x',encoding='utf8') as output:
        app = start(args,target,phase,output)
        try:
            assert app.wait(timeout=420) == 0
        finally:
            stop_test_tree(app)
    name = f'directory-update-{phase}.json'
    report = json.loads(device.private('cat',f'{target}/{name}'))
    probe = subprocess.run([*device.adb,'shell','pidof',APP],capture_output=True,timeout=15)
    if probe.returncode == 0:
        assert_pid(device,target,report['pid'])
        device.read('shell','am','force-stop',APP)
    stopped(device)
    assert not sidecars(device,target)
    names = [name,'directory-update-interrupted-seed.json','support/vocabulary.db','lexicon-runtime.sqlite']
    for fixture, row in ((args.baseline,old),(args.catalog,new)):
        prefix = f"content/versions/{BOOK}/{row['packageSha256']}"
        names.extend(f'{prefix}/{file}' for file in package_files(fixture,row))
    return capture(device,target,names,root/'closed'),log


def main():
    if not __debug__:
        raise RuntimeError('Verification requires assertions enabled')
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ('adb','flutter','dart','out','baseline','catalog'):
        parser.add_argument(f'--{key}',type=lambda value:Path(value).resolve(),required=True)
    parser.add_argument('--device',required=True)
    parser.add_argument('--avd',required=True)
    args = parser.parse_args()
    args.out.mkdir()
    device = Device(args.adb,args.device,args.avd)
    device.private('mkdir','-p',PRIVATE)
    fixtures = [read(path) for path in (args.baseline,args.catalog)]
    old,new = [next(book for book in fixture['books'] if book['bookId']==BOOK) for fixture in fixtures]
    for label,path,row in (('old',args.baseline,old),('new',args.catalog,new)):
        package = path.parent/relative_path(row['package'])
        stage(device,scope(f'dircrash{label}'),path,digest(path),{BOOK:(row,package)},args.out/f'staged-{label}.json')
    samples = [row for row in fixtures[1]['reviewedGlosses'] if row['bookId']==BOOK]
    cases = {}
    for point,instance,phase in (('before-receipt','before','retry'),('after-commit','after','committed')):
        root = args.out/point
        root.mkdir()
        (root/'.practice-process-test').touch(exist_ok=False)
        target = scope(f'dircrash{instance}')
        device.private('mkdir',target)
        device.private('touch',f'{target}/.practice-process-test')
        before,hit,status,observer = interrupt(args,device,root,target,point)
        expected = (old['packageSha256'],1,1,0) if point=='before-receipt' else (new['packageSha256'],2,2,1)
        assert (before['packageId'],before['generation'],before['completedJobs'],len(before['receipts'])) == expected
        captured,log = reopen(args,device,root,target,phase,old,new)
        after,reopened = verify_closed(root/'closed',phase,hit,before,old,new,samples,log,'android')
        if point=='after-commit':
            assert before == after
        cases[point] = dict(atBreakpoint=before,breakpoint=hit,interruptedExit=status,afterReopen=after,reopened=reopened,
                            crashLogSha256=digest(root/'interrupt.log'),observerSha256=observer,closedFilesSha256=captured)
        print(f"{point}: killed Android PID {hit['pid']}; verified reopen {reopened['pid']}",flush=True)
    device_info = dict(serial=device.serial,avd=args.avd,physicalAndroidDevice=False,airplaneMode='1',wifi='0',mobileData='0',
                       abi=device.read('shell','getprop','ro.product.cpu.abi'))
    result = dict(format='wordbook.p4.directory-update-interruption.v1',platform='android',device=device_info,
                  baselineSha256=digest(args.baseline),fixtureSha256=digest(args.catalog),bookId=BOOK,items=1571,
                  reviewedGlosses=len(samples),releaseAllowed=False,realUserMigrationAllowed=False,scenarios=cases)
    write(args.out/'evidence.json',result)


if __name__ == '__main__':
    main()
