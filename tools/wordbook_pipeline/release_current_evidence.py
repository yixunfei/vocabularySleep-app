"""Bind the latest local acceptance results without changing publication gates."""

import re

from release_50k_performance import verify_question_types_layout_comparison
from release_artifacts import digest
from release_runtime_evidence import (
    is_sha256, verify_android_local_media_reference, verify_selection_process_reference,
    verify_staged_restore_comparison,
)
from release_sources import load


def verify_arm64_build(proof):
    if (proof['format'] != 'wordbook.android-acceptance-arm64-build.v1'
        or proof['applicationId'] != 'group.zn.xianyushengxi.lexiconacceptance'
        or any(proof[key] is not True for key in ('debuggable', 'verifiedSignature', 'hostDebugArtifactsMatched'))
        or any(proof[key] is not False for key in ('physicalAndroidDeviceTested', 'releaseAllowed', 'realUserMigrationAllowed'))
        or not re.fullmatch(r'[a-f0-9]{40}', proof['baseRevision'])
        or proof['nativeLibraries'].keys() != {'flutter', 'fjs'}
        or any((member['abi'], member['machine']) != ('arm64-v8a', 183) or member['bytes'] <= 0
               or not is_sha256(member['sha256']) for member in proof['nativeLibraries'].values())
        or any(not is_sha256(proof[key]) for key in ('apkSha256', 'kernelSha256', 'certificateSha256', 'buildDiffSha256'))
        or 'integration_test/lexicon_runtime_bootstrap_test.dart' not in proof['sourceSha256']
        or any(not is_sha256(value) for value in proof['sourceSha256'].values())
        or proof['bytes'] <= proof['kernelBytes'] or proof['kernelBytes'] <= 0):
        raise ValueError('unexpected_current_arm64_build')
    return dict(scope='arm64_acceptance_build', apk_sha256=proof['apkSha256'], physical_android_device_tested=False)


def add_runtime_checkpoints(docs, references, capacity):
    # These receipts were added after the earlier offline gates and can be
    # supplied independently. Each comparison keeps its two original reports.
    windows_backup = docs / references['p6_directory_full_windows']['path']
    android_backup = docs / references['p4_android_system_backup_roundtrip']['path']
    candidates = (
        ('p4_android_local_media_v3', 'runtime_v2/android-backup-local-media-v3-evidence.json',
         lambda proof: verify_android_local_media_reference(proof, load(android_backup))),
        ('p5_selection_process_replay', 'migration_v2/windows_rollback_20261120/selection-process-replay-20261201.json',
         verify_selection_process_reference),
        ('p6_current_arm64_build', 'runtime_v2/android_physical_preparation_20261121/arm64-rebuild-20261201.json',
         verify_arm64_build),
        ('p6_android_staged_restore', 'runtime_v2/local_directory_20261120/android-restore-phases-20261201.json',
         lambda proof: verify_staged_restore_comparison(proof['baseline'], proof['optimized'],
                                                        load(windows_backup), digest(windows_backup))),
        ('p6_real50k_choice_layout', 'runtime_v2/real50k-choice-layout-20261201.json',
         lambda proof: verify_question_types_layout_comparison(proof['baseline'], proof['optimized'], capacity)),
    )
    for label, path, verify in candidates:
        if (docs/path).exists():
            references[label] = dict(path=path, sha256=digest(docs/path), **verify(load(docs/path)))
