param([Parameter(Mandatory = $true)][string]$ScratchRoot)

$ErrorActionPreference = "Stop"
$source = Split-Path $PSScriptRoot -Parent
$powershell = Join-Path $PSHOME "powershell.exe"
function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Install([string]$Destination, [string]$ScriptPath = (Join-Path $source "install.ps1")) {
    $output = & $powershell -NoProfile -ExecutionPolicy Bypass -File $ScriptPath -Destination $Destination 2>&1
    return @{ Code = $LASTEXITCODE; Output = ($output -join "`n") }
}
try {
    Assert ([IO.Path]::IsPathRooted($ScratchRoot)) "Tests require an absolute external scratch path"
    Assert (-not (Test-Path -LiteralPath $ScratchRoot)) "Scratch must be new"
    $null = New-Item -ItemType Directory -Path $ScratchRoot
    $destination = Join-Path $ScratchRoot "athlete with spaces"
    $first = Install $destination
    Assert ($first.Code -eq 0) ("Fresh installation failed: " + $first.Output)
    $profilePath = Join-Path $destination "data/profile.json"
    Assert (Test-Path -LiteralPath $profilePath) "Fresh records must be initialized"
    foreach ($script in @("strava-token.ps1", "configure-strava.ps1", "start-coach.ps1")) {
        $installedScript = Join-Path $destination $script
        Assert (Test-Path -LiteralPath $installedScript -PathType Leaf) "Optional script was not installed: $script"
        Assert ((Get-FileHash -LiteralPath $installedScript).Hash -eq (Get-FileHash -LiteralPath (Join-Path $source "template/$script")).Hash) "Optional script differs from public template: $script"
    }
    $projectPath = Join-Path $destination ".engram/config.json"
    $project = Get-Content -LiteralPath $projectPath -Raw | ConvertFrom-Json
    Assert ($project.project_name -match '^cycling-coach-[a-f0-9]{32}$') "Memory must have a distinct stable workspace identity"
    Assert ($first.Output.Contains("Memory verification: pending")) "Installation must not claim live memory readiness"

    # A synthetic populated record tests preservation without reading real athlete data.
    [IO.File]::WriteAllText($profilePath, '{"goal":"fixture goal","timezone":"Europe/Madrid"}')
    $before = (Get-FileHash -LiteralPath $profilePath -Algorithm SHA256).Hash
    $identityBefore = [IO.File]::ReadAllText($projectPath)
    $repeat = Install $destination
    Assert ($repeat.Code -eq 1) "Repeated installation must refuse an existing workspace"
    Assert ($repeat.Output.Contains("Destination already exists")) "Refusal must explain the non-overwrite rule"
    Assert ((Get-FileHash -LiteralPath $profilePath -Algorithm SHA256).Hash -eq $before) "Existing athlete records changed"
    Assert ([IO.File]::ReadAllText($projectPath) -ceq $identityBefore) "Existing memory identity changed"

    $second = Join-Path $ScratchRoot "second athlete"
    Assert ((Install $second).Code -eq 0) "Second fresh workspace failed"
    $secondProject = Get-Content -LiteralPath (Join-Path $second ".engram/config.json") -Raw | ConvertFrom-Json
    Assert ($project.project_name -ne $secondProject.project_name) "Separate installations must not share a memory namespace"

    $fixture = Join-Path $ScratchRoot "package fixture"
    $null = New-Item -ItemType Directory -Path $fixture
    Copy-Item -LiteralPath (Join-Path $source "install.ps1") -Destination $fixture
    Copy-Item -LiteralPath (Join-Path $source "template") -Destination $fixture -Recurse -Force
    $private = Join-Path $fixture "template/knowledge/private"
    $null = New-Item -ItemType Directory -Path $private
    [IO.File]::WriteAllText((Join-Path $private "do-not-copy.txt"), "synthetic private canary")
    [IO.File]::WriteAllText((Join-Path $fixture "template/.env"), "SYNTHETIC_SECRET=not-a-real-credential")
    $third = Join-Path $ScratchRoot "allowlist athlete"
    $copied = Install $third (Join-Path $fixture "install.ps1")
    Assert ($copied.Code -eq 0) "Allowlisted fixture install failed"
    Assert (-not (Test-Path -LiteralPath (Join-Path $third "knowledge/private/do-not-copy.txt"))) "Private source leaked"
    Assert (-not (Test-Path -LiteralPath (Join-Path $third ".env"))) "Environment file leaked"

    Remove-Item -LiteralPath (Join-Path $fixture "template/data/plan.json")
    $broken = Join-Path $ScratchRoot "broken athlete"
    Assert ((Install $broken (Join-Path $fixture "install.ps1")).Code -eq 1) "Missing template must fail"
    Assert (-not (Test-Path -LiteralPath $broken)) "Failed preflight created a partial destination"
    $absentParent = Join-Path $ScratchRoot "absent-parent/athlete"
    Assert ((Install $absentParent).Code -eq 1) "Missing parent must fail without creating ancestors"
    Assert (-not (Test-Path -LiteralPath (Split-Path $absentParent -Parent))) "Installer created unapproved ancestor paths"
    # Override only drive classification in a child process; never map or contact a network drive.
    $driveHarness = Join-Path $ScratchRoot "drive-type-harness.ps1"
    [IO.File]::WriteAllText($driveHarness, @'
param([string]$ScriptPath, [string]$Destination, [string]$SimulatedDriveType)
function New-Object {
    param([string]$TypeName, [object[]]$ArgumentList)
    if ($TypeName -ne "System.IO.DriveInfo") { throw "Unexpected mocked constructor." }
    if ($ArgumentList.Count -ne 1 -or $ArgumentList[0] -cne [IO.Path]::GetPathRoot($Destination)) {
        throw "Drive classification must receive the destination root."
    }
    if ($SimulatedDriveType -eq "Error") { throw "Simulated drive lookup failure." }
    return [pscustomobject]@{ DriveType = [IO.DriveType]$SimulatedDriveType }
}
& $ScriptPath -Destination $Destination
exit $LASTEXITCODE
'@)
    $sentinel = Join-Path $ScratchRoot "drive-boundary-sentinel.txt"
    [IO.File]::WriteAllText($sentinel, "unchanged")
    $sentinelHash = (Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash
    foreach ($driveType in @("Network", "Unknown", "NoRootDirectory", "Error")) {
        $denied = Join-Path $ScratchRoot ("denied-drive-" + $driveType)
        $output = & $powershell -NoProfile -ExecutionPolicy Bypass -File $driveHarness -ScriptPath (Join-Path $source "install.ps1") -Destination $denied -SimulatedDriveType $driveType 2>&1
        $code = $LASTEXITCODE
        $message = if ($driveType -eq "Error") { "Simulated drive lookup failure." } else { "Destination drive must be local; network or unrecognized drives are not supported." }
        Assert ($code -eq 1) ("Simulated " + $driveType + " drive must fail")
        Assert (($output -join "`n") -ceq ("FAIL: " + $message)) ("Unexpected " + $driveType + " refusal")
        Assert (-not (Test-Path -LiteralPath $denied)) "Rejected drive created a destination"
        Assert ((Get-FileHash -LiteralPath $sentinel -Algorithm SHA256).Hash -eq $sentinelHash) "Drive refusal changed sibling data"
        Assert (@(Get-ChildItem -LiteralPath $ScratchRoot -Directory -Filter ".coach-stage-*").Count -eq 0) "Drive refusal leaked staging"
    }
    Assert (@(Get-ChildItem -LiteralPath $ScratchRoot -Directory -Filter ".coach-stage-*").Count -eq 0) "Staging directory leaked"
    Write-Output "PASS: fresh installs, spaced paths, distinct memory identity, populated/repeated-install preservation, private-file exclusion, failed preflight, and simulated nonlocal/unknown drive refusal."
    Write-Output "Scratch retained for parent cleanup: $ScratchRoot"
    exit 0
} catch {
    Write-Output ("FAIL: " + $_.Exception.Message)
    Write-Output "Scratch retained for parent cleanup: $ScratchRoot"
    exit 1
}
