#requires -Version 7.4
param(
  [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9_.:-]+$')][string]$Device,
  [Parameter(Mandatory)][string]$Apk,
  [Parameter(Mandatory)][string]$Package,
  [Parameter(Mandatory)][string]$EvidenceDirectory,
  [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$Avd
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. (Join-Path $PSScriptRoot 'tooling-env.ps1')
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$flutter = Resolve-ProjectFlutterCommand -ProjectRoot $project
$sdk = Resolve-ProjectAndroidSdkRoot -ProjectRoot $project
if (!$sdk) { throw 'The Android SDK was not found.' }
$adbName = if (Test-ProjectHostIsWindows) { 'adb.exe' } else { 'adb' }
$adb = Join-Path $sdk "platform-tools/$adbName"
$apkPath = (Get-Item -LiteralPath $Apk).FullName
$packagePath = (Get-Item -LiteralPath $Package).FullName
$checker = Join-Path $PSScriptRoot 'check-lexicon-android-acceptance.ps1'
$preflightArgs = @{ Apk = $apkPath; Device = $Device }
if ($Avd) { $preflightArgs['Avd'] = $Avd }

function Invoke-AcceptanceAdb {
  $result = @(& $adb -s $Device @args)
  if ($LASTEXITCODE -ne 0) { throw "ADB command failed: $args" }
  $result
}

function Get-Sha256([string]$Path) {
  (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

$preflight = & $checker @preflightArgs | ConvertFrom-Json
if ((Invoke-AcceptanceAdb shell am get-current-user) -cne '0') {
  throw 'Use Android user 0 for the isolated acceptance package.'
}
$bootId = [string](Invoke-AcceptanceAdb shell cat /proc/sys/kernel/random/boot_id)
if ($bootId -cnotmatch '^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$') {
  throw 'Could not identify the selected Android boot.'
}
$application = $preflight.applicationId
$manifestPath = Join-Path $packagePath 'manifest.json'
$manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
$manifestSha = Get-Sha256 $manifestPath
$payloadNames = @('content.sqlite', 'entries-00000.jsonl.gz', 'items-00000.jsonl.gz')
if ($manifest.schema -cne 'pipeline.v2.0' -or $manifest.items -ne 47 -or
    $manifest.entries -ne 47 -or $manifest.release_allowed -ne $false -or
    @(Compare-Object $payloadNames @($manifest.files.path) -CaseSensitive).Count) {
  throw 'Expected the isolated 47-entry acceptance fixture.'
}
foreach ($file in $manifest.files) {
  $payload = Get-Item -LiteralPath (Join-Path $packagePath $file.path)
  if ($payload.PSIsContainer -or $payload.Length -ne $file.bytes -or
      (Get-Sha256 $payload.FullName) -cne $file.sha256) {
    throw "The acceptance fixture payload changed: $($file.path)"
  }
}

$out = (New-Item -Path $EvidenceDirectory -ItemType Directory).FullName
$runId = [guid]::NewGuid().ToString('N').Substring(0, 16)
$remoteBase = "/data/user/0/$application/files/lexicon-runtime"
$remoteRoot = "$remoteBase/$runId"
$owner = "$remoteBase/restore-run-owner"
$control = "$remoteBase/active-restore-run.json"
$transfer = "/data/local/tmp/lexicon-acceptance-$runId"
$ownsRun = $false
$target = Join-Path $project 'integration_test/lexicon_runtime_bootstrap_test.dart'
$driver = Join-Path $project 'test_driver/lexicon_android_acceptance.dart'

function Assert-AcceptanceBoot {
  if ((Invoke-AcceptanceAdb shell cat /proc/sys/kernel/random/boot_id) -cne $bootId) {
    throw 'The selected Android device restarted or changed during acceptance.'
  }
}

function Get-InstalledApkSha256 {
  Assert-AcceptanceBoot
  $paths = @(Invoke-AcceptanceAdb shell pm path $application)
  if ($paths.Count -ne 1 -or $paths[0] -cnotmatch '^package:(/[A-Za-z0-9_.~+=/-]+/base\.apk)$') {
    throw 'Expected one installed base APK for the isolated acceptance app.'
  }
  $installedPath = $Matches[1]
  $digest = (Invoke-AcceptanceAdb shell sha256sum $installedPath) -split '\s+'
  if ($digest[0] -cne $preflight.apkSha256) { throw 'The installed acceptance APK does not match the preflight APK.' }
  return $digest[0]
}

function Send-PrivateFile([string]$LocalPath, [string]$RemotePath) {
  Invoke-AcceptanceAdb push $LocalPath $transfer | Out-Null
  Invoke-AcceptanceAdb shell chmod 644 $transfer | Out-Null
  Invoke-AcceptanceAdb shell run-as $application cp $transfer $RemotePath | Out-Null
  $deviceSha = (Invoke-AcceptanceAdb shell run-as $application sha256sum $RemotePath) -split '\s+'
  if ($deviceSha[0] -cne (Get-Sha256 $LocalPath)) { throw "Transfer digest differs: $RemotePath" }
}

function Read-PrivateReceipt([string]$Name, [string]$LocalName) {
  $path = Join-Path $out $LocalName
  Invoke-AcceptanceAdb shell run-as $application test -f "$remoteRoot/$Name" | Out-Null
  & $adb -s $Device exec-out run-as $application cat "$remoteRoot/$Name" > $path
  if ($LASTEXITCODE -ne 0) { throw "Cannot retrieve $Name." }
  Get-Content -LiteralPath $path -Raw | ConvertFrom-Json
}

function Assert-RestorePhase($Ready, $Restore, $Prepared, [string]$Phase) {
  $acceptance = $Ready.androidAcceptance
  $variants = @($Ready.readVariants)
  if ($acceptance.runId -cne $runId -or $acceptance.phase -cne $Phase -or
      $acceptance.packageSha256 -cne $manifestSha -or $Ready.restorePhase -cne $Phase -or
      $Ready.platform -cne 'android' -or $Ready.canonical -ne $true -or
      $Ready.words -ne $manifest.items -or $Restore.words -ne $manifest.items -or
      $Ready.pid -ne $Restore.pid -or $Restore.pid -le 0 -or $Restore.phase -cne $Phase -or
      $Restore.generation -ne 2 -or $Ready.wordbookId -le 0 -or
      $variants.Count -ne 2 -or @($variants.id | Sort-Object -Unique).Count -ne 2 -or
      ($variants.ipa -join ',') -cne '[riːd],[red]') {
    throw "Unexpected identity or package evidence for $Phase."
  }
  if ($Phase -eq 'prepare') {
    if ($Restore.restartRequired -ne $true -or $Restore.savedCursor -ne 1 -or
        $Restore.originalCursor -ne 2 -or $Ready.databasePath -cne $Restore.originalDatabase -or
        $Restore.originalDatabase -ceq $Restore.selectedDatabase -or
        !$Restore.originalDatabase.StartsWith("$receiptRoot/") -or
        !$Restore.selectedDatabase.StartsWith("$receiptRoot/")) {
      throw 'Unexpected prepare or runtime selection evidence.'
    }
    return
  }
  $cursor = if ($Phase -eq 'verify') { 1 } else { 2 }
  if ($Restore.cursorAtOpen -ne $cursor -or $Restore.cursorAtExit -ne 2 -or
      $Restore.firstCorrect -ne 1 -or $Restore.secondCorrect -ne 1 -or
      $Restore.integrity -cne 'ok' -or $Restore.foreignKeyErrors -ne 0 -or
      $Restore.originalAndSafetyRetained -ne $true -or
      $Restore.databasePath -cne $Prepared.selectedDatabase -or
      $Ready.databasePath -cne $Prepared.selectedDatabase) {
    throw "Unexpected restored state for $Phase."
  }
}

Push-Location $project
try {
  Assert-AcceptanceBoot
  $installed = @(& $adb -s $Device shell pm path $application)
  if ($LASTEXITCODE -notin 0, 1) { throw 'Cannot check the installed acceptance package.' }
  if (!$installed) { Invoke-AcceptanceAdb install -r $apkPath | Out-Null }
  Invoke-AcceptanceAdb shell run-as $application mkdir -p $remoteBase | Out-Null
  Invoke-AcceptanceAdb shell run-as $application mkdir $owner | Out-Null
  $ownsRun = $true
  if ($installed) { Invoke-AcceptanceAdb install -r $apkPath | Out-Null }
  $installedSha = Get-InstalledApkSha256
  Invoke-AcceptanceAdb shell run-as $application mkdir $remoteRoot "$remoteRoot/package" | Out-Null
  Invoke-AcceptanceAdb shell run-as $application touch "$remoteRoot/.practice-process-test" | Out-Null
  # Android exposes the same user-0 sandbox through two mount paths.
  $rootAliases = $remoteRoot, $remoteRoot.Replace('/data/user/0/', '/data/data/')
  foreach ($name in @('manifest.json') + $payloadNames) {
    Send-PrivateFile (Join-Path $packagePath $name) "$remoteRoot/package/$name"
  }
  $prepared = $null
  $initialBook = $null
  $pids = [Collections.Generic.HashSet[int]]::new()
  $phases = @(
    foreach ($phase in 'prepare', 'verify', 'verify_again') {
      $current = & $checker @preflightArgs | ConvertFrom-Json
      if ($current.apkSha256 -cne $preflight.apkSha256) { throw 'The acceptance APK changed.' }
      Assert-AcceptanceBoot
      Invoke-AcceptanceAdb shell am force-stop $application | Out-Null
      $request = Join-Path $out "$phase-control.json"
      [ordered]@{ runId = $runId; phase = $phase; packageSha256 = $manifestSha } |
        ConvertTo-Json -Compress | Set-Content -LiteralPath $request -Encoding utf8
      Send-PrivateFile $request "$control.next"
      Invoke-AcceptanceAdb shell run-as $application mv "$control.next" $control | Out-Null

      $log = Join-Path $out "$phase.log"
      $clock = [Diagnostics.Stopwatch]::StartNew()
      # Stop the owned package explicitly after drive so its private data survives.
      & $flutter drive --debug --no-pub --keep-app-running --timeout=240 -d $Device --target $target --driver $driver --use-application-binary $apkPath *> $log
      if ($LASTEXITCODE -ne 0 -or !(Select-String -LiteralPath $log -SimpleMatch 'All tests passed.' -Quiet)) {
        throw "Flutter did not pass $phase. See $log."
      }
      $clock.Stop()
      $phaseApkSha = Get-InstalledApkSha256
      Invoke-AcceptanceAdb shell am force-stop $application | Out-Null
      $ready = Read-PrivateReceipt 'lexicon-runtime-ready.json' "$phase-ready.json"
      $restore = Read-PrivateReceipt "restore-$phase.json" "$phase-restore.json"
      if ($phase -eq 'prepare') {
        $receiptRoot = $rootAliases | Where-Object { "$_/support/vocabulary.db" -ceq $restore.originalDatabase }
        if (!$receiptRoot) { throw 'The database lies outside the isolated acceptance root.' }
      }
      Assert-RestorePhase $ready $restore $prepared $phase
      if (!$pids.Add($restore.pid)) { throw 'Each phase must have its own Android process.' }
      if ($phase -eq 'prepare') {
        $prepared = $restore
        $initialBook = $ready.wordbookId
      } elseif ($ready.wordbookId -ne $initialBook) {
        throw 'The installed local book ID changed between processes.'
      }

      $archive = Join-Path $out "$phase.tar"
      & $adb -s $Device exec-out run-as $application tar -cf - -C $remoteBase $runId > $archive
      if ($LASTEXITCODE -ne 0 -or (Get-Item -LiteralPath $archive).Length -eq 0) {
        throw "Cannot archive the isolated Android root for $phase."
      }
      [ordered]@{
        phase = $phase
        elapsedSeconds = [math]::Round($clock.Elapsed.TotalSeconds, 2)
        ready = $ready
        restore = $restore
        installedApkSha256 = $phaseApkSha
        archiveSha256 = Get-Sha256 $archive
        logSha256 = Get-Sha256 $log
      }
    }
  )
  $evidence = Join-Path $out 'run.json'
  $report = [ordered]@{
    format = 'wordbook.android-acceptance-restore-run.v2'
    runId = $runId
    remoteRoot = $remoteRoot
    receiptRoot = $receiptRoot
    apk = $preflight
    bootId = $bootId
    installedApkSha256 = $installedSha
    packageSha256 = $manifestSha
    phases = $phases
    physicalAndroidDeviceTested = !$Avd
    releaseAllowed = $false
    realUserMigrationAllowed = $false
  } | ConvertTo-Json -Depth 12
  [IO.File]::WriteAllText($evidence, $report.Replace([Environment]::NewLine, [string][char]10) + [char]10)
  $evidence
} finally {
  if ($ownsRun -and (& $adb -s $Device shell cat /proc/sys/kernel/random/boot_id) -ceq $bootId) {
    & $adb -s $Device shell am force-stop $application | Out-Null
    & $adb -s $Device shell run-as $application rm -f $control "$control.next" | Out-Null
    if ($LASTEXITCODE -eq 0) {
      & $adb -s $Device shell run-as $application rmdir $owner | Out-Null
    }
    & $adb -s $Device shell rm -f $transfer | Out-Null
  }
  Pop-Location
}
