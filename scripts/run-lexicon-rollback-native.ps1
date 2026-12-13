param(
    [string]$FlutterPath,
    [switch]$RoundTrip,
    [ValidateSet('0', '7', '9')][int]$HistoricalSchema = 0,
    [ValidatePattern('^emulator-\d+$')][string]$Device,
    [string]$Avd,
    [string]$EvidenceBase,
    [switch]$InterruptForward
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
if ($env:OS -ne 'Windows_NT') {
    throw 'This runner requires a Windows host.'
}
if ([bool]$Device -ne [bool]$Avd) {
    throw 'Select an Android emulator with both -Device and -Avd.'
}
if ($Device -and $PSVersionTable.PSVersion -lt [version]'7.4') {
    throw 'Android archive extraction requires PowerShell 7.4 or later.'
}
if ($HistoricalSchema -ne 0) {
    $RoundTrip = $true
}
if ($InterruptForward -and (!$Device -or !$RoundTrip)) {
    throw 'Interrupting the forward stage requires an Android round trip.'
}

. (Join-Path $PSScriptRoot 'tooling-env.ps1')
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
if (!$FlutterPath) {
    $FlutterPath = Resolve-ProjectFlutterCommand -ProjectRoot $project
}
$flutter = (Resolve-Path -LiteralPath $FlutterPath).Path
$base = if ($EvidenceBase) { (Resolve-Path -LiteralPath $EvidenceBase).Path } else { Join-Path $project 'build/lrb' }
New-Item -ItemType Directory -Path $base -Force | Out-Null
$runId = [guid]::NewGuid().ToString('N').Substring(0, 8)
$root = Join-Path $base $runId
New-Item -ItemType Directory -Path $root | Out-Null
Write-Host "Rollback fixture and logs: $root"

function Invoke-RollbackAdb {
    $result = @(& $adb -s $Device @args)
    if ($LASTEXITCODE -ne 0) { throw "ADB failed on $Device with arguments $args." }
    return $result
}

function Assert-OfflineRollbackEmulator {
    if ((Invoke-RollbackAdb emu avd name | Select-Object -First 1).Trim() -cne $Avd -or
        (Invoke-RollbackAdb shell getprop ro.kernel.qemu).Trim() -cne '1' -or
        (Invoke-RollbackAdb shell getprop sys.boot_completed).Trim() -cne '1') {
        throw 'Expected the named, booted Android emulator.'
    }
    if ((Invoke-RollbackAdb shell settings get global airplane_mode_on).Trim() -cne '1' -or
        (Invoke-RollbackAdb shell settings get global wifi_on).Trim() -cne '0' -or
        (Invoke-RollbackAdb shell settings get global mobile_data).Trim() -cne '0' -or
        @(Invoke-RollbackAdb shell ip route).Count -ne 0) {
        throw 'Expected an offline Android test emulator.'
    }
}

function Save-AndroidRollbackPhase([string]$Phase, [switch]$AlreadyStopped) {
    Assert-OfflineRollbackEmulator
    if ($AlreadyStopped) {
        $remaining = @(& $adb -s $Device shell pidof $application)
        if ($LASTEXITCODE -ne 1 -or $remaining.Count) { throw 'Interrupted application is still running.' }
    } else {
        Invoke-RollbackAdb shell am force-stop $application | Out-Null
    }
    $archive = Join-Path $root "$Phase.tar"
    & $adb -s $Device exec-out run-as $application tar -cf - -C $remoteBase $runId > $archive
    if ($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath $archive).Length -eq 0) {
        throw "Could not archive the closed Android fixture for $Phase."
    }
    foreach ($name in @("rollback-$Phase.json", 'rollback-fixture.json')) {
        if ($name -ceq 'rollback-fixture.json' -and $Phase -cnotin @('forward', 'prepare')) { continue }
        & $adb -s $Device exec-out run-as $application cat "$remoteRoot/$name" > (Join-Path $root $name)
        if ($LASTEXITCODE -ne 0) { throw "Could not read Android proof $name." }
    }
    return [ordered]@{ path = "$Phase.tar"; sha256 = (Get-FileHash -LiteralPath $archive).Hash.ToLowerInvariant() }
}

function Start-AndroidRollbackInterruption {
    Start-ThreadJob -ArgumentList $adb,$Device,$Avd,$application,$remoteRoot -ScriptBlock {
        param($adb,$serial,$avd,$app,$root)
        $ErrorActionPreference = 'Stop'
        $PSNativeCommandUseErrorActionPreference = $false
        $deadline = (Get-Date).AddMinutes(12)
        $marker = "$root/rollback-forward-interrupt.json"
        $ready = $false
        while ((Get-Date) -lt $deadline) {
            & $adb -s $serial shell run-as $app test -f $marker 2>$null
            if ($LASTEXITCODE -eq 0) { $ready = $true; break }
            Start-Sleep -Milliseconds 500
        }
        if (!$ready) { throw 'The forward interruption checkpoint did not appear.' }
        $raw = @(& $adb -s $serial exec-out run-as $app cat $marker)
        if ($LASTEXITCODE -ne 0 -or !$raw.Count) { throw 'Could not read the interruption checkpoint.' }
        $checkpoint = ($raw -join "`n") | ConvertFrom-Json
        $appPid = [string]$checkpoint.pid
        if ($checkpoint.phase -cne 'forward-interrupt' -or $checkpoint.platform -cne 'android' -or
            $checkpoint.runtimeGeneration -ne 2 -or $appPid -notmatch '^[1-9]\d*$') {
            throw 'Unexpected Android interruption checkpoint.'
        }
        $named = @(& $adb -s $serial emu avd name)[0]
        if ($LASTEXITCODE -ne 0 -or $named.Trim() -cne $avd -or
            (& $adb -s $serial shell getprop ro.kernel.qemu).Trim() -cne '1' -or
            (& $adb -s $serial shell settings get global airplane_mode_on).Trim() -cne '1') {
            throw 'The selected offline emulator changed before interruption.'
        }
        & $adb -s $serial shell run-as $app test -f "$root/.practice-process-test"
        if ($LASTEXITCODE -ne 0) { throw 'Missing sandbox marker.' }
        $actual = @(& $adb -s $serial shell pidof $app)
        if ($LASTEXITCODE -ne 0 -or ($actual -join '').Trim() -cne $appPid) {
            throw 'The checkpoint PID no longer identifies the test application.'
        }
        $cmdline = @(& $adb -s $serial exec-out run-as $app cat "/proc/$appPid/cmdline") -join ''
        if ($LASTEXITCODE -ne 0 -or $cmdline.Split([char]0)[0] -cne $app) {
            throw 'The marked process does not belong to the test application.'
        }
        & $adb -s $serial shell run-as $app kill -9 $appPid
        if ($LASTEXITCODE -ne 0) { throw 'The Android SIGKILL failed.' }
        for ($poll=0; $poll -lt 25; $poll++) {
            $remaining = @(& $adb -s $serial shell pidof $app)
            if ($LASTEXITCODE -eq 1 -and !$remaining.Count) {
                return [ordered]@{ pid = [int]$appPid; signal = 9; workerAbsent = $true }
            }
            Start-Sleep -Milliseconds 200
        }
        throw 'The marked app survived SIGKILL.'
    }
}

$platform = 'windows'
$deviceInfo = $null
if ($Device) {
    . (Join-Path $PSScriptRoot 'android-native-env.ps1')
    $platform = 'android'
    $sdk = Resolve-ProjectAndroidSdkRoot -ProjectRoot $project
    $adb = Join-Path $sdk 'platform-tools/adb.exe'
    $application = 'group.zn.xianyushengxi'
    $remoteBase = "/data/user/0/$application/files/lexicon-runtime"
    $remoteRoot = "$remoteBase/$runId"
    Assert-OfflineRollbackEmulator
    Invoke-RollbackAdb shell run-as $application mkdir -p $remoteBase | Out-Null
    Invoke-RollbackAdb shell run-as $application mkdir $remoteRoot | Out-Null
    Invoke-RollbackAdb shell run-as $application touch "$remoteRoot/.practice-process-test" | Out-Null
    if ($HistoricalSchema -ne 0) {
        $schemaName = "schema-$HistoricalSchema.sql"
        $source = Join-Path $project "test/fixtures/lexicon_historical/$schemaName"
        $transfer = "/data/local/tmp/lexicon-$runId-$schemaName"
        Invoke-RollbackAdb push $source $transfer | Out-Null
        Invoke-RollbackAdb shell chmod 644 $transfer | Out-Null
        Invoke-RollbackAdb shell run-as $application cp $transfer "$remoteRoot/$schemaName" | Out-Null
        $deviceSha = ((Invoke-RollbackAdb shell run-as $application sha256sum "$remoteRoot/$schemaName").Trim() -split '\s+')[0]
        if ($deviceSha -cne (Get-FileHash -LiteralPath $source).Hash.ToLowerInvariant()) {
            throw 'Staged historical schema digest does not match.'
        }
    }
    $deviceInfo = [ordered]@{
        serial = $Device
        avd = $Avd
        api = (Invoke-RollbackAdb shell getprop ro.build.version.sdk).Trim()
        abi = (Invoke-RollbackAdb shell getprop ro.product.cpu.abi).Trim()
        display = @(Invoke-RollbackAdb shell wm size)
        density = @(Invoke-RollbackAdb shell wm density)
        offline = $true
        physicalAndroidDevice = $false
    }
} else {
    New-Item -ItemType File -Path (Join-Path $root '.practice-process-test') | Out-Null
}

$target = 'integration_test/lexicon_rollback_bootstrap_test.dart'
$environment = @{}
foreach ($name in @('BASE', 'ROOT', 'PHASE', 'WORKFLOW', 'HISTORICAL_SCHEMA')) {
    $key = "PRACTICE_PROCESS_TEST_$name"
    $environment[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
}
$stages = @()
$interruption = $null
Push-Location $project
try {
    $env:PRACTICE_PROCESS_TEST_BASE = $base
    $env:PRACTICE_PROCESS_TEST_ROOT = $root
    $env:PRACTICE_PROCESS_TEST_WORKFLOW = if ($InterruptForward) {
        'lexicon-round-trip-interrupted'
    } elseif ($RoundTrip) { 'lexicon-round-trip' } else { '' }
    $env:PRACTICE_PROCESS_TEST_HISTORICAL_SCHEMA = if ($HistoricalSchema -ne 0) { [string]$HistoricalSchema } else { '' }
    $rollbackPhases = @('prepare', 'resume', 'verify')
    $phases = if ($InterruptForward) { @('legacy', 'forward-interrupt', 'forward') + $rollbackPhases }
        elseif ($RoundTrip) { @('legacy', 'forward') + $rollbackPhases } else { $rollbackPhases }
    $selected = if ($RoundTrip) { 3 } else { 2 }
    foreach ($phase in $phases) {
        $env:PRACTICE_PROCESS_TEST_PHASE = $phase
        $log = Join-Path $root "$phase.log"
        $timer = [Diagnostics.Stopwatch]::StartNew()
        if ($Device) {
            Assert-OfflineRollbackEmulator
            $defines = @(
                "--dart-define=PRACTICE_PROCESS_TEST_BASE=$remoteBase",
                "--dart-define=PRACTICE_PROCESS_TEST_ROOT=$remoteRoot",
                "--dart-define=PRACTICE_PROCESS_TEST_PHASE=$phase",
                "--dart-define=PRACTICE_PROCESS_TEST_WORKFLOW=$env:PRACTICE_PROCESS_TEST_WORKFLOW",
                "--dart-define=PRACTICE_PROCESS_TEST_HISTORICAL_SCHEMA=$env:PRACTICE_PROCESS_TEST_HISTORICAL_SCHEMA"
            )
            $observer = if ($phase -ceq 'forward-interrupt') { Start-AndroidRollbackInterruption }
            try {
                $exitCode = Invoke-ProjectAndroidNativeBuild -ProjectRoot $project -FlutterCommand $flutter -Build {
                    & $flutter test $target -d $Device --no-pub --no-uninstall --reporter expanded @defines *> $log
                    $LASTEXITCODE
                }
                if ($observer) {
                    if (!(Wait-Job -Job $observer -Timeout 20)) { throw 'The interruption observer did not finish.' }
                    $terminated = Receive-Job -Job $observer -ErrorAction Stop
                    if ($exitCode -eq 0 -or $terminated.signal -ne 9 -or !$terminated.workerAbsent -or
                        (Select-String -LiteralPath $log -Pattern 'All tests passed!' -SimpleMatch -Quiet)) {
                        throw 'The interrupted phase lacks matching termination evidence.'
                    }
                    $archive = Save-AndroidRollbackPhase $phase -AlreadyStopped
                    $proof = Get-Content -LiteralPath (Join-Path $root "rollback-$phase.json") -Raw -Encoding utf8 |
                        ConvertFrom-Json
                    if ($proof.pid -ne $terminated.pid) { throw 'Interrupted PID changed before archival.' }
                    $interruption = [ordered]@{
                        exitCode=$exitCode; termination=$terminated; archive=$archive; proof=$proof; log="$phase.log"
                    }
                    Write-Host "Confirmed SIGKILL of Android PID $($proof.pid)."
                    continue
                }
            } finally {
                if ($observer) {
                    if ($observer.State -eq 'Running') { Stop-Job -Job $observer }
                    Remove-Job -Job $observer
                }
            }
        } else {
            & $flutter test $target -d windows --no-pub --reporter expanded *> $log
            $exitCode = $LASTEXITCODE
        }
        $timer.Stop()
        Get-Content -LiteralPath $log -Tail 12
        if ($exitCode -ne 0 -or !(Select-String -LiteralPath $log -Pattern 'All tests passed!' -SimpleMatch -Quiet)) {
            throw "Native rollback phase $phase failed with exit code $exitCode. See $log."
        }
        $archive = if ($Device) { Save-AndroidRollbackPhase $phase }
        $proof = Get-Content -LiteralPath (Join-Path $root "rollback-$phase.json") -Raw -Encoding utf8 |
            ConvertFrom-Json
        if ($proof.phase -cne $phase -or $proof.platform -cne $platform -or
            $proof.pid -le 0) {
            throw "Unexpected native rollback proof for $phase."
        }
        if ($phase -in $rollbackPhases -and
            ($proof.integrity -cne 'ok' -or $proof.runtimeGeneration -ne $selected -or
             $proof.writerLeaseCount -ne 0 -or $proof.outboxCount -ne 0)) {
            throw "Unexpected selected rollback state for $phase."
        }
        $stages += [ordered]@{
            phase = $phase
            exitCode = $exitCode
            elapsedSeconds = [math]::Round($timer.Elapsed.TotalSeconds, 1)
            log = "$phase.log"
            proof = $proof
        }
        if ($Device) { $stages[-1].archive = $archive }
    }
    $pids = @($stages | ForEach-Object { $_.proof.pid } | Select-Object -Unique)
    $resume = $stages | Where-Object phase -eq 'resume'
    $verified = $stages | Where-Object phase -eq 'verify'
    $delta = $resume.proof.delta
    if ($pids.Length -ne ($phases.Count - [int]$InterruptForward.IsPresent) -or $verified.proof.wordMemoryEvents -ne 4 -or
        $delta.changedTables -le 0 -or $delta.forward.wordMemoryEvents -ne 4 -or
        $delta.reverse.wordMemoryEvents -ne 2) {
        throw 'Native rollback process, memory-event count, or replay evidence did not match.'
    }
    if ($RoundTrip) {
        $legacy = $stages[0].proof
        $forward = $stages[1].proof
        if ($InterruptForward -and ($pids -contains $interruption.proof.pid -or
            $forward.recoveredAfterPid -ne $interruption.proof.pid -or
            $forward.historicalReceiptSha256 -cne $interruption.proof.historicalReceiptSha256)) {
            throw 'The recovered process did not preserve the interrupted answer.'
        }
        $fixture = Get-Content -LiteralPath (Join-Path $root 'rollback-fixture.json') -Raw |
            ConvertFrom-Json
        if ($legacy.runtimeGeneration -ne 1 -or $forward.runtimeGeneration -ne 2 -or
            $forward.legacySha256 -cne $legacy.legacySha256 -or
            $forward.writtenCanonicalSha256 -cne $fixture.canonicalSha256 -or
            $forward.historicalReceiptSha256 -cne $fixture.historicalReceiptSha256 -or
            $forward.pristineCanonicalSha256 -ceq $forward.writtenCanonicalSha256 -or
            $forward.walHistory.answerCommit -le 0 -or
            $forward.walHistory.finalCommit -le $forward.walHistory.answerCommit -or
            $forward.walHistory.rotationThresholdBytes -ne (256 * 1024) -or
            $forward.walHistory.archivePayloadBytes -lt $forward.walHistory.rotationThresholdBytes -or
            $forward.walHistory.archivePayloadBytes -gt $forward.walHistory.archiveBytesLimit -or
            ($forward.walHistory.replayedStates.epoch -join ',') -cne '1,2' -or
            $forward.walHistory.historicalReceiptSha256 -cne $fixture.historicalReceiptSha256) {
            throw 'Native forward selection, write, and rollback evidence did not match.'
        }
        if ($HistoricalSchema -ne 0 -and
            ($legacy.historical.sourceVersion -ne $HistoricalSchema -or
             $fixture.historical.sourceVersion -ne $HistoricalSchema -or
             $legacy.historical.taggedEvidence.sha256 -cne $fixture.historical.taggedEvidence.sha256)) {
            throw 'Historical release fixture evidence did not match.'
        }
    }
    $report = [ordered]@{
        format = 'lexicon.rollback-native-evidence.v1'
        target = $target
        runDirectory = $root
        stages = $stages
    }
    if ($Device) { $report.device = $deviceInfo }
    if ($interruption) { $report.interruption = $interruption }
    $reportPath = Join-Path $root 'evidence.json'
    $report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $reportPath -Encoding utf8
    Write-Host "Native rollback evidence: $reportPath"
} finally {
    foreach ($entry in $environment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($entry.Key, $entry.Value, 'Process')
    }
    Pop-Location
}
