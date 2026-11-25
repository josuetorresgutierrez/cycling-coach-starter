<#
.SYNOPSIS
Stores a Strava MCP bearer token encrypted for this Windows user and computer.
.DESCRIPTION
Prompts with masked input. Does not configure an endpoint or contact Strava.
Existing credentials require explicit -Replace. No plaintext token parameter.
#>
[CmdletBinding()]
param([string]$Workspace = $PSScriptRoot, [switch]$Replace)

$ErrorActionPreference = "Stop"
$token = $null
try {
    . (Join-Path $PSScriptRoot "strava-token.ps1")
    $path = Get-CoachStravaTokenPath $Workspace
    if ((Test-Path -LiteralPath $path) -and -not $Replace) {
        throw "A token already exists. Use -Replace to rotate it."
    }
    $token = Read-Host "Strava MCP connection token (input is hidden)" -AsSecureString
    Save-CoachStravaToken -Token $token -Workspace $Workspace -Replace:$Replace
    Write-Output "Strava MCP token encrypted for this Windows user and computer."
    Write-Output "No endpoint, workspace configuration or remote service was changed."
    exit 0
} catch {
    Write-Output "FAIL: Token setup refused or failed. Check local storage permissions and use -Replace only for intentional rotation. No token was printed."
    exit 1
} finally {
    if ($null -ne $token) { $token.Dispose() }
}
