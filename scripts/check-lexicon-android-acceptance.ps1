param(
  [Parameter(Mandatory)][string]$Apk,
  [ValidatePattern('^[A-Za-z0-9_.:-]+$')][string]$Device,
  [ValidatePattern('^[A-Za-z0-9_.-]+$')][string]$Avd
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
. (Join-Path $PSScriptRoot 'tooling-env.ps1')
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$sdk = Resolve-ProjectAndroidSdkRoot -ProjectRoot $project
if (!$sdk) { throw 'The Android SDK was not found.' }
if ($Avd -and $Device -notmatch '^emulator-\d+$') {
  throw 'An explicit emulator serial is required with -Avd.'
}

$candidate = Get-Item -LiteralPath $Apk
if ($candidate.PSIsContainer -or $candidate.Extension -ine '.apk') { throw 'Expected an APK file.' }
$windows = Test-ProjectHostIsWindows
$aaptName = if ($windows) { 'aapt.exe' } else { 'aapt' }
$aapt = Get-ChildItem -LiteralPath (Join-Path $sdk 'build-tools') -Directory |
  Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
  Sort-Object { [version]$_.Name } -Descending |
  ForEach-Object { Join-Path $_.FullName $aaptName } |
  Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
  Select-Object -First 1
if (!$aapt) { throw 'The Android SDK build tools do not provide aapt.' }

$manifest = @(& $aapt dump badging $candidate.FullName)
if ($LASTEXITCODE -ne 0) { throw 'Could not read the APK manifest.' }
$package = [regex]::Match(($manifest -join "`n"), "(?m)^package: name='([^']+)'").Groups[1].Value
$expected = 'group.zn.xianyushengxi.lexiconacceptance'
if ($package -cne $expected -or 'application-debuggable' -cnotin $manifest) {
  throw "Expected a debuggable lexicon acceptance APK with package $expected."
}

$deviceInfo = $null
if ($Device) {
  $adbName = if ($windows) { 'adb.exe' } else { 'adb' }
  $adb = Join-Path $sdk "platform-tools/$adbName"
  function Read-DeviceValue {
    $value = @(& $adb -s $Device @args)
    if ($LASTEXITCODE -ne 0) { throw "ADB could not read $args from the selected device." }
    return ($value -join "`n").Trim()
  }
  $booted = (Read-DeviceValue get-state) -ceq 'device' -and
    (Read-DeviceValue shell getprop sys.boot_completed) -ceq '1'
  $qemu = (Read-DeviceValue shell getprop ro.kernel.qemu) -ceq '1' -or
    (Read-DeviceValue shell getprop ro.boot.qemu) -ceq '1'
  if ($Avd) {
    $currentAvd = ((Read-DeviceValue emu avd name) -split '\r?\n')[0].Trim()
    if (!$booted -or !$qemu -or $currentAvd -cne $Avd) {
      throw 'Expected the explicitly named, booted Android test emulator.'
    }
  } elseif (!$booted -or $qemu -or $Device -match '^emulator-') {
      throw 'Expected a booted physical Android device.'
  }
  if ((Read-DeviceValue shell settings get global airplane_mode_on) -cne '1' -or
      (Read-DeviceValue shell settings get global wifi_on) -cne '0' -or
      (Read-DeviceValue shell settings get global mobile_data) -cne '0' -or
      (Read-DeviceValue shell ip route)) {
    throw 'Expected the selected Android device to be offline.'
  }
  $abi = Read-DeviceValue shell getprop ro.product.cpu.abi
  $archive = [IO.Compression.ZipFile]::OpenRead($candidate.FullName)
  try {
    if (!$archive.GetEntry("lib/$abi/libflutter.so")) { throw "Acceptance APK has no Flutter engine for $abi." }
  } finally {
    $archive.Dispose()
  }
  $deviceInfo = [ordered]@{
    scope = if ($Avd) { 'isolated_android_emulator_preflight' } else { 'physical_android_preflight' }
    api = Read-DeviceValue shell getprop ro.build.version.sdk
    abi = $abi
  }
  if ($Avd) { $deviceInfo['avd'] = $Avd }
}

[ordered]@{
  format = 'wordbook.android-acceptance-preflight.v1'
  applicationId = $package
  debuggable = $true
  apkSha256 = (Get-FileHash -LiteralPath $candidate.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
  device = $deviceInfo
  physicalAndroidDeviceTested = $false
  releaseAllowed = $false
} | ConvertTo-Json -Depth 4
