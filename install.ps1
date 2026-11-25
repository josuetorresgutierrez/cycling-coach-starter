<#
.SYNOPSIS
Creates a fresh local cycling-coach workspace without modifying existing files.
.DESCRIPTION
Requires Windows PowerShell 5.1+, OpenCode and Engram on PATH.
Copies only an explicit public template allowlist. Does not download software,
run global setup, contact services, initialize Git, or verify live memory.
Existing destinations, network paths (including mapped drives), unrecognized
drive types and reparse-point ancestors are refused before installation.
.PARAMETER Destination
Absolute path of a new workspace on a local Windows drive. Its parent must exist.
.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Destination "$HOME\cycling-coach"
#>
[CmdletBinding()]
param([Parameter(Mandatory = $true)][ValidateNotNullOrEmpty()][string]$Destination)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0
$stage = $null
function Assert-NoReparsePoint([string]$Path) {
    $current = [IO.Path]::GetFullPath($Path)
    while ($current) {
        $item = Get-Item -LiteralPath $current -Force
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw "Reparse points are not supported in installation paths."
        }
        $parent = Split-Path -Path $current -Parent
        if ($parent -eq $current) { break }
        $current = $parent
    }
}
try {
    if ($PSVersionTable.PSVersion -lt [version]"5.1" -or $env:OS -ne "Windows_NT") {
        throw "This installer supports Windows PowerShell 5.1 or later on Windows."
    }
    if ($Destination -notmatch '^[a-zA-Z]:[\\/]') {
        throw "Destination must be an absolute local Windows drive path."
    }
    $target = [IO.Path]::GetFullPath($Destination).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $drive = New-Object -TypeName System.IO.DriveInfo -ArgumentList ([IO.Path]::GetPathRoot($Destination))
    if ($drive.DriveType -notin @([IO.DriveType]::Fixed, [IO.DriveType]::Removable, [IO.DriveType]::Ram, [IO.DriveType]::CDRom)) {
        throw "Destination drive must be local; network or unrecognized drives are not supported."
    }
    if (Test-Path -LiteralPath $target) { throw "Destination already exists; no files were changed." }
    $parent = Split-Path -Path $target -Parent
    if (-not $parent -or -not (Test-Path -LiteralPath $parent -PathType Container)) {
        throw "Destination parent must already exist."
    }
    Assert-NoReparsePoint $parent
    foreach ($name in @("opencode", "engram")) {
        if (-not (Get-Command $name -CommandType Application -ErrorAction SilentlyContinue)) {
            throw "Missing prerequisite: $name on PATH. See README.md; no setup was performed."
        }
    }
    $template = Join-Path $PSScriptRoot "template"
    $files = @(
        ".gitignore", "AGENTS.md", "opencode.json",
        "strava-token.ps1", "configure-strava.ps1", "start-coach.ps1",
        ".opencode/agents/cycling-coach.md",
        ".opencode/skills/adaptive-cycling/SKILL.md",
        ".opencode/skills/adaptive-cycling/references/workflow.md",
        "data/profile.json", "data/plan.json", "data/journal.json",
        "data/decisions.md", "knowledge/README.md"
    )
    foreach ($file in $files) {
        $inputPath = Join-Path $template $file
        if (-not (Test-Path -LiteralPath $inputPath -PathType Leaf)) {
            throw "Required template file is missing: $file"
        }
        Assert-NoReparsePoint $inputPath
    }
    $stage = Join-Path $parent (".coach-stage-" + [guid]::NewGuid().ToString("N"))
    if (Test-Path -LiteralPath $stage) { throw "Staging path already exists." }
    $null = [IO.Directory]::CreateDirectory($stage)
    foreach ($file in $files) {
        $outputPath = Join-Path $stage $file
        $null = [IO.Directory]::CreateDirectory((Split-Path -Path $outputPath -Parent))
        [IO.File]::Copy((Join-Path $template $file), $outputPath, $false)
    }
    $memoryDirectory = Join-Path $stage ".engram"
    $null = [IO.Directory]::CreateDirectory($memoryDirectory)
    $identity = @{ project_name = ("cycling-coach-" + [guid]::NewGuid().ToString("N")) } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $memoryDirectory "config.json"), $identity, [Text.UTF8Encoding]::new($false))
    Assert-NoReparsePoint $parent
    [IO.Directory]::Move($stage, $target)
    $stage = $null
    Write-Output "Workspace files prepared."
    Write-Output "Memory verification: pending (MCP connection, runtime tools, save, and new-session recall)."
    Write-Output "No global configuration, credentials, existing athlete records, or remote services were changed."
    Write-Output "Open the destination in OpenCode and follow the memory verification steps in README.md."
    exit 0
} catch {
    Write-Output ("FAIL: " + $_.Exception.Message)
    exit 1
} finally {
    if ($stage -and (Test-Path -LiteralPath $stage)) {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
