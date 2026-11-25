<#
.SYNOPSIS
Starts a private OpenCode process, optionally loading the saved Strava MCP token.
.DESCRIPTION
Does not add MCP endpoints or edit configuration. -WithStrava supplies
MCP_ACCESS_TOKEN only to the child. Default launch removes that variable.
Supports native .exe installations and npm .cmd wrappers.
Only launch trusted OpenCode configurations, plugins and MCP servers.
#>
[CmdletBinding()]
param(
    [string]$Workspace = $PSScriptRoot,
    [switch]$WithStrava,
    [string]$OpenCodePath = "opencode"
)

$ErrorActionPreference = "Stop"
$credential = $null
$process = $null
$info = $null
$code = 1
$stage = "workspace validation"
try {
    . (Join-Path $PSScriptRoot "strava-token.ps1")
    Assert-CoachLocalPath $Workspace
    $workspacePath = [IO.Path]::GetFullPath($Workspace)
    if (-not (Test-Path -LiteralPath $workspacePath -PathType Container)) { throw "Workspace is missing." }
    $stage = "executable selection"
    $executables = @(Get-Command -Name $OpenCodePath -CommandType Application -ErrorAction Stop |
        Where-Object { [IO.Path]::GetExtension($_.Source) -in @(".exe", ".cmd") })
    if ($executables.Count -eq 0) {
        throw "Select an OpenCode executable or npm CMD wrapper."
    }
    # Keep normal PATH precedence; ignore npm's separate extensionless Unix shim.
    $command = $executables[0].Source
    if ($command -match '["\r\n]') { throw "Invalid executable path." }
    $stage = "credential validation"
    if ($WithStrava) { $credential = Read-CoachStravaToken $workspacePath }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.WorkingDirectory = $workspacePath
    $info.UseShellExecute = $false
    if ([IO.Path]::GetExtension($command) -ieq ".cmd") {
        $info.FileName = Join-Path $env:SystemRoot "System32/cmd.exe"
        # No user data or token is interpolated into CMD syntax. Variable
        # expansion is non-recursive; the workspace is supplied only as cwd.
        $info.EnvironmentVariables["COACH_OPENCODE_COMMAND"] = $command
        $info.Arguments = '/d /v:off /e:on /s /c ""%COACH_OPENCODE_COMMAND%" --standalone"'
    } else {
        $info.FileName = $command
        $quotedPath = '"' + [regex]::Replace($workspacePath, '(\\+)$', '$1$1') + '"'
        $info.Arguments = "--standalone $quotedPath"
    }
    $info.EnvironmentVariables.Remove("MCP_ACCESS_TOKEN")
    if ($WithStrava) {
        $plain = $credential.GetNetworkCredential().Password
        if ([string]::IsNullOrWhiteSpace($plain) -or $plain -match '[\r\n]') { throw "Invalid token." }
        $info.EnvironmentVariables["MCP_ACCESS_TOKEN"] = $plain
        $plain = $null
    }
    $stage = "process startup"
    $process = [Diagnostics.Process]::Start($info)
    # The child already has its environment; do not retain this extra reference.
    $info.EnvironmentVariables.Remove("MCP_ACCESS_TOKEN")
    if ($null -ne $credential) { $credential.Password.Dispose(); $credential = $null }
    $stage = "child execution"
    $process.WaitForExit()
    $code = $process.ExitCode
} catch {
    Write-Output "FAIL: Coach launch refused or failed at $stage. Check the workspace, executable and optional encrypted token. No token was printed."
    $code = 1
} finally {
    $plain = $null
    if ($null -ne $info) { $info.EnvironmentVariables.Remove("MCP_ACCESS_TOKEN") }
    if ($null -ne $credential) { $credential.Password.Dispose() }
    if ($null -ne $process) { $process.Dispose() }
}
exit $code
