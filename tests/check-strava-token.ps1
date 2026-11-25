param([Parameter(Mandatory = $true)][string]$ScratchRoot)

$ErrorActionPreference = "Stop"
$template = Join-Path (Split-Path $PSScriptRoot -Parent) "template"
$powershell = Join-Path $PSHOME "powershell.exe"
function Assert($Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
try {
    Assert ([IO.Path]::IsPathRooted($ScratchRoot)) "Scratch must be absolute"
    Assert (-not (Test-Path -LiteralPath $ScratchRoot)) "Scratch must be new"
    $null = New-Item -ItemType Directory -Path $ScratchRoot
    foreach ($name in @("strava-token.ps1", "configure-strava.ps1", "start-coach.ps1")) {
        Assert (Test-Path -LiteralPath (Join-Path $template $name)) "Missing optional script: $name"
    }
    $stub = Join-Path $ScratchRoot "opencode-stub.exe"
    Add-Type -TypeDefinition @'
using System;
using System.IO;
public class CoachStub {
    public static int Main(string[] args) {
        string text = String.Join("\n", args) + "\nTOKEN=" +
            Environment.GetEnvironmentVariable("MCP_ACCESS_TOKEN") +
            "\nCWD=" + Environment.CurrentDirectory;
        File.WriteAllText(Environment.GetEnvironmentVariable("COACH_TEST_CAPTURE"), text);
        return 7;
    }
}
'@ -OutputAssembly $stub -OutputType ConsoleApplication
    $harness = Join-Path $ScratchRoot "harness.ps1"
    [IO.File]::WriteAllText($harness, @'
param([string]$Template, [string]$Mode, [string]$Workspace, [string]$Stub)
function Read-Host {
    param([string]$Prompt, [switch]$AsSecureString)
    if (-not $AsSecureString) { throw "Token prompt must be masked." }
    ConvertTo-SecureString $env:COACH_TEST_TOKEN -AsPlainText -Force
}
switch ($Mode) {
    "save" { & "$Template\configure-strava.ps1"; exit $LASTEXITCODE }
    "replace" { & "$Template\configure-strava.ps1" -Replace; exit $LASTEXITCODE }
    "strava" { & "$Template\start-coach.ps1" -Workspace $Workspace -OpenCodePath $Stub -WithStrava; exit $LASTEXITCODE }
    "strava-default" { & "$Template\start-coach.ps1" -Workspace $Workspace -WithStrava; exit $LASTEXITCODE }
    "plain" { & "$Template\start-coach.ps1" -Workspace $Workspace -OpenCodePath $Stub; exit $LASTEXITCODE }
}
'@)
    function Run([string]$Mode, [string]$HomePath, [string]$Token = "synthetic-token-alpha", [string]$Command = $stub) {
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = $powershell
        $info.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $harness +
            '" -Template "' + $template + '" -Mode ' + $Mode +
            ' -Workspace "' + $workspace + '" -Stub "' + $Command + '"'
        $info.UseShellExecute = $false
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.EnvironmentVariables.Clear()
        foreach ($key in @("OS", "SystemRoot", "WINDIR", "TEMP", "TMP")) {
            $value = [Environment]::GetEnvironmentVariable($key, "Process")
            if ($null -ne $value) { $info.EnvironmentVariables[$key] = $value }
        }
        # Never fall through to a real host OpenCode installation in PATH tests.
        $info.EnvironmentVariables["PATH"] = (Join-Path $env:SystemRoot "System32") + ";" +
            (Join-Path $env:SystemRoot "System32/WindowsPowerShell/v1.0")
        $info.EnvironmentVariables["PATHEXT"] = ".COM;.EXE;.BAT;.CMD"
        $info.EnvironmentVariables["LOCALAPPDATA"] = $HomePath
        $info.EnvironmentVariables["USERPROFILE"] = $HomePath
        $info.EnvironmentVariables["COACH_TEST_TOKEN"] = $Token
        $info.EnvironmentVariables["COACH_TEST_CAPTURE"] = $capture
        $info.EnvironmentVariables["MCP_ACCESS_TOKEN"] = "synthetic-ambient-token"
        $info.EnvironmentVariables["COACH_TEST_EXPAND"] = "unexpected-expansion"
        if ($Mode -eq "strava-default") {
            $info.EnvironmentVariables["PATH"] = (Split-Path $Command -Parent) + ";" + $info.EnvironmentVariables["PATH"]
        }
        $child = [Diagnostics.Process]::Start($info)
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        if (-not $child.WaitForExit(20000)) {
            $child.Kill()
            throw "Synthetic test child exceeded deadline"
        }
        $result = @{ Code = $child.ExitCode; Output = $stdout.Result + $stderr.Result }
        $child.Dispose()
        foreach ($secret in @($Token, "synthetic-token-alpha", "synthetic-token-beta", "synthetic-ambient-token")) {
            Assert ($secret.Length -eq 0 -or -not $result.Output.Contains($secret)) "Token leaked to output"
        }
        return $result
    }
    $workspace = Join-Path $ScratchRoot "workspace & %COACH_TEST_EXPAND% ! with spaces"
    $homePath = Join-Path $ScratchRoot "isolated-user"
    $otherHome = Join-Path $ScratchRoot "other-isolated-user"
    $capture = Join-Path $ScratchRoot "capture.txt"
    $null = New-Item -ItemType Directory -Path $workspace, $homePath, $otherHome
    $config = Join-Path $workspace "opencode.json"
    [IO.File]::WriteAllText($config, '{"mcp":{"servers":{}}}')
    $configHash = (Get-FileHash -LiteralPath $config).Hash
    $store = Join-Path $homePath "CyclingCoach/strava-token.xml"

    Assert ((Run "strava" $homePath).Code -eq 1) "Missing credential must fail"
    Assert (-not (Test-Path $capture)) "Missing credential launched OpenCode"
    Assert ((Run "save" $homePath).Code -eq 0) "Masked credential setup failed"
    Assert (Test-Path $store) "Encrypted credential was not saved outside workspace"
    $stored = [IO.File]::ReadAllText($store)
    Assert (-not $stored.Contains("synthetic-token-alpha")) "Credential is plaintext"
    Assert (-not (Get-Acl $store).AreAccessRulesProtected) "File should inherit its private directory ACL"
    $acl = Get-Acl (Split-Path $store -Parent)
    Assert $acl.AreAccessRulesProtected "Credential directory must not inherit broad access"
    $owner = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    foreach ($rule in $acl.Access) {
        Assert ($rule.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -eq $owner) "Unexpected credential directory principal"
    }
    $hash = (Get-FileHash $store).Hash
    Assert ((Run "save" $homePath "synthetic-token-beta").Code -eq 1) "Setup must not silently replace"
    Assert ((Get-FileHash $store).Hash -eq $hash) "Refused setup changed existing token"
    Assert ((Run "strava" $homePath).Code -eq 7) "Launcher must preserve child exit code"
    $text = [IO.File]::ReadAllText($capture)
    Assert ($text.Contains("--standalone`n$workspace`nTOKEN=synthetic-token-alpha")) "Private child did not receive stored token and exact workspace"
    Assert ($text.Contains("CWD=$workspace")) "Child did not start in chosen workspace"
    Assert ((Run "plain" $homePath).Code -eq 7) "Default launch failed"
    Assert (-not ([IO.File]::ReadAllText($capture)).Contains("synthetic-ambient-token")) "Default launch inherited ambient token"
    Assert (-not ([IO.File]::ReadAllText($capture)).Contains("synthetic-token-alpha")) "Default launch loaded credential"
    Assert ((Run "replace" $homePath "synthetic-token-beta").Code -eq 0) "Explicit token replacement failed"
    Assert ((Run "strava" $homePath).Code -eq 7) "Replaced credential launch failed"
    Assert (([IO.File]::ReadAllText($capture)).Contains("TOKEN=synthetic-token-beta")) "Replacement not loaded"
    $npmBin = Join-Path $ScratchRoot "npm & %COACH_TEST_EXPAND% ! bin"
    $null = New-Item -ItemType Directory -Path $npmBin
    Copy-Item -LiteralPath $stub -Destination (Join-Path $npmBin "opencode-stub.exe")
    $wrapper = Join-Path $npmBin "opencode.cmd"
    [IO.File]::WriteAllText($wrapper, "@echo off`r`n`"%~dp0opencode-stub.exe`" %*`r`nexit /b %errorlevel%`r`n")
    [IO.File]::WriteAllText((Join-Path $npmBin "opencode"), "# Synthetic non-Windows npm entry; never execute.")
    $cmdToken = "synthetic&percent%COACH_TEST_EXPAND%!beta"
    Assert ((Run "replace" $homePath $cmdToken).Code -eq 0) "Synthetic CMD-token rotation failed"
    $normalBin = Join-Path $ScratchRoot "npm bin"
    $null = New-Item -ItemType Directory -Path $normalBin
    foreach ($file in @("opencode.cmd", "opencode", "opencode-stub.exe")) {
        Copy-Item -LiteralPath (Join-Path $npmBin $file) -Destination $normalBin
    }
    foreach ($mode in @("strava", "strava-default")) {
        $selected = if ($mode -eq "strava-default") { Join-Path $normalBin "opencode.cmd" } else { $wrapper }
        $result = Run $mode $homePath $cmdToken $selected
        Assert ($result.Code -eq 7) ("npm CMD wrapper launch failed: " + $mode + " " + $result.Output)
        $text = [IO.File]::ReadAllText($capture)
        Assert ($text.StartsWith("--standalone`nTOKEN=$cmdToken")) "CMD wrapper arguments or token changed"
        Assert ($text.Contains("CWD=$workspace")) "CMD wrapper did not retain exact workspace"
    }
    Assert ((Run "plain" $homePath $cmdToken $wrapper).Code -eq 7) "No-token CMD launch failed"
    Assert (([IO.File]::ReadAllText($capture)).StartsWith("--standalone`nTOKEN=`n")) "No-token CMD launch received a token"
    Remove-Item -LiteralPath $capture
    Assert ((Run "strava" $otherHome).Code -eq 1) "Different storage profile must not borrow credentials"
    Assert (-not (Test-Path $capture)) "Missing second-profile token launched child"
    Assert ((Run "save" $otherHome "").Code -eq 1) "Empty token must be refused"
    Assert (-not (Test-Path (Join-Path $otherHome "CyclingCoach"))) "Empty token created storage"

    $originalAcl = Get-Acl $store
    $broadAcl = Get-Acl $store
    $users = [Security.Principal.SecurityIdentifier]::new("S-1-5-32-545")
    $broadAcl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($users, "Read", "Allow"))
    Set-Acl -LiteralPath $store -AclObject $broadAcl
    Assert ((Run "strava" $homePath).Code -eq 1) "Broad credential ACL must be refused"
    Assert (-not (Test-Path $capture)) "Broad credential ACL launched child"
    Set-Acl -LiteralPath $store -AclObject $originalAcl

    $repo = Join-Path $ScratchRoot "repository-fixture"
    $scripts = Join-Path $repo "scripts"
    $repoHome = Join-Path $repo "private"
    $null = New-Item -ItemType Directory -Path $scripts, $repoHome, (Join-Path $repo ".git")
    foreach ($name in @("strava-token.ps1", "configure-strava.ps1", "start-coach.ps1")) {
        Copy-Item -LiteralPath (Join-Path $template $name) -Destination $scripts
    }
    $originalTemplate = $template
    try {
        $template = $scripts
        Assert ((Run "save" $repoHome).Code -eq 1) "Credential storage anywhere inside the source repository must be refused"
        Assert (-not (Test-Path (Join-Path $repoHome "CyclingCoach"))) "Repository-contained credentials were created"
    } finally { $template = $originalTemplate }

    [IO.File]::WriteAllText($store, "invalid synthetic credential")
    Assert ((Run "strava" $homePath).Code -eq 1) "Corrupt store must fail closed"
    Assert (-not (Test-Path $capture)) "Corrupt store launched child"
    Assert ((Run "plain" $homePath).Code -eq 7) "No-token launch must ignore a corrupt store"
    Assert (-not ([IO.File]::ReadAllText($capture)).Contains("synthetic-ambient-token")) "No-token launch inherited ambient token"
    Assert ((Get-FileHash $config).Hash -eq $configHash) "Workspace configuration changed"
    Assert (@(Get-ChildItem -LiteralPath $workspace -Force).Count -eq 1) "Credential leaked into workspace"
    Write-Output "PASS: synthetic encrypted storage, private ACL, non-overwrite/rotation, child-only token, explicit opt-in, standalone launch, exit status, empty/corrupt/missing/broad-ACL/repository-storage refusal and unchanged workspace."
    Write-Output "Scratch retained: $ScratchRoot"
    exit 0
} catch {
    Write-Output ("FAIL: " + $_.Exception.Message)
    Write-Output "Scratch retained: $ScratchRoot"
    exit 1
}
