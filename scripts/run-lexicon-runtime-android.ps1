param(
    [Parameter(Mandatory)]
    [ValidatePattern('^emulator-\d+$')]
    [string]$Device,
    [Parameter(Mandatory)]
    [string]$Avd,
    [Parameter(Mandatory)]
    [ValidatePattern('^[a-z0-9]{1,24}$')]
    [string]$RunId,
    [Parameter(Mandatory)]
    [string]$EvidenceDirectory,
    [switch]$PackageFault,
    [ValidateSet('legacy', 'canonical', IgnoreCase = $false)]
    [string]$ScaleModel,
    [ValidateSet('real50k', 'bundled15k', 'local32', IgnoreCase = $false)]
    [string]$ScaleDataset = 'real50k',
    [ValidatePattern('^[a-f0-9]{64}$')]
    [string]$ScalePackageSha256,
    [switch]$ScaleProjectedReferences,
    [ValidateRange(1, 32)]
    [int]$ScaleResumeAnswers = 1,
    [switch]$ScaleTraceAnswers,
    [switch]$ScaleProfileFrames,
    [ValidatePattern('^[a-z0-9]{1,24}$')]
    [string]$CapacityFixtureId,
    [ValidatePattern('^[a-f0-9]{64}$')]
    [string]$CapacityFixtureSha256,
    [ValidatePattern('^[a-z0-9]{1,24}$')]
    [string]$DirectoryFixtureId,
    [ValidatePattern('^[a-f0-9]{64}$')]
    [string]$DirectoryFixtureSha256,
    [ValidateSet('prepare', 'verify', 'verify_again', 'reject', 'install', 'reopen')]
    [string[]]$Phase
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. (Join-Path $PSScriptRoot 'tooling-env.ps1')
. (Join-Path $PSScriptRoot 'android-native-env.ps1')
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$out = (Resolve-Path -LiteralPath $EvidenceDirectory).Path
$flutter = Resolve-ProjectFlutterCommand -ProjectRoot $project
$sdk = Resolve-ProjectAndroidSdkRoot -ProjectRoot $project
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$application = 'group.zn.xianyushengxi'
$remoteBase = "/data/user/0/$application/files/lexicon-runtime"
$remoteRoot = "$remoteBase/$RunId"
if (@($ScaleModel, $PackageFault.IsPresent, $DirectoryFixtureId).Where({ $_ }).Count -gt 1) {
    throw 'Select only one Android probe.'
}
if (($DirectoryFixtureId -or $DirectoryFixtureSha256) -and
    (!$DirectoryFixtureId -or !$DirectoryFixtureSha256 -or $DirectoryFixtureId -ceq $RunId)) {
    throw 'Directory probe requires a separate fixture ID and SHA-256.'
}
if (!$ScaleModel -and $PSBoundParameters.ContainsKey('ScaleDataset')) {
    throw 'A dataset requires a scale model.'
}
if ($ScalePackageSha256 -and ($ScaleModel -cne 'canonical' -or $ScaleDataset -cne 'bundled15k')) {
    throw 'An alternate package digest requires the canonical 15k probe.'
}
if ($ScaleProjectedReferences -and $ScaleModel -cne 'canonical') {
    throw 'Projected references require a canonical scale probe.'
}
if ($ScaleResumeAnswers -gt 1 -and (!$ScaleProjectedReferences -or $ScaleDataset -cne 'real50k')) {
    throw 'Repeated answers require a projected real50k scale probe.'
}
if ($ScaleTraceAnswers -and $ScaleResumeAnswers -le 1) {
    throw 'Answer tracing requires repeated answers in a projected real50k probe.'
}
if ($ScaleProfileFrames -and !$ScaleTraceAnswers) {
    throw 'Profile frame capture requires traced answers.'
}
$localCapacity = $ScaleDataset -ceq 'local32'
if ($localCapacity) {
    if (!$CapacityFixtureId -or !$CapacityFixtureSha256 -or $RunId -ceq $CapacityFixtureId) {
        throw 'Local capacity requires a separate fixture ID and SHA-256.'
    }
} elseif ($CapacityFixtureId -or $CapacityFixtureSha256) {
    throw 'Capacity fixture arguments require the local32 dataset.'
}
$scaleWordCount = if ($localCapacity) { 12000 } elseif ($ScaleDataset -ceq 'bundled15k') { 15000 } else { 50000 }
$scaleReport = if ($localCapacity) { 'local-capacity' } else { $ScaleDataset }
$availablePhases = if ($ScaleModel -or $DirectoryFixtureId) {
    @('install', 'reopen')
} elseif ($PackageFault) {
    @('reject', 'reopen')
} else {
    @('prepare', 'verify', 'verify_again')
}
if (!$Phase) { $Phase = $availablePhases }
if ($Phase | Where-Object { $_ -cnotin $availablePhases }) {
    throw 'The requested phase does not match the selected probe.'
}

function Invoke-LexiconAdb {
    $lines = & $adb -s $Device @args
    if ($LASTEXITCODE -ne 0) {
        throw "ADB command failed on $Device with args $args"
    }
    return $lines
}

function Read-LexiconJson {
    param([string]$Path)
    $previousEncoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        $value = Invoke-LexiconAdb shell run-as $application cat $Path
    } finally {
        [Console]::OutputEncoding = $previousEncoding
    }
    return ($value | ConvertFrom-Json)
}

function Read-LexiconMarker {
    param([string]$Name)
    Read-LexiconJson "$remoteRoot/$Name.json"
}

function Test-LexiconScaleScope($Profile) {
    if (!$localCapacity) { return $Profile.words -eq $scaleWordCount }
    if ($Profile.fixtureSha256 -cne $CapacityFixtureSha256 -or
        ($Profile.heldBooks -join '|') -cne ($capacityHeld -join '|') -or
        $Profile.books.Count -ne $capacityBooks.Count) {
        return $false
    }
    for ($i = 0; $i -lt $capacityBooks.Count; $i++) {
        if ($Profile.books[$i].bookId -cne $capacityBooks[$i].bookId -or
            $Profile.books[$i].words -ne $capacityBooks[$i].items) {
            return $false
        }
    }
    return $true
}

if ((Invoke-LexiconAdb emu avd name | Select-Object -First 1).Trim() -cne $Avd -or
    (Invoke-LexiconAdb shell getprop ro.kernel.qemu).Trim() -cne '1' -or
    (Invoke-LexiconAdb shell getprop sys.boot_completed).Trim() -cne '1') {
    throw 'A booted, dedicated emulator matching -Avd is required.'
}
foreach ($setting in @{airplane_mode_on = '1'; wifi_on = '0'; mobile_data = '0'}.GetEnumerator()) {
    if ((Invoke-LexiconAdb shell settings get global $setting.Key).Trim() -cne $setting.Value) {
        throw "Expected the emulator to be offline: $($setting.Key)"
    }
}
Invoke-LexiconAdb shell run-as $application test -f "$remoteRoot/.practice-process-test"

$commonDefines = @(
    "--dart-define=PRACTICE_PROCESS_TEST_BASE=$remoteBase",
    "--dart-define=PRACTICE_PROCESS_TEST_ROOT=$remoteRoot"
)
$target = 'integration_test/lexicon_runtime_bootstrap_test.dart'
if ($DirectoryFixtureId) {
    $target = 'integration_test/lexicon_local_directory_test.dart'
    $fixture = "$remoteBase/$DirectoryFixtureId/catalog.json"
    $deviceSha = ((Invoke-LexiconAdb shell run-as $application sha256sum $fixture).Trim() -split '\s+')[0]
    if ($deviceSha -cne $DirectoryFixtureSha256) { throw 'The staged directory digest does not match.' }
    $books = (Read-LexiconJson $fixture).books
    $directoryLocalPackages = @($books | Where-Object { $_.package }).Count
    $directoryHeld = @($books | Where-Object { $_.structureComplete -eq $false }).Count
    if ($books.Count -ne 967 -or $directoryLocalPackages -notin @(2, ($books.Count - $directoryHeld))) {
        throw 'The staged directory has unexpected source or package coverage.'
    }
    $commonDefines += "--dart-define=LEXICON_DIRECTORY_FIXTURE=$fixture",
        "--dart-define=LEXICON_DIRECTORY_FIXTURE_SHA256=$DirectoryFixtureSha256",
        "--dart-define=LEXICON_DIRECTORY_LOCAL_PACKAGES=$directoryLocalPackages"
} elseif ($localCapacity) {
    $target = 'integration_test/lexicon_local_capacity_test.dart'
    $fixture = "$remoteBase/$CapacityFixtureId/fixture.json"
    $deviceSha = ((Invoke-LexiconAdb shell run-as $application sha256sum $fixture).Trim() -split '\s+')[0]
    if ($deviceSha -cne $CapacityFixtureSha256) { throw 'The staged capacity fixture digest does not match.' }
    $capacityRows = (Read-LexiconJson $fixture).books
    $capacityBooks = @($capacityRows | Where-Object { $_.package })
    $capacityHeld = @($capacityRows | Where-Object { !$_.package } | ForEach-Object { $_.name })
    $commonDefines += "--dart-define=LEXICON_CAPACITY_MODE=$ScaleModel",
        "--dart-define=LEXICON_CAPACITY_FIXTURE=$fixture", "--dart-define=LEXICON_CAPACITY_FIXTURE_SHA256=$CapacityFixtureSha256"
} elseif ($ScaleModel) {
    $target = 'integration_test/lexicon_real50k_profile_test.dart'
    $commonDefines += "--dart-define=LEXICON_SCALE_MODE=$ScaleModel", "--dart-define=LEXICON_SCALE_DATASET=$ScaleDataset"
    if ($ScalePackageSha256) {
        $commonDefines += "--dart-define=LEXICON_SCALE_PACKAGE_SHA256=$ScalePackageSha256"
    }
} else {
    $commonDefines += '--dart-define=LEXICON_RUNTIME_VERIFY_READ_VARIANTS=1'
}
if ($ScaleProjectedReferences) {
    $commonDefines += '--dart-define=LEXICON_SCALE_PROJECTED_REFERENCES=1'
}
Push-Location $project
try {
    foreach ($step in $Phase) {
        $log = Join-Path $out "$step.log"
        if (Test-Path -LiteralPath $log) {
            throw "Refusing to overwrite phase evidence: $log"
        }
        $phaseDefine = if ($DirectoryFixtureId) {
            'PRACTICE_PROCESS_TEST_PHASE'
        } elseif ($localCapacity) {
            'LEXICON_CAPACITY_PHASE'
        } elseif ($ScaleModel) {
            'LEXICON_SCALE_PHASE'
        } elseif ($PackageFault) {
            'LEXICON_RUNTIME_PACKAGE_FAULT_PHASE'
        } else {
            'LEXICON_RUNTIME_RESTORE_PHASE'
        }
        $defines = $commonDefines + "--dart-define=$phaseDefine=$step"
        if ($step -ceq 'reopen' -and $ScaleResumeAnswers -gt 1) {
            $defines += "--dart-define=LEXICON_SCALE_RESUME_ANSWERS=$ScaleResumeAnswers"
            if ($ScaleTraceAnswers) {
                $defines += '--dart-define=LEARNING_PERFORMANCE_TRACE=true', '--dart-define=LEXICON_SCALE_TRACE_ANSWER=true'
            }
        }
        if ($ScaleProfileFrames) {
            $defines += '--dart-define=LEXICON_SCALE_PROFILE_FRAMES=true'
        }
        if ($DirectoryFixtureId) {
            if ($step -ceq 'reopen') {
                $original = Read-LexiconMarker 'offline-directory-install'
                if ($original.phase -cne 'install' -or $original.catalogSha256 -cne $DirectoryFixtureSha256 -or
                    $original.localPackages -ne $directoryLocalPackages -or $original.pid -le 0) {
                    throw 'The directory probe has no completed install phase.'
                }
            }
        } elseif ($ScaleModel) {
            if ($step -ceq 'install' -and !$localCapacity) {
                $source = "$remoteRoot/wordbook.json"
                $sourceFile = $source
                if ($ScaleModel -ceq 'canonical') {
                    $source = "$remoteRoot/package"
                    $sourceFile = "$source/manifest.json"
                }
                Invoke-LexiconAdb shell run-as $application test -f $sourceFile
                if ($ScalePackageSha256) {
                    $deviceSha = ((Invoke-LexiconAdb shell run-as $application sha256sum $sourceFile).Trim() -split '\s+')[0]
                    if ($deviceSha -cne $ScalePackageSha256) { throw 'The staged scale package digest does not match.' }
                }
                $defines += "--dart-define=LEXICON_SCALE_SOURCE=$source"
            } elseif ($step -ceq 'reopen') {
                $original = Read-LexiconMarker "$scaleReport-install"
                if ($original.failure -or $original.mode -cne $ScaleModel -or
                    ($ScalePackageSha256 -and $original.packageSha256 -cne $ScalePackageSha256) -or
                    ([bool]$original.projectedReferences -ne $ScaleProjectedReferences.IsPresent) -or
                    !(Test-LexiconScaleScope $original) -or $original.practice.cursor -ne 1) {
                    throw "The $ScaleDataset probe has no completed install phase."
                }
            }
        } elseif ($step -cin @('prepare', 'reject')) {
            Invoke-LexiconAdb shell run-as $application test -f "$remoteRoot/package/manifest.json"
            $defines += "--dart-define=LEXICON_RUNTIME_PACKAGE=$remoteRoot/package"
        } elseif ($PackageFault) {
            $original = Read-LexiconMarker 'package-fault-reject'
            if ($original.failures.Count -ne 3 -or $original.cursor -ne 1) {
                throw 'The package fault probe has no rejection and retry evidence.'
            }
        } else {
            $original = Read-LexiconMarker 'restore-prepare'
            if ($original.generation -ne 2 -or -not $original.restartRequired) {
                throw 'The selected restore candidate has no preparation evidence.'
            }
        }
        $elapsed = [Diagnostics.Stopwatch]::StartNew()
        Write-Host "Android phase $step on $Device"
        Invoke-ProjectAndroidNativeBuild -ProjectRoot $project -FlutterCommand $flutter -Build {
            if ($ScaleProfileFrames) {
                # flutter test only builds Debug. Keep the Profile APK and
                # force-stop this sandbox's process between phases.
                $driver = Join-Path $project 'test_driver/lexicon_android_acceptance.dart'
                Invoke-LexiconAdb shell am force-stop $application | Out-Null
                & $flutter drive --profile --no-pub --keep-app-running --timeout=360 -d $Device --target $target --driver $driver @defines *> $log
                $exit = $LASTEXITCODE
                Invoke-LexiconAdb shell am force-stop $application | Out-Null
            } else {
                & $flutter test $target --no-pub --no-uninstall -d $Device --reporter expanded @defines *> $log
                $exit = $LASTEXITCODE
            }
            if ($exit -ne 0) {
                throw "Flutter phase $step failed with exit $exit. See $log."
            }
        }
        $elapsed.Stop()
        $passMarker = if ($ScaleProfileFrames) { 'All tests passed.' } else { 'All tests passed!' }
        if (!(Select-String -LiteralPath $log -SimpleMatch $passMarker -Quiet)) {
            throw "No integration-test pass marker in $log."
        }
        if (Select-String -LiteralPath $log -Pattern '^SEVERE:|\bfatal error:' -Quiet) {
            throw "A native compilation failure was logged in $log."
        }
        if ($DirectoryFixtureId) {
            $profile = Read-LexiconMarker "offline-directory-$step"
            if ($profile.platform -cne 'android' -or $profile.phase -cne $step -or
                $profile.catalogSha256 -cne $DirectoryFixtureSha256 -or $profile.localPackages -ne $directoryLocalPackages -or
                $profile.entries -ne 967 -or $profile.held -ne $directoryHeld -or $profile.pid -le 0 -or
                ($step -ceq 'reopen' -and $profile.pid -eq $original.pid)) {
                throw "Unexpected directory runtime proof for phase $step."
            }
            Get-Content -LiteralPath $log -Tail 10
            continue
        }
        if ($ScaleModel) {
            $profile = Read-LexiconMarker "$scaleReport-$step"
            $cursor = if ($step -ceq 'install') { 1 } else { 1 + $ScaleResumeAnswers }
            if ($profile.failure -or $profile.platform -cne 'android' -or $profile.phase -cne $step -or
                ($ScaleProfileFrames -and $profile.buildMode -cne 'profile') -or
                ($ScalePackageSha256 -and $profile.packageSha256 -cne $ScalePackageSha256) -or
                ([bool]$profile.projectedReferences -ne $ScaleProjectedReferences.IsPresent) -or
                $profile.mode -cne $ScaleModel -or $profile.pid -le 0 -or !(Test-LexiconScaleScope $profile) -or
                $profile.practice.total -ne $scaleWordCount -or $profile.practice.cursor -ne $cursor -or
                $profile.practice.receipts -ne $cursor -or
                ($localCapacity -and $step -ceq 'reopen' -and $profile.backup.bytes -le 0)) {
                throw "Unexpected $ScaleDataset runtime proof for phase $step."
            }
            if ($step -ceq 'reopen' -and ($profile.pid -eq $original.pid -or
                $profile.practice.sessionId -cne $original.practice.sessionId)) {
                throw "The reopened $ScaleDataset session identity changed."
            }
            [ordered]@{ elapsedSeconds = [math]::Round($elapsed.Elapsed.TotalSeconds, 2);
                         exitCode = 0; profile = $profile } |
                ConvertTo-Json -Depth 12 |
                Set-Content -LiteralPath (Join-Path $out "$step-evidence.json") -Encoding utf8
            Get-Content -LiteralPath $log -Tail 10
            continue
        }
        $ready = Read-LexiconMarker 'lexicon-runtime-ready'
        if ($PackageFault) {
            $fault = Read-LexiconMarker "package-fault-$step"
            if ($ready.platform -cne 'android' -or $ready.packageFaultPhase -cne $step -or
                $ready.pid -le 0 -or $ready.pid -ne $fault.pid -or !$ready.canonical -or $ready.words -ne 47) {
                throw "Unexpected package fault runtime proof for phase $step."
            }
            if (($step -ceq 'reject' -and ($fault.failures.Count -ne 3 -or $fault.cursor -ne 1)) -or
                ($step -ceq 'reopen' -and ($fault.pid -eq $original.pid -or !$fault.requestReplayed -or
                    $fault.generation -ne 2 -or $fault.cursor -ne 2))) {
                throw "Unexpected package fault persistence proof for phase $step."
            }
            [ordered]@{ elapsedSeconds = [math]::Round($elapsed.Elapsed.TotalSeconds, 2);
                         exitCode = 0; ready = $ready; fault = $fault } |
                ConvertTo-Json -Depth 10 |
                Set-Content -LiteralPath (Join-Path $out "$step-evidence.json") -Encoding utf8
            Get-Content -LiteralPath $log -Tail 10
            continue
        }
        $restore = Read-LexiconMarker "restore-$step"
        if ($ready.platform -cne 'android' -or $ready.restorePhase -cne $step -or
            $restore.phase -cne $step -or $ready.pid -le 0 -or $ready.pid -ne $restore.pid -or
            !$ready.canonical -or $ready.words -ne 47 -or $restore.generation -ne 2) {
            throw "Unexpected runtime proof for phase $step."
        }
        if ($step -cne 'prepare' -and ($restore.pid -eq $original.pid -or
            $restore.integrity -cne 'ok' -or $restore.foreignKeyErrors -ne 0 -or
            $restore.cursorAtExit -ne 2)) {
            throw "Unexpected reopened practice state for phase $step."
        }
        [ordered]@{ elapsedSeconds = [math]::Round($elapsed.Elapsed.TotalSeconds, 2);
                     exitCode = 0; ready = $ready; restore = $restore } |
            ConvertTo-Json -Depth 10 |
            Set-Content -LiteralPath (Join-Path $out "$step-evidence.json") -Encoding utf8
        Get-Content -LiteralPath $log -Tail 10
    }
} finally {
    Pop-Location
}
