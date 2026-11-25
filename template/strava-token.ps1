# Shared Windows-only credential helpers. Dot-source from the optional entry points.
function Assert-CoachLocalPath([string]$Path) {
    if ($env:OS -ne "Windows_NT" -or $PSVersionTable.PSVersion -lt [version]"5.1") {
        throw "Windows PowerShell 5.1 or later is required."
    }
    if ($Path -notmatch '^[a-zA-Z]:[\\/]') { throw "A local absolute path is required." }
    $current = [IO.Path]::GetFullPath($Path)
    if ([IO.DriveInfo]::new([IO.Path]::GetPathRoot($current)).DriveType -ne [IO.DriveType]::Fixed) {
        throw "Credential storage requires a fixed local drive."
    }
    while ($current) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
                throw "Reparse points are not supported."
            }
        }
        $parent = Split-Path -Path $current -Parent
        if ($parent -eq $current) { break }
        $current = $parent
    }
}

function Get-CoachStravaTokenPath([string]$Workspace = $PSScriptRoot) {
    if ([string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) { throw "LOCALAPPDATA is required." }
    $directory = Join-Path $env:LOCALAPPDATA "CyclingCoach"
    Assert-CoachLocalPath $directory
    $directory = [IO.Path]::GetFullPath($directory)
    foreach ($boundary in @($PSScriptRoot, $Workspace)) {
        $boundaryPath = [IO.Path]::GetFullPath($boundary)
        $ancestor = $boundaryPath
        while ($ancestor) {
            if (Test-Path -LiteralPath (Join-Path $ancestor ".git")) {
                $boundaryPath = $ancestor
                break
            }
            $parent = Split-Path $ancestor -Parent
            if ($parent -eq $ancestor) { break }
            $ancestor = $parent
        }
        $root = $boundaryPath.TrimEnd("\") + "\"
        if (($directory + "\").StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Credentials must remain outside the workspace."
        }
    }
    return Join-Path $directory "strava-token.xml"
}

function Assert-CoachPrivateAcl([string]$Path) {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ne $sid.Value) {
        throw "Unexpected credential owner."
    }
    foreach ($rule in $acl.Access) {
        if ($rule.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -ne $sid.Value) {
            throw "Credential access is not private to the current user."
        }
    }
    if (@($acl.Access).Count -eq 0) { throw "Credential access rules are missing." }
}

function Initialize-CoachCredentialDirectory([string]$Directory) {
    Assert-CoachLocalPath $Directory
    if (-not (Test-Path -LiteralPath $Directory)) {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $acl = New-Object Security.AccessControl.DirectorySecurity
        $acl.SetOwner($sid)
        $acl.SetAccessRuleProtection($true, $false)
        $rule = New-Object Security.AccessControl.FileSystemAccessRule(
            $sid, "FullControl", "ContainerInherit, ObjectInherit", "None", "Allow")
        $acl.AddAccessRule($rule)
        $null = [IO.Directory]::CreateDirectory($Directory, $acl)
    }
    if (-not (Get-Item -LiteralPath $Directory -Force).PSIsContainer) {
        throw "Credential storage is not a directory."
    }
    Assert-CoachPrivateAcl $Directory
    if (-not (Get-Acl -LiteralPath $Directory).AreAccessRulesProtected) {
        throw "Credential directory must not inherit access rules."
    }
}

function Save-CoachStravaToken(
    [Security.SecureString]$Token, [string]$Workspace, [switch]$Replace
) {
    if ($null -eq $Token -or $Token.Length -eq 0) { throw "An empty token cannot be saved." }
    $path = Get-CoachStravaTokenPath $Workspace
    $directory = Split-Path $path -Parent
    Initialize-CoachCredentialDirectory $directory
    $exists = Test-Path -LiteralPath $path
    if ($exists) {
        Assert-CoachLocalPath $path
        Assert-CoachPrivateAcl $path
        if (-not $Replace) { throw "A token already exists. Use -Replace to rotate it." }
    }
    $temporary = Join-Path $directory ([guid]::NewGuid().ToString("N") + ".xml")
    try {
        $credential = New-Object Management.Automation.PSCredential("strava-mcp", $Token)
        $credential | Export-Clixml -LiteralPath $temporary -NoClobber -ErrorAction Stop
        # Elevated Windows sessions may otherwise assign Administrators as owner.
        $fileAcl = Get-Acl -LiteralPath $temporary -ErrorAction Stop
        $fileAcl.SetOwner([Security.Principal.WindowsIdentity]::GetCurrent().User)
        Set-Acl -LiteralPath $temporary -AclObject $fileAcl -ErrorAction Stop
        Assert-CoachPrivateAcl $temporary
        if ($exists) { [IO.File]::Replace($temporary, $path, [NullString]::Value) }
        else { [IO.File]::Move($temporary, $path) }
    } finally {
        if (Test-Path -LiteralPath $temporary) { [IO.File]::Delete($temporary) }
    }
}

function Read-CoachStravaToken([string]$Workspace) {
    $path = Get-CoachStravaTokenPath $Workspace
    Assert-CoachLocalPath $path
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Configure a Strava MCP token first." }
    Assert-CoachPrivateAcl (Split-Path $path -Parent)
    Assert-CoachPrivateAcl $path
    $credential = Import-Clixml -LiteralPath $path -ErrorAction Stop
    if ($credential -isnot [Management.Automation.PSCredential] -or $credential.Password.Length -eq 0) {
        throw "The stored credential is invalid."
    }
    return $credential
}
