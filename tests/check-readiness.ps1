param([Parameter(Mandatory = $true)][string]$ScratchRoot)

$ErrorActionPreference = "Stop"
$source = Split-Path $PSScriptRoot -Parent
$powershell = Join-Path $PSHOME "powershell.exe"
function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Probe([string]$OpenCode, [string]$Engram, [int]$Timeout = 10) {
    $output = & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $source "check-readiness.ps1") -OpenCodePath $OpenCode -EngramPath $Engram -TimeoutSeconds $Timeout 2>&1
    return @{ Code = $LASTEXITCODE; Output = ($output -join "`n") }
}
function Check-Pending($Result) {
    Assert ($Result.Output.Contains("Memory verification: pending")) "Probe must keep memory unverified"
    Assert (-not $Result.Output.Contains("Memory verification: verified")) "Version probes cannot verify memory"
}
try {
    Assert ([IO.Path]::IsPathRooted($ScratchRoot)) "Tests require an absolute external scratch path"
    Assert (-not (Test-Path -LiteralPath $ScratchRoot)) "Scratch must be new"
    $null = New-Item -ItemType Directory -Path $ScratchRoot
    $tools = Join-Path $ScratchRoot "fake tools & spaces"
    $null = New-Item -ItemType Directory -Path $tools
    $openCode = Join-Path $tools "opencode.cmd"
    $engram = Join-Path $tools "engram.cmd"
    [IO.File]::WriteAllText($openCode, "@echo off`r`nif not `"%~1`"==`"--version`" exit /b 7`r`necho opencode fixture`r`nexit /b 0`r`n")
    [IO.File]::WriteAllText($engram, "@echo off`r`nif not `"%~1`"==`"version`" exit /b 7`r`necho engram fixture`r`nexit /b 0`r`n")
    $sentinel = Join-Path $ScratchRoot "unchanged-record.json"
    [IO.File]::WriteAllText($sentinel, '{"goal":"synthetic fixture"}')
    $hash = (Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash

    $success = Probe $openCode $engram
    Assert ($success.Code -eq 0) ("Runnable version probes failed: " + $success.Output)
    Assert ($success.Output.Contains("opencode fixture") -and $success.Output.Contains("engram fixture")) "Both version commands must run"
    Check-Pending $success
    # Signed Windows where.exe supplies a real native argument-delivery probe.
    [IO.File]::WriteAllText((Join-Path $tools "version"), "synthetic lookup target")
    $originalPath = $env:PATH
    try {
        $env:PATH = $tools + ";" + $env:PATH
        $byName = Probe "opencode" "engram"
        Assert ($byName.Code -eq 0 -and $byName.Output.Contains("opencode fixture") -and $byName.Output.Contains("engram fixture")) "PATH discovery must select the synthetic tools"
        Check-Pending $byName
        $native = Probe $openCode (Join-Path ([Environment]::SystemDirectory) "where.exe")
    } finally {
        $env:PATH = $originalPath
    }
    Assert ($native.Code -eq 0 -and $native.Output.Contains((Join-Path $tools "version"))) "Native executable did not receive the version argument"
    Check-Pending $native
    $restrictedHarness = Join-Path $ScratchRoot "restricted-probe.ps1"
    [IO.File]::WriteAllText($restrictedHarness, @'
param([string]$Diagnostic, [string]$OpenCode, [string]$Engram)
$ExecutionContext.SessionState.LanguageMode = "ConstrainedLanguage"
& $Diagnostic -OpenCodePath $OpenCode -EngramPath $Engram
exit $LASTEXITCODE
'@)
    $restrictedOutput = & $powershell -NoProfile -ExecutionPolicy Bypass -File $restrictedHarness -Diagnostic (Join-Path $source "check-readiness.ps1") -OpenCode $openCode -Engram $engram 2>&1
    $restricted = @{ Code = $LASTEXITCODE; Output = ($restrictedOutput -join "`n") }
    Assert ($restricted.Code -eq 1 -and $restricted.Output.Contains("Diagnostic isolation unavailable")) "Unavailable process isolation must fail closed"
    Check-Pending $restricted

    $missing = Probe $openCode (Join-Path $tools "missing.exe")
    Assert ($missing.Code -eq 1) "Missing executable must block readiness"
    Assert ($missing.Output.Contains("FAIL: Engram")) "Missing executable must identify Engram"
    Check-Pending $missing

    $refused = Join-Path $tools "refused.cmd"
    [IO.File]::WriteAllText($refused, "@echo off`r`necho Synthetic application-control refusal 1>&2`r`nexit /b 9`r`n")
    $failure = Probe $openCode $refused
    Assert ($failure.Code -eq 1) "Nonzero version exit must block readiness"
    Assert ($failure.Output.Contains("exit 9") -and $failure.Output.Contains("Synthetic application-control refusal")) "Failure must preserve exit code and diagnostic output"
    Assert ($failure.Output.Contains("Do not disable security protections")) "Failure must not recommend a security bypass"
    Check-Pending $failure

    $invalid = Join-Path $tools "invalid.exe"
    [IO.File]::WriteAllText($invalid, "Synthetic non-executable fixture, not a real application.")
    $launchFailure = Probe $invalid $engram
    Assert ($launchFailure.Code -eq 1 -and $launchFailure.Output.Contains("FAIL: OpenCode")) "Process creation failure must identify the failed prerequisite"
    Check-Pending $launchFailure

    $empty = Join-Path $tools "empty.cmd"
    [IO.File]::WriteAllText($empty, "@echo off`r`nexit /b 0`r`n")
    $emptyResult = Probe $openCode $empty
    Assert ($emptyResult.Code -eq 1) "Empty version output must not pass a probe"
    Check-Pending $emptyResult

    $slow = Join-Path $tools "slow.cmd"
    [IO.File]::WriteAllText($slow, @'
@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -Command "$PID | Set-Content -LiteralPath '%~dp0slow-child.pid'; Start-Sleep -Seconds 30"
exit /b 0
'@)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $timeoutResult = Probe $openCode $slow 2
    $watch.Stop()
    Assert ($timeoutResult.Code -eq 1 -and $timeoutResult.Output.Contains("timed out")) "A stalled version command must fail within the probe deadline"
    Assert ($watch.Elapsed.TotalSeconds -lt 8) "Stalled wrapper exceeded the deadline and startup/cleanup allowance"
    $childId = [int](Get-Content -LiteralPath (Join-Path $tools "slow-child.pid") -Raw)
    Assert ($null -eq (Get-Process -Id $childId -ErrorAction SilentlyContinue)) "Stalled wrapper descendant survived cleanup"
    Check-Pending $timeoutResult
    $pipeHolder = Join-Path $tools "inherited-pipe.cmd"
    [IO.File]::WriteAllText($pipeHolder, @'
@echo off
start "" /b "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -Command "$PID | Set-Content -LiteralPath '%~dp0pipe-child.pid'; Start-Sleep -Seconds 30"
echo synthetic version
exit /b 0
'@)
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $inherited = Probe $openCode $pipeHolder 2
    $watch.Stop()
    Assert ($watch.Elapsed.TotalSeconds -lt 8) "Inherited output handles exceeded the deadline and startup/cleanup allowance"
    Assert ($inherited.Code -eq 1) "Unfinished output streams must fail the probe"
    $childId = [int](Get-Content -LiteralPath (Join-Path $tools "pipe-child.pid") -Raw)
    Assert ($null -eq (Get-Process -Id $childId -ErrorAction SilentlyContinue)) "Inherited-pipe descendant survived cleanup"
    Check-Pending $inherited
    Assert ((Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash -eq $hash) "Diagnostic changed synthetic records"
    Write-Output "PASS: version launches, missing/nonzero/unlaunchable/empty/timed-out tools, pending memory, and unchanged records."
    Write-Output "Synthetic fixtures only; not proof of Windows policy acceptance or live memory."
    Write-Output "Scratch retained for parent cleanup: $ScratchRoot"
    exit 0
} catch {
    Write-Output ("FAIL: " + $_.Exception.Message)
    Write-Output "Scratch retained for parent cleanup: $ScratchRoot"
    exit 1
}
