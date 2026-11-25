<#
.SYNOPSIS
Checks whether the installed prerequisite version commands can run.
.DESCRIPTION
Runs OpenCode --version and Engram version once each. Does not start MCP,
configure accounts, install software, change security settings, or verify memory.
Exit 0 means the version probes passed; exit 1 means a launch check failed.
Each probe is isolated in an owned Windows job before the version tool starts.
Its deadline includes redirected output; job cleanup has a one-second grace.
If policy prevents the isolation helper from loading, no probes are launched.
.PARAMETER OpenCodePath
OpenCode command on PATH or an explicit executable path.
.PARAMETER EngramPath
Engram command on PATH or an explicit executable path.
.PARAMETER TimeoutSeconds
Maximum runtime per version probe, from 1 to 30 seconds. Default: 10.
.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File .\check-readiness.ps1
#>
[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()][string]$OpenCodePath = "opencode",
    [ValidateNotNullOrEmpty()][string]$EngramPath = "engram",
    [ValidateRange(1, 30)][int]$TimeoutSeconds = 10
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0
$pendingMessage = "Memory verification: pending (project identity, runtime session tools, save, and new-session recall)."
$safetyMessage = "No automatic repair was attempted. Do not disable security protections or assume a rebuild fixes policy rejection."

# A stdin gate prevents the tool from starting before its launcher joins our job.
# The job retains descendants even after the launcher exits.
$isolationError = $null
try {
    if (-not ("CoachReadiness.ProbeJob" -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
namespace CoachReadiness {
    public sealed class ProbeJob : IDisposable {
        [StructLayout(LayoutKind.Sequential)]
        struct BasicLimits {
            public long ProcessTime, JobTime;
            public uint Flags;
            public UIntPtr MinimumWorkingSet, MaximumWorkingSet;
            public uint ActiveProcessLimit;
            public UIntPtr Affinity;
            public uint Priority, SchedulingClass;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct Counters { public ulong ReadOps, WriteOps, OtherOps, ReadBytes, WriteBytes, OtherBytes; }
        [StructLayout(LayoutKind.Sequential)]
        struct ExtendedLimits {
            public BasicLimits Basic;
            public Counters Io;
            public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct Accounting {
            public long UserTime, KernelTime, PeriodUserTime, PeriodKernelTime;
            public uint PageFaults, TotalProcesses, ActiveProcesses, TerminatedProcesses;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetInformationJobObject(IntPtr job, int kind, ref ExtendedLimits info, uint size);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool TerminateJobObject(IntPtr job, uint exitCode);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool QueryInformationJobObject(IntPtr job, int kind, out Accounting info, uint size, IntPtr returned);
        [DllImport("kernel32.dll")]
        static extern bool CloseHandle(IntPtr handle);
        IntPtr handle;
        public string CleanupError { get; private set; }
        public ProbeJob() {
            handle = CreateJobObject(IntPtr.Zero, null);
            if (handle == IntPtr.Zero) throw new Win32Exception();
            var limits = new ExtendedLimits();
            limits.Basic.Flags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
            if (!SetInformationJobObject(handle, 9, ref limits, (uint)Marshal.SizeOf(typeof(ExtendedLimits)))) {
                int error = Marshal.GetLastWin32Error();
                CloseHandle(handle);
                handle = IntPtr.Zero;
                throw new Win32Exception(error);
            }
        }
        public void Attach(IntPtr process) {
            if (!AssignProcessToJobObject(handle, process)) throw new Win32Exception();
        }
        public void Dispose() {
            if (handle == IntPtr.Zero) return;
            try {
                if (!TerminateJobObject(handle, 1)) throw new Win32Exception();
                var watch = Stopwatch.StartNew();
                for (;;) {
                    Accounting info;
                    if (!QueryInformationJobObject(handle, 1, out info, (uint)Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero))
                        throw new Win32Exception();
                    if (info.ActiveProcesses == 0) break;
                    if (watch.ElapsedMilliseconds >= 1000) throw new TimeoutException("Owned process cleanup was not confirmed.");
                    Thread.Sleep(10);
                }
            } catch (Exception error) {
                CleanupError = error.Message;
            } finally {
                CloseHandle(handle);
                handle = IntPtr.Zero;
            }
        }
    }
}
'@
    }
} catch {
    $isolationError = $_.Exception.Message
}
if ($null -ne $isolationError) {
    Write-Output ("BLOCKED: Diagnostic isolation unavailable; tools were not checked: " + $isolationError)
    Write-Output $pendingMessage
    Write-Output $safetyMessage
    exit 1
}

function Test-VersionCommand([string]$Name, [string]$CommandPath, [string]$VersionArgument) {
    $process = $null
    $job = $null
    $attached = $false
    $result = [pscustomobject]@{ Name = $Name; Passed = $false; Detail = "" }
    try {
        $command = Get-Command $CommandPath -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -eq $command) { throw "Executable not found: $CommandPath" }
        if ($command.Source -match '[%\r\n]') {
            throw "Cannot safely probe this command path; use a path without percent signs or newlines."
        }
        $job = New-Object CoachReadiness.ProbeJob
        $info = New-Object System.Diagnostics.ProcessStartInfo
        $info.FileName = Join-Path ([Environment]::SystemDirectory) "cmd.exe"
        $info.Arguments = '/d /v:off /s /c "set /p "coachProbeGate=" >nul && "' + $command.Source + '" ' + $VersionArgument + '"'
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $process = [Diagnostics.Process]::Start($info)
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        $job.Attach($process.Handle)
        $attached = $true
        $process.StandardInput.WriteLine("go")
        $process.StandardInput.Close()
        $remaining = [Math]::Max(0, $TimeoutSeconds * 1000 - [int]$watch.ElapsedMilliseconds)
        if (-not $process.WaitForExit($remaining)) {
            throw "Version probe timed out after $TimeoutSeconds seconds."
        }
        $remaining = [Math]::Max(0, $TimeoutSeconds * 1000 - [int]$watch.ElapsedMilliseconds)
        if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout, $stderr), $remaining)) {
            throw "Version output timed out after $TimeoutSeconds seconds."
        }
        $text = (($stdout.Result + "`n" + $stderr.Result).Trim())
        if ($process.ExitCode -ne 0) { throw "Version command returned exit $($process.ExitCode): $text" }
        if ([string]::IsNullOrWhiteSpace($text)) { throw "Version command returned no output." }
        $result.Passed = $true
        $result.Detail = $text
    } catch {
        $result.Detail = $_.Exception.Message
    } finally {
        if ($null -ne $job) {
            $job.Dispose()
            if (-not [string]::IsNullOrEmpty($job.CleanupError)) {
                $result.Passed = $false
                $result.Detail += " Cleanup failed: " + $job.CleanupError
            }
        }
        if ($null -ne $process) {
            try {
                if (-not $attached -and -not $process.HasExited) {
                    # No tool has run: the launcher is still waiting at the gate.
                    $process.StandardInput.Close()
                    if (-not $process.WaitForExit(1000)) {
                        $process.Kill()
                        $null = $process.WaitForExit(1000)
                    }
                }
            } catch {
                $result.Passed = $false
                $result.Detail += " Launcher cleanup failed: " + $_.Exception.Message
            } finally {
                $process.Dispose()
            }
        }
    }
    return $result
}

$failed = $false
foreach ($probe in @(
    @{ Name = "OpenCode"; Path = $OpenCodePath; Argument = "--version" },
    @{ Name = "Engram"; Path = $EngramPath; Argument = "version" }
)) {
    $result = Test-VersionCommand $probe.Name $probe.Path $probe.Argument
    if ($result.Passed) {
        Write-Output ("PASS: " + $result.Name + " version probe: " + $result.Detail)
    } else {
        $failed = $true
        Write-Output ("FAIL: " + $result.Name + " version probe: " + $result.Detail)
    }
}
Write-Output $pendingMessage
if ($failed) {
    Write-Output "BLOCKED: prerequisite launch checks failed; memory cannot be verified."
    Write-Output $safetyMessage
    exit 1
}
Write-Output "PASS: prerequisite version probes completed; this is not MCP or memory verification."
exit 0
