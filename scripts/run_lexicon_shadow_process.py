"""Kill real Flutter test writers at migration checkpoints, then recover in fresh processes.

Windows-only, explicit synthetic fixtures. Keeps every database, marker and log.
This exercises production migration services, not the full native application UI.
"""

import argparse
import ctypes
from ctypes import wintypes
import json
import os
from pathlib import Path
import shutil
import subprocess
import time
import uuid


REPO = Path(__file__).resolve().parent.parent
# SQLite's Windows file API can reject long nested package staging paths.
BASE = REPO / "build" / "lsp"
TARGET = "test/support/lexicon_shadow_process_worker.dart"
POINTS = ("word-1", "word-2", "batch-1", "batch-2", "book")


def terminate_writer(marker, nonce, point, expected_image):
    data = json.loads(marker.read_text(encoding="utf-8"))
    if data["nonce"] != nonce or data["point"] != point:
        raise RuntimeError("Stale or incorrect checkpoint")
    if Path(data["executable"]).resolve() != expected_image:
        raise RuntimeError("Unexpected writer executable")
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.QueryFullProcessImageNameW.argtypes = [
        wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)
    ]
    kernel.QueryFullProcessImageNameW.restype = wintypes.BOOL
    kernel.TerminateProcess.argtypes = [wintypes.HANDLE, wintypes.UINT]
    kernel.TerminateProcess.restype = wintypes.BOOL
    kernel.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
    kernel.WaitForSingleObject.restype = wintypes.DWORD
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    handle = kernel.OpenProcess(0x1000 | 0x0001 | 0x00100000, False, data["pid"])
    if not handle:
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        size = wintypes.DWORD(32768)
        image = ctypes.create_unicode_buffer(size.value)
        if not kernel.QueryFullProcessImageNameW(handle, 0, image, ctypes.byref(size)):
            raise ctypes.WinError(ctypes.get_last_error())
        if Path(image.value).resolve() != expected_image:
            raise RuntimeError("Checkpoint PID no longer belongs to the test writer")
        if not kernel.TerminateProcess(handle, 97):
            raise ctypes.WinError(ctypes.get_last_error())
        if kernel.WaitForSingleObject(handle, 10000) != 0:
            raise RuntimeError("Writer termination was not confirmed")
    finally:
        kernel.CloseHandle(handle)
    return data


def stop_owned_runner(process):
    if process.poll() is not None:
        return
    subprocess.run(["taskkill", "/PID", str(process.pid), "/T", "/F"],
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                   creationflags=subprocess.CREATE_NO_WINDOW, check=False)
    process.wait(timeout=15)


def run_phase(root, phase, point, nonce, flutter, expected_image):
    env = os.environ.copy()
    env.update(LEXICON_SHADOW_PROCESS_ROOT=str(root),
               LEXICON_SHADOW_PROCESS_PHASE=phase,
               LEXICON_SHADOW_PROCESS_POINT=point,
               LEXICON_SHADOW_PROCESS_NONCE=nonce)
    log = root / f"{phase}.log"
    command = [str(flutter), "test", "--no-pub", "--reporter", "expanded", TARGET]
    print(f"{point}/{phase}: starting; log={log}", flush=True)
    with log.open("w", encoding="utf-8") as output:
        process = subprocess.Popen(command, cwd=REPO, env=env, stdout=output,
                                   stderr=subprocess.STDOUT,
                                   creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            deadline = time.monotonic() + 240
            killed = None
            while process.poll() is None and time.monotonic() < deadline:
                marker = root / "checkpoint.json"
                if phase == "interrupt" and marker.exists() and killed is None:
                    # The file is tiny but may be observed during its write.
                    try:
                        json.loads(marker.read_text(encoding="utf-8"))
                    except json.JSONDecodeError:
                        time.sleep(0.05)
                        continue
                    killed = terminate_writer(marker, nonce, point, expected_image)
                    print(f"{point}: OS terminated writer PID {killed['pid']}", flush=True)
                time.sleep(0.1)
            if process.poll() is None:
                raise TimeoutError(f"{phase} timed out; inspect {log}")
            code = process.returncode
            if phase == "interrupt":
                if killed is None or code == 0:
                    raise RuntimeError(f"Expected confirmed kill and failed runner: {log}")
                return {**killed, "runner_exit": code}
            if code != 0:
                raise RuntimeError(f"{phase} exited {code}; inspect {log}")
            if phase == "prepare":
                if not (root / "fixture.json").is_file():
                    raise RuntimeError("Prepare produced no fixture")
                return {"runner_exit": code}
            result = json.loads((root / f"{phase}.json").read_text(encoding="utf-8"))
            if result["nonce"] != nonce or result["phase"] != phase or result["point"] != point:
                raise RuntimeError("Invalid recovery evidence")
            return {**result, "runner_exit": code}
        finally:
            stop_owned_runner(process)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--flutter", default=shutil.which("flutter.bat"))
    parser.add_argument("--point", choices=POINTS, action="append")
    args = parser.parse_args()
    if os.name != "nt" or not args.flutter:
        parser.error("Windows and a Flutter SDK are required; pass --flutter")
    flutter = Path(args.flutter).resolve(strict=True)
    expected_image = (flutter.parent / "cache/artifacts/engine/windows-x64/flutter_tester.exe").resolve(strict=True)
    run = BASE / uuid.uuid4().hex[:12]
    run.mkdir(parents=True)
    report = {"format": "lexicon.shadow-process-evidence.v1", "platform": "windows",
              "scope": "production migration services in Flutter test writer processes",
              "selected_points": list(args.point or POINTS),
              "run_directory": str(run), "cases": [], "complete": False}
    try:
        for point in args.point or POINTS:
            root = run / point
            root.mkdir()
            nonce = uuid.uuid4().hex
            run_phase(root, "prepare", point, nonce, flutter, expected_image)
            killed = run_phase(root, "interrupt", point, nonce, flutter, expected_image)
            recovered = run_phase(root, "recover", point, nonce, flutter, expected_image)
            reopened = run_phase(root, "reopen", point, nonce, flutter, expected_image)
            if len({killed["pid"], recovered["pid"], reopened["pid"]}) != 3:
                raise RuntimeError("Expected three distinct writer process IDs")
            report["cases"].append({
                "point": point, "terminated_pid": killed["pid"],
                "interrupted_runner_exit": killed["runner_exit"],
                "recovery_pid": recovered["pid"], "reopen_pid": reopened["pid"],
                "processed_before": recovered["before"]["processed"],
                "active_before": recovered["before"]["active"],
                "visited_on_recovery": recovered["visited"],
                "final_events": recovered["after"]["events"],
                "source_sha256": recovered["source_sha256"],
                "identities": recovered["identities"],
                "recovery_exit": recovered["runner_exit"], "reopen_exit": reopened["runner_exit"],
                "catalog_verified": recovered["catalog_verified"] and reopened["catalog_verified"],
                "sentinel_verified": recovered["sentinel_verified"] and reopened["sentinel_verified"],
                "frozen_media_verified": recovered["frozen_media_verified"] and reopened["frozen_media_verified"],
            })
            print(f"{point}: recovered and reopened successfully", flush=True)
        report["complete"] = True
    finally:
        (run / "evidence.json").write_text(
            json.dumps(report, indent=2) + "\n", encoding="utf-8", newline="\n")
        print(f"Evidence: {run / 'evidence.json'}", flush=True)


if __name__ == "__main__":
    main()
