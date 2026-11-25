param([string]$TemplateRoot = (Join-Path (Split-Path $PSScriptRoot -Parent) "template"))

$ErrorActionPreference = "Stop"
$failures = @()
function Check($Condition, [string]$Message) {
    if (-not $Condition) { $script:failures += $Message }
}
$expected = @(
    ".gitignore", "AGENTS.md", "opencode.json",
    "strava-token.ps1", "configure-strava.ps1", "start-coach.ps1",
    ".opencode/agents/cycling-coach.md",
    ".opencode/skills/adaptive-cycling/SKILL.md",
    ".opencode/skills/adaptive-cycling/references/workflow.md",
    "data/profile.json", "data/plan.json", "data/journal.json",
    "data/decisions.md", "knowledge/README.md"
)
foreach ($file in $expected) {
    Check (Test-Path -LiteralPath (Join-Path $TemplateRoot $file) -PathType Leaf) "Missing template file: $file"
}
if ($failures.Count -eq 0) {
    $root = (Resolve-Path -LiteralPath $TemplateRoot).Path
    $files = @(Get-ChildItem -LiteralPath $root -Recurse -File -Force)
    Check ($files.Count -eq $expected.Count) "Template must contain only its explicit public files"
    foreach ($file in $files) {
        $relative = $file.FullName.Substring($root.Length + 1).Replace("\", "/")
        Check ($expected -contains $relative) "Unexpected template entry: $relative"
        $text = [IO.File]::ReadAllText($file.FullName)
        $text = $text.Replace("https://opencode.ai/config.json", "")
        Check ($text -notmatch '(?i)https?://|[a-z]:\\users\\|workers\.dev') "Template must not embed destinations or personal paths: $relative"
    }
    $config = Get-Content -LiteralPath (Join-Path $root "opencode.json") -Raw | ConvertFrom-Json
    Check ($config.default_agent -eq "cycling-coach") "Default agent must be self-contained"
    $servers = @($config.mcp.servers.PSObject.Properties)
    Check ($servers.Count -eq 1 -and $servers[0].Name -eq "engram") "Only local Engram is configured by default"
    $memory = $config.mcp.servers.engram
    Check ($memory.type -eq "local") "Memory must use local MCP"
    Check (($memory.command -join " ") -eq "engram mcp --tools=agent") "Use documented Engram agent tools"
    Check ($memory.cwd -eq ".") "Memory must start from the recipient workspace"
    Check ($memory.disabled -ne $true) "Engram is required, not disabled by default"
    Check ($null -eq $config.agents) "Do not depend on globally installed development agents"
    $profile = Get-Content -LiteralPath (Join-Path $root "data/profile.json") -Raw | ConvertFrom-Json
    $plan = Get-Content -LiteralPath (Join-Path $root "data/plan.json") -Raw | ConvertFrom-Json
    $journal = Get-Content -LiteralPath (Join-Path $root "data/journal.json") -Raw | ConvertFrom-Json
    Check ($null -eq $profile.goal -and $null -eq $profile.timezone) "Fresh athlete facts must be unknown"
    Check (@($plan.sessions).Count -eq 0 -and @($plan.history).Count -eq 0) "Fresh plans must contain no prescriptions"
    Check (@($journal.entries).Count -eq 0) "Fresh journals must contain no activities"
    $agent = Get-Content -LiteralPath (Join-Path $root ".opencode/agents/cycling-coach.md") -Raw
    Check ($agent -match '(?s)action: edit\s+resource: "\*"\s+effect: deny.*action: edit\s+resource: "data/\*\*"\s+effect: allow') "Deny edits before allowing athlete-data edits"
    foreach ($action in @("shell", "subagent")) {
        Check ($agent -match ("action: " + $action + '\s+resource: "\*"\s+effect: deny')) "Coach must deny $action"
    }
    $workflow = Get-Content -LiteralPath (Join-Path $root ".opencode/skills/adaptive-cycling/references/workflow.md") -Raw
    foreach ($term in @("mem_current_project", "mem_search", "mem_get_observation", "pending", "approval", "activity_id", "0-10", "timezone", "chest pain")) {
        Check ($workflow.Contains($term)) "Missing portable workflow safeguard: $term"
    }
    $ignore = Get-Content -LiteralPath (Join-Path $root ".gitignore")
    foreach ($entry in @("data/", "knowledge/private/", ".engram/", ".env", ".env.*")) {
        Check ($ignore -contains $entry) "Missing private-file exclusion: $entry"
    }
}
if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Output "FAIL: $_" }
    exit 1
}
Write-Output "PASS: recipient-neutral templates, empty initial records, local memory wiring, and coaching safeguards."
Write-Output "Not verified: runtime permissions, model behavior, active MCP tools, or cross-session memory."
exit 0
