# Cycling coach starter for Windows

Create a separate OpenCode cycling-coach workspace with local athlete records
and Engram decision memory. This repository contains the portable starter, not
personal athlete records, credentials, or a source book.

## Prerequisites

- Windows and PowerShell 5.1 or later.
- OpenCode V2 installed and configured with your chosen model provider.
- Engram installed on PATH. Select a supported stable Windows release from
  [Engram's official installation guide](https://github.com/Gentleman-Programming/engram/blob/main/docs/INSTALLATION.md).
  This starter does not install, download, update, or license those products.
- Engram's supported OpenCode plugin/session integration, configured separately
  by the user. The official `engram setup opencode` command **changes global
  OpenCode configuration and installs a global plugin**; review its scope and
  run it only if you consent. The installer never runs that command.

The local MCP entry alone does not replace runtime session tracking.
See [Engram's OpenCode setup and verification](https://github.com/Gentleman-Programming/engram/blob/main/docs/AGENT-SETUP.md#opencode)
and [OpenCode V2 MCP configuration](https://opencode.ai/docs/mcp-servers).
Upstream Engram docs also contain legacy examples; this starter uses V2's
`mcp.servers` and does not use the legacy `enabled` field.

## Check prerequisite launches

From this starter directory, before attempting the live memory check:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\check-readiness.ps1
```

If the tools are not on PATH, add `-OpenCodePath "C:\coach-tools\opencode.exe"`
and `-EngramPath "C:\coach-tools\engram.exe"` to the command.
This package-level diagnostic is not copied into the installed workspace.

It runs only `opencode --version` and `engram version`, once each, with a
10-second deadline per command (`-TimeoutSeconds` accepts 1–30). It reports
missing executables, failed launches, nonzero exits, empty output and timeouts.
The deadline covers process exit and redirected output. A Windows job contains
the launcher before it starts the tool, retaining ordinary child processes even
if the launcher exits first. Job cleanup has a one-second grace.
Exit 0 means
**version probes passed**; exit 1 means **launch checks blocked**.
Neither result verifies MCP, policy enforcement or memory: memory stays pending.
The diagnostic does not install or repair prerequisites, configure accounts,
change security settings, or read athlete records.
Its in-memory Windows job helper uses PowerShell's .NET compilation facility.
If policy prevents that helper from loading or assigning a job, the diagnostic
fails closed and reports the tool unverified; do not weaken policy to run it.

Windows application control can reject an existing executable before MCP starts.
`EUNKNOWN: uv_spawn` alone does not identify the reason. If direct launch reports
a security-policy rejection, stop the memory test and retain that error.
`Get-AuthenticodeSignature` can report `NotSigned`, but that alone does not
identify the rejecting policy or prove maliciousness. Do not disable protections,
delete policies or assume rebuilding/reinstalling is a supported fix.
See [Engram's Windows launch-block guidance](https://github.com/Gentleman-Programming/engram/blob/main/docs/INSTALLATION.md#windows-troubleshooting-executable-blocked-before-mcp-starts).

## Create a new workspace

From this directory, choose an absent destination whose parent already exists:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1 -Destination "$HOME\cycling-coach"
opencode "$HOME\cycling-coach"
```

`-Destination` is required. Existing directories, including empty ones, are
refused. There is no overwrite or upgrade option. Repeating the command fails
without changing existing records or the workspace's memory identity.
Network paths, including mapped network drives, and paths through
junctions/symlinks are refused. The installer checks the destination drive type
before accessing the destination; unknown drive types or lookup errors also fail
without creating workspace files.

Only explicitly listed public templates are copied. Each workspace gets a
distinct `.engram/config.json` project name; preserve it when moving or backing
up the workspace. It scopes memory inside Engram, not a separate operating-system
account or security boundary. Existing global configuration may still apply.

The installer does not initialize Git, start OpenCode/Engram, change global
settings or PATH, provision Strava, load a book, or contact a remote service.
Exit 0 means **files prepared**, not fully working coaching or memory.

## Verify decision memory before relying on it

1. Open the new workspace and check `/mcps`: Engram must be connected.
2. In a new `cycling-coach` session, ask it to confirm `mem_current_project`
   reports this workspace and the generated project name, with no ambiguity.
3. Ask it to save an explicitly agreed, non-sensitive test decision with a
   distinctive label, such as `starter-memory-check-<your-own-label>`.
   Use only the runtime's actual session identity; do not invent one.
4. Confirm the tool reports a successful save, not merely an attempted call.
5. Open another session in the same workspace. Ask it to use project-scoped
   `mem_search` and `mem_get_observation` to retrieve that exact decision.
6. Only after this round trip call decision memory verified. If a layer fails,
   retain local decisions and report the mirror pending. Do not borrow another
   workspace's project or bypass a session-registration refusal.

This live new-session check is required and is **not automated by the installer**.
Model behavior and runtime permission enforcement also need live validation.

## Optional: remember a Strava MCP connection token

This is the **Worker/MCP bearer token**, not your Strava account password or
Strava OAuth refresh token. This feature does not install or configure a Worker,
add an endpoint, enable Strava, or change existing OpenCode configuration.

From a newly installed workspace, run once:

```powershell
.\configure-strava.ps1
```

Enter the token only at the masked local prompt, never in chat or a command
argument. It is saved to `%LOCALAPPDATA%\CyclingCoach\strava-token.xml`, outside
the workspace, with a private Windows ACL and Windows DPAPI encryption. Only
the same Windows account on the same computer can decrypt it. The scripts refuse
nonlocal/reparse paths, repository-contained storage and unexpected access rules.
An existing credential is preserved unless you explicitly run
`.\configure-strava.ps1 -Replace`.

Before launching, review your trusted OpenCode configuration and explicitly
configure the intended MCP destination. For example, merge only this server
entry into `mcp.servers`, keeping unrelated settings:

```jsonc
"strava": {
  "type": "remote",
  "url": "https://mcp.example.com/mcp",
  "oauth": false,
  "headers": { "Authorization": "Bearer {env:MCP_ACCESS_TOKEN}" },
  "disabled": true
}
```

Replace the example URL with your own approved MCP endpoint. Leave it disabled
until you intentionally enable that connection. Do not use this bearer flow for
an MCP server that supports OAuth instead.

For each new console, launch without re-entering the token:

```powershell
.\start-coach.ps1 -WithStrava
```

The launcher supplies `MCP_ACCESS_TOKEN` only to a new OpenCode child process,
not the calling console, command arguments or a configuration file. It uses
`--standalone` so an already-running shared service cannot retain an older
environment. This is a private server, **not isolation from existing global
configuration or plugins**. OpenCode, its plugins and child processes can access
the token in memory; only launch trusted configurations. Configured MCP servers
may connect automatically. Activity reads still require coaching authorization.

Without `-WithStrava`, the launcher does not read the stored token and removes
an inherited `MCP_ACCESS_TOKEN` from its child. This does not disable an already
configured MCP server or remove other authentication methods.
Use `-OpenCodePath "C:\coach-tools\opencode.exe"` if OpenCode is not on PATH.
Native `.exe` installations and npm's `opencode.cmd` wrapper are supported.
Normal PATH precedence is preserved and npm's extensionless Unix shim is
ignored. CMD wrappers run through Windows `cmd.exe` with AutoRun and delayed
expansion disabled; their workspace is passed as the working directory, not
interpolated into a shell command. Only run trusted wrappers.

Existing workspaces do not need reinstalling. From this repository directory,
point the template scripts at the existing workspace:

```powershell
.\template\configure-strava.ps1 -Workspace "C:\path\to\existing-coach"
.\template\start-coach.ps1 -Workspace "C:\path\to\existing-coach" -WithStrava
```

Each machine and Windows user stores its own credential. A fresh Windows
Sandbox needs one setup per Sandbox lifetime, not per console. Closing Sandbox
discards its credential; do not copy host credentials into it. These scripts
never change execution policy, antivirus, firewall, global OpenCode settings or
the Worker. Your existing PowerShell policy must permit these scripts; if it
blocks them, stop and review the policy rather than automatically bypassing it.
Local encryption is not protection from software running as your
Windows user or an administrator.

## Start coaching and protect records

Begin with your goal and target date. Manual activity summaries work without
Strava. Proposals require approval before becoming accepted plans.
Local `data/` files are authoritative; Engram holds minimal agreed decisions.
Private records, source books, routes, credentials and raw feeds are not shipped.
Optional source books require lawful access and verified citations.

Git ignore rules are not encryption or a distribution filter. Model providers
may receive files the agent reads. Keep backups of the workspace, including its
memory identity, and manage Engram backups separately. This is not medical care,
an autonomous scheduler, or an officially affiliated Gentle AI product.

## Check the starter

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\check-starter.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\check-install.ps1 -ScratchRoot "$env:TEMP\coach-test-$([guid]::NewGuid().ToString('N'))"
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\check-readiness.ps1 -ScratchRoot "$env:TEMP\coach-probe-$([guid]::NewGuid().ToString('N'))"
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\check-strava-token.ps1 -ScratchRoot "$env:TEMP\coach-strava-$([guid]::NewGuid().ToString('N'))"
```

Tests retain their synthetic scratch directory and print its location for
cleanup. They do not use your athlete records or prove live MCP compatibility.
Drive-rejection tests simulate network, unknown, missing-root and lookup-error
results without creating network mappings. They do not replace an integration
check on a real mapped drive.
Readiness tests use synthetic wrappers, an invalid executable and Windows'
`where.exe` for native argument delivery, not the real prerequisites. They check
deadline duration and descendant termination; simulated failures do not
reproduce or approve an OS policy.
Credential tests use fictitious tokens, isolated child environments and a
locally compiled synthetic executable plus CMD wrappers, never the real
OpenCode or Strava. Executable-discovery tests use a synthetic PATH with
Windows system directories only, not the host's installed applications.
They do not prove live TUI behavior, service compatibility or cross-user DPAPI
failure; those remain integration checks. If local policy blocks compilation,
stop rather than weaken it.
Only this Windows environment is currently supported; no cross-platform claim
is made. Public release, project licensing, upgrades and credential provisioning
remain separate work; do not package the surrounding personal directory.
