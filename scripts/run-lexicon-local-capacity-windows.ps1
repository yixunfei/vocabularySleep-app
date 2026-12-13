param(
    [Parameter(Mandatory)][string]$RunDirectory,
    [Parameter(Mandatory)][string]$Fixture,
    [Parameter(Mandatory)][ValidatePattern('^[a-f0-9]{64}$')][string]$FixtureSha256,
    [ValidateSet('legacy', 'canonical', IgnoreCase = $false)][string[]]$Model = @('legacy', 'canonical'),
    [switch]$ProjectedReferences,
    [ValidateSet('install', 'reopen', IgnoreCase = $false)][string[]]$Phase = @('install', 'reopen')
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false
if ($env:OS -ne 'Windows_NT') { throw 'Windows Flutter desktop is required.' }
. (Join-Path $PSScriptRoot 'tooling-env.ps1')
$project = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
$flutter = Resolve-ProjectFlutterCommand -ProjectRoot $project
$base = (Resolve-Path -LiteralPath $RunDirectory).Path
$fixturePath = (Resolve-Path -LiteralPath $Fixture).Path
if ((Get-FileHash -LiteralPath $fixturePath).Hash.ToLowerInvariant() -cne $FixtureSha256) {
    throw 'Capacity fixture digest mismatch.'
}
$fixtureBooks = (Get-Content -LiteralPath $fixturePath -Raw -Encoding UTF8 | ConvertFrom-Json).books
$eligible = @($fixtureBooks | Where-Object { $_.package })
$held = @($fixtureBooks | Where-Object { !$_.package } | ForEach-Object { $_.name })
if ($ProjectedReferences -and $Model -cnotcontains 'canonical') { throw 'Projected references require a canonical run.' }
$names = @('PRACTICE_PROCESS_TEST_BASE', 'PRACTICE_PROCESS_TEST_ROOT', 'LEXICON_CAPACITY_FIXTURE',
           'LEXICON_CAPACITY_FIXTURE_SHA256', 'LEXICON_CAPACITY_MODE', 'LEXICON_CAPACITY_PHASE',
           'LEXICON_SCALE_PROJECTED_REFERENCES')
$environment = @{}
foreach ($name in $names) { $environment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
Push-Location $project
try {
    $env:PRACTICE_PROCESS_TEST_BASE = $base
    $env:LEXICON_CAPACITY_FIXTURE = $fixturePath
    $env:LEXICON_CAPACITY_FIXTURE_SHA256 = $FixtureSha256
    foreach ($mode in $Model) {
        $root = Join-Path $base $mode
        $marker = Join-Path $root '.practice-process-test'
        if ($Phase -ccontains 'install') {
            New-Item -ItemType Directory -Path $root -ErrorAction Stop | Out-Null
            New-Item -ItemType File -Path $marker -ErrorAction Stop | Out-Null
        }
        if (!(Test-Path -LiteralPath $marker -PathType Leaf)) { throw 'A marked model directory is required.' }
        $env:PRACTICE_PROCESS_TEST_ROOT = $root
        $env:LEXICON_CAPACITY_MODE = $mode
        $projected = $ProjectedReferences.IsPresent -and $mode -ceq 'canonical'
        $env:LEXICON_SCALE_PROJECTED_REFERENCES = if ($projected) { '1' } else { '0' }
        foreach ($step in $Phase) {
            $log = Join-Path $root "$step.log"
            if (Test-Path -LiteralPath $log) { throw "Existing phase log: $log" }
            $env:LEXICON_CAPACITY_PHASE = $step
            Write-Host "Windows local capacity $mode $step"
            & $flutter test integration_test/lexicon_local_capacity_test.dart -d windows --no-pub --reporter expanded *> $log
            $exitCode = $LASTEXITCODE
            Get-Content -LiteralPath $log -Tail 12
            if ($exitCode -ne 0 -or !(Select-String -LiteralPath $log -SimpleMatch 'All tests passed!' -Quiet)) {
                throw "Native capacity run failed with exit code $exitCode. See $log."
            }
            $proof = Get-Content -LiteralPath (Join-Path $root "local-capacity-$step.json") -Raw | ConvertFrom-Json
            $cursor = if ($step -ceq 'install') { 1 } else { 2 }
            if ($proof.failure -or $proof.platform -cne 'windows' -or $proof.mode -cne $mode -or
                $proof.phase -cne $step -or $proof.fixtureSha256 -cne $FixtureSha256 -or
                $proof.books.Count -ne $eligible.Count -or ($proof.heldBooks -join '|') -cne ($held -join '|') -or
                $proof.practice.cursor -ne $cursor -or $proof.projectedReferences -ne $projected) {
                throw "Unexpected capacity proof for $mode $step."
            }
            for ($i = 0; $i -lt $eligible.Count; $i++) {
                if ($proof.books[$i].bookId -cne $eligible[$i].bookId -or $proof.books[$i].words -ne $eligible[$i].items) {
                    throw "Capacity book or item count differs for $mode $step at index $i."
                }
            }
        }
    }
} finally {
    foreach ($entry in $environment.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($entry.Key, $entry.Value, 'Process')
    }
    Pop-Location
}
