<#
.SYNOPSIS
    Aarkam Rokka Sovereign Storage Engine (v1.0.6-GA) — Automated Production Installation Script for Windows Server.

.DESCRIPTION
    Automates the production deployment of the Aarkam Rokka Sovereign Storage Engine (v1.0.6-GA)
    on Windows Server 2022 / Windows Server 2025 (and Windows 10/11 Enterprise/Pro x64 for evaluation).
    Deploys both standalone sovereign daemons and registers them following the Aarkam V2 service naming structure:
    - 'Aarkam.Rokka'         (rokka-coordinator.exe: Control Plane, Raft MON Quorum, HRW Placement & Node Enrollment)
                             Default Endpoint: https://rokka-coordinator.aarkam:57774 (HTTPS/mTLS :57774, gRPC :7774)
    - 'Aarkam.Rokka.Gateway' (rokka-gateway.exe: Sovereign Data Gateway & Ahmodi SIMD Cauchy RS)
                             Default Endpoint: https://rokka-gateway.aarkam:57772 (HTTPS :57772, HTTP :7772)

    Security Architecture:
    - Pure deployment installer: contains zero cryptographic key generation, zero CA/TLS certificate creation,
      and zero hardcoded credentials. All keys, certificates, and hardware fingerprints are managed exclusively
      by compiled Aarkam binaries and your enterprise PKI/secret manager.

.PARAMETER RokkaUrl
    Rokka Coordinator endpoint URL. If omitted, defaults to "https://rokka-coordinator.aarkam:57774" (or uses -CoordinatorHttpsPort if customized).

.PARAMETER GatewayUrl
    Rokka Gateway endpoint URL. If omitted, defaults to "https://rokka-gateway.aarkam:57772" (or uses -GatewayHttpsPort if customized).

.PARAMETER TrustDomain
    Zero-Trust SPIFFE trust domain (default: "aarkam.cluster").

.PARAMETER CoordinatorPort
    Coordinator internal HTTP/2 gRPC & health probe port (default: 7774).

.PARAMETER CoordinatorHttpsPort
    Coordinator HTTPS / mTLS control plane & Raft quorum port (default: 57774).

.PARAMETER GatewayPort
    Gateway HTTP REST ingress port (default: 7772).

.PARAMETER GatewayHttpsPort
    Gateway HTTPS REST ingress port (default: 57772).

.PARAMETER DefaultStoragePolicy
    Default Ahmodi Cauchy Reed-Solomon erasure coding profile (default: "4+2"; supports "4+2", "8+3", "8+4", "16+4").

.PARAMETER DataDir
    Target directory for live configuration, Kdouja LSM metadata, S3 catalog, security vault, and logs (default: "C:\ProgramData\Aarkam\Rokka").

.PARAMETER SourcePath
    Path to pre-published Rokka binaries, a release .zip archive (rokka-v1.0.6-win-x64.zip), or repository root.

.PARAMETER ResetMetadata
    Switch to clear existing Coordinator metadata (wal/pages) and Gateway catalog directories before starting (use on fresh re-install when existing WAL was encrypted with a different key).

.PARAMETER StartServices
    Switch to start Aarkam.Rokka and Aarkam.Rokka.Gateway Windows Services after installation (enabled by default unless -SkipStartServices is specified).

.PARAMETER SkipStartServices
    Switch to register Windows Services without starting them immediately.

.PARAMETER UserOnly
    Switch to install in user profile (%LOCALAPPDATA%\Aarkam\Rokka) without Administrator privileges or Windows Service registration.

.PARAMETER CheckOnly
    Switch to run pre-flight system requirements, version compatibility, and Rokka Coordinator Footprint checks without modifying the system.

.EXAMPLE
    .\install-rokka.ps1

.EXAMPLE
    .\install-rokka.ps1 -RokkaUrl "https://rokka-coordinator.aarkam:57774" -StartServices

.EXAMPLE
    .\install-rokka.ps1 -CheckOnly
#>

[CmdletBinding(PositionalBinding = $false)]
param(
    [string]$RokkaUrl = "",
    [string]$GatewayUrl = "",
    [string]$TrustDomain = "aarkam.cluster",
    [int]$CoordinatorPort = 7774,
    [int]$CoordinatorHttpsPort = 57774,
    [int]$GatewayPort = 7772,
    [int]$GatewayHttpsPort = 57772,
    [ValidateSet("4+2", "8+3", "8+4", "16+4")]
    [string]$DefaultStoragePolicy = "4+2",
    [string]$DataDir = "C:\ProgramData\Aarkam\Rokka",
    [string]$SourcePath = "",
    [switch]$ResetMetadata,
    [switch]$StartServices,
    [switch]$SkipStartServices,
    [switch]$UserOnly,
    [switch]$CheckOnly
)

$ErrorActionPreference = "Stop"
$Role = "All"
$InstallDir = ""

# ------------------------------------------------------------------------------
# Aarkam V2 Standardized Service Names & Ecosystem Matrix Constants
# ------------------------------------------------------------------------------
$CoordinatorServiceName       = "Aarkam.Rokka"
$GatewayServiceName           = "Aarkam.Rokka.Gateway"
$LegacyCoordinatorServiceName = "Rokka.Coordinator"
$LegacyGatewayServiceName     = "Rokka.Gateway"

$RokkaReleaseVersion          = "1.0.6"
$RequiredAbodiMinVersion      = "1.0.5"
$RequiredKdoujaSatVersion     = "1.0.7"
$RequiredKdoujaSdkVersion     = "1.0.7"
$RequiredKdoujaPrimVersion    = "1.0.7"
$RequiredAhmodiVersion        = "1.0.1"
$RequiredAmCliMinVersion      = "1.0.5"
$RequiredDotNetMajor          = 10

$AarkamCpLoginUrl             = "https://aarkam.io/Administration/Auth/Login"
$AarkamCpSubscriptionUrl      = "https://aarkam.io/Administration/CurrentSubscription"

function Write-Info  { param([string]$Message) Write-Host "[INFO]  $Message" -ForegroundColor Cyan }
function Write-Ok    { param([string]$Message) Write-Host "[OK]    $Message" -ForegroundColor Green }
function Write-Warn  { param([string]$Message) Write-Host "[WARN]  $Message" -ForegroundColor Yellow }
function Write-Err   { param([string]$Message) Write-Host "[ERROR] $Message" -ForegroundColor Red }

# ------------------------------------------------------------------------------
# Helper: Query Compiled Rokka Coordinator Binary for Canonical Cluster Fingerprint
# All cryptographic fingerprinting stays strictly inside compiled Aarkam binaries.
# ------------------------------------------------------------------------------
function Resolve-RokkaBinaryFingerprint {
    param(
        [string[]]$CandidatePaths = @()
    )

    foreach ($candidate in $CandidatePaths) {
        if ([string]::IsNullOrWhiteSpace($candidate)) { continue }
        if (Test-Path $candidate -PathType Leaf) {
            try {
                if ($candidate.EndsWith('.dll', [System.StringComparison]::OrdinalIgnoreCase)) {
                    $out = (& dotnet $candidate --fingerprint 2>$null | Select-Object -First 1)
                } else {
                    $out = (& $candidate --fingerprint 2>$null | Select-Object -First 1)
                }
                if (-not [string]::IsNullOrWhiteSpace($out) -and $out.Trim().StartsWith('ARK-', [System.StringComparison]::OrdinalIgnoreCase)) {
                    return $out.Trim()
                }
            } catch { }
        }
    }
    return $null
}

function Get-RokkaCoordinatorFootprint {
    param(
        [string]$OsCaption,
        [int]$PhysicalCores,
        [int]$LogicalProcessors,
        [double]$TotalRamGB,
        [int]$PhysicalDiskCount,
        [string[]]$BinaryCandidates = @()
    )

    $machineName = [System.Environment]::MachineName
    $procCount   = [System.Environment]::ProcessorCount
    $osArch      = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()

    $searchPaths = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $BinaryCandidates) { if (-not [string]::IsNullOrWhiteSpace($p)) { $searchPaths.Add($p) } }
    if (-not [string]::IsNullOrWhiteSpace($binDir)) {
        $searchPaths.Add((Join-Path $binDir "rokka-coordinator.exe"))
        $searchPaths.Add((Join-Path $binDir "Rokka.Coordinator.dll"))
    }
    if (-not [string]::IsNullOrWhiteSpace($InstallDir)) {
        $searchPaths.Add((Join-Path $InstallDir "bin\rokka-coordinator.exe"))
        $searchPaths.Add((Join-Path $InstallDir "rokka-coordinator.exe"))
    }
    if (-not [string]::IsNullOrWhiteSpace($ScriptRoot)) {
        $searchPaths.Add((Join-Path $ScriptRoot "rokka-coordinator.exe"))
        $searchPaths.Add((Join-Path $ScriptRoot "win\rokka-coordinator.exe"))
        $searchPaths.Add((Join-Path $ScriptRoot "bin\rokka-coordinator.exe"))
    }

    $arkFp = Resolve-RokkaBinaryFingerprint -CandidatePaths $searchPaths.ToArray()
    if ([string]::IsNullOrWhiteSpace($arkFp)) {
        $arkFp = "(Available after binary install — run: rokka-coordinator.exe --fingerprint)"
    }

    $cpuSummary = if ($PhysicalCores -gt 0 -and $LogicalProcessors -gt 0) {
        "$PhysicalCores Core(s) / $LogicalProcessors Thread(s) ($osArch)"
    } else {
        "$procCount Logical CPU(s) ($osArch)"
    }

    return @{
        ArkFingerprint  = $arkFp
        HostName        = $machineName
        Architecture    = $osArch
        Cores           = $procCount
        HardwareSummary = "Host: $machineName | $cpuSummary | $TotalRamGB GB RAM | $PhysicalDiskCount Physical Disk(s)"
    }
}

Write-Host "==============================================================================" -ForegroundColor Blue
Write-Host " Aarkam Rokka Sovereign Storage Engine — Windows Server Installer             " -ForegroundColor Cyan
Write-Host " Release Version: v$RokkaReleaseVersion-GA (V-$RokkaReleaseVersion) | Services: $CoordinatorServiceName & $GatewayServiceName " -ForegroundColor Blue
Write-Host "==============================================================================" -ForegroundColor Blue

# ------------------------------------------------------------------------------
# Step 0: Resolve Default Ports, URLs, Install Paths & Release Payload
# ------------------------------------------------------------------------------
$ScriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }

# Default Rokka Coordinator URL: https://rokka-coordinator.aarkam:57774 if user did not specify one
if ([string]::IsNullOrWhiteSpace($RokkaUrl)) {
    $coordPortSuffix = if ($CoordinatorHttpsPort -eq 443) { "" } else { ":$CoordinatorHttpsPort" }
    $RokkaUrl = "https://rokka-coordinator.aarkam$coordPortSuffix"
} else {
    $RokkaUrl = $RokkaUrl.Trim().TrimEnd('/')
    if (-not $RokkaUrl.StartsWith("http://", [System.StringComparison]::OrdinalIgnoreCase) -and
        -not $RokkaUrl.StartsWith("https://", [System.StringComparison]::OrdinalIgnoreCase)) {
        $RokkaUrl = "https://$RokkaUrl"
    }
    try {
        $parsedCoordUri = [System.Uri]$RokkaUrl
        if (-not $PSBoundParameters.ContainsKey("CoordinatorHttpsPort") -and $parsedCoordUri.Port -gt 0 -and -not $parsedCoordUri.IsDefaultPort) {
            $CoordinatorHttpsPort = $parsedCoordUri.Port
        } elseif ($parsedCoordUri.IsDefaultPort -and $parsedCoordUri.Scheme -eq "https" -and -not $PSBoundParameters.ContainsKey("CoordinatorHttpsPort")) {
            $CoordinatorHttpsPort = 443
        }
    } catch {
        Write-Err "Invalid -RokkaUrl '$RokkaUrl'. Expected a valid URI (e.g. 'https://rokka-coordinator.aarkam:57774')."
        exit 1
    }
}

# Default Rokka Gateway URL: https://rokka-gateway.aarkam:57772 if user did not specify one
if ([string]::IsNullOrWhiteSpace($GatewayUrl)) {
    $gwPortSuffix = if ($GatewayHttpsPort -eq 443) { "" } else { ":$GatewayHttpsPort" }
    $GatewayUrl = "https://rokka-gateway.aarkam$gwPortSuffix"
} else {
    $GatewayUrl = $GatewayUrl.Trim().TrimEnd('/')
    if (-not $GatewayUrl.StartsWith("http://", [System.StringComparison]::OrdinalIgnoreCase) -and
        -not $GatewayUrl.StartsWith("https://", [System.StringComparison]::OrdinalIgnoreCase)) {
        $GatewayUrl = "https://$GatewayUrl"
    }
    try {
        $parsedGwUri = [System.Uri]$GatewayUrl
        if (-not $PSBoundParameters.ContainsKey("GatewayHttpsPort") -and $parsedGwUri.Port -gt 0 -and -not $parsedGwUri.IsDefaultPort) {
            $GatewayHttpsPort = $parsedGwUri.Port
        } elseif ($parsedGwUri.IsDefaultPort -and $parsedGwUri.Scheme -eq "https" -and -not $PSBoundParameters.ContainsKey("GatewayHttpsPort")) {
            $GatewayHttpsPort = 443
        }
    } catch {
        Write-Err "Invalid -GatewayUrl '$GatewayUrl'. Expected a valid URI (e.g. 'https://rokka-gateway.aarkam:57772')."
        exit 1
    }
}

$coordHostName = ([System.Uri]$RokkaUrl).Host
$gwHostName    = ([System.Uri]$GatewayUrl).Host
$coordPortSuffix = if ($CoordinatorHttpsPort -eq 443) { "" } else { ":$CoordinatorHttpsPort" }
$gwPortSuffix    = if ($GatewayHttpsPort -eq 443) { "" } else { ":$GatewayHttpsPort" }

$currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin = $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin -and -not $UserOnly.IsPresent -and -not $CheckOnly.IsPresent) {
    Write-Err "This installer must be run from an elevated PowerShell prompt (Run as Administrator), or pass -UserOnly / -CheckOnly."
    exit 1
}

if ($UserOnly.IsPresent) {
    if ([string]::IsNullOrWhiteSpace($InstallDir)) {
        $InstallDir = Join-Path $env:LOCALAPPDATA "Aarkam\Rokka"
    }
    if (-not $PSBoundParameters.ContainsKey("DataDir")) {
        $DataDir = Join-Path $env:LOCALAPPDATA "Aarkam\Rokka\data"
    }
} else {
    if ([string]::IsNullOrWhiteSpace($InstallDir)) {
        $InstallDir = "C:\Program Files\Aarkam\Rokka"
    }
}

# Windows Best-Practice Layout:
#   - Program Files ($InstallDir\bin) : Immutable executables only (safe to replace on upgrade)
#   - ProgramData   ($DataDir\...)    : Mutable machine state (Config, Security, Metadata, Catalog, Logs)
$binDir      = Join-Path $InstallDir "bin"
$configDir   = Join-Path $DataDir "Config"
$metaDir     = Join-Path $DataDir "Coordinator\metadata"
$catalogDir  = Join-Path $DataDir "Gateway\catalog"
$securityDir = Join-Path $DataDir "Security"
$logsDir     = Join-Path $DataDir "Logs"

# Locate Release Payload (rokka-coordinator.exe & rokka-gateway.exe)
$tempZipExtract    = ""
$resolvedCoordExe  = ""
$resolvedGatewayExe = ""
$isSelfContainedBinary = $true

$candidateSources = @()
if (-not [string]::IsNullOrWhiteSpace($SourcePath)) {
    $candidateSources += $SourcePath
}
$candidateSources += @(
    (Get-Location).Path,
    $ScriptRoot,
    (Join-Path $ScriptRoot "win"),
    (Join-Path $ScriptRoot "V-$RokkaReleaseVersion\win"),
    (Join-Path $ScriptRoot "V-$RokkaReleaseVersion\rokka-v$RokkaReleaseVersion-win-x64.zip"),
    (Join-Path $ScriptRoot "rokka-v$RokkaReleaseVersion-win-x64.zip"),
    (Join-Path $ScriptRoot "..\dist\bundles\rokka-v$RokkaReleaseVersion-win-x64.zip"),
    (Join-Path $ScriptRoot "..\dist\staging\win-x64"),
    (Join-Path $ScriptRoot "..\dist\win-x64"),
    (Join-Path $ScriptRoot "..")
)

foreach ($cand in $candidateSources) {
    if ([string]::IsNullOrWhiteSpace($cand) -or -not (Test-Path $cand)) { continue }

    if ((Test-Path $cand -PathType Leaf) -and $cand.EndsWith(".zip", [System.StringComparison]::OrdinalIgnoreCase)) {
        if (-not $CheckOnly.IsPresent) {
            Write-Info "Extracting release archive '$cand'..."
            $tempZipExtract = Join-Path ([System.IO.Path]::GetTempPath()) ("rokka_inst_" + [Guid]::NewGuid().ToString("N"))
            Expand-Archive -Path $cand -DestinationPath $tempZipExtract -Force
            $cand = $tempZipExtract
        } else {
            Write-Ok "Found release archive: $cand"
            break
        }
    }

    if (Test-Path $cand -PathType Container) {
        $cDirect = Join-Path $cand "rokka-coordinator.exe"
        if (-not (Test-Path $cDirect)) { $cDirect = Join-Path $cand "Rokka.Coordinator.exe" }

        $gDirect = Join-Path $cand "rokka-gateway.exe"
        if (-not (Test-Path $gDirect)) { $gDirect = Join-Path $cand "Rokka.Gateway.exe" }

        if ((Test-Path $cDirect) -or (Test-Path $gDirect)) {
            if (Test-Path $cDirect) { $resolvedCoordExe = (Resolve-Path $cDirect).Path }
            if (Test-Path $gDirect) { $resolvedGatewayExe = (Resolve-Path $gDirect).Path }
            break
        }
    }
}

if (-not [string]::IsNullOrWhiteSpace($resolvedCoordExe)) {
    Write-Ok "Located Rokka Coordinator executable: $resolvedCoordExe"
}
if (-not [string]::IsNullOrWhiteSpace($resolvedGatewayExe)) {
    Write-Ok "Located Rokka Gateway executable:     $resolvedGatewayExe"
}

# ClusterCode is immutable, generated once by rokka-coordinator --init-security, and never supplied by users or appsettings.
$ClusterCodeDisplay = "Immutable — generated once by rokka-coordinator --init-security (view via 'am cluster fingerprint')"

Write-Info "Validating Aarkam V2 Ecosystem Version Compatibility Matrix:"
Write-Host "  • Aarkam Rokka Coordinator   : v$RokkaReleaseVersion-GA (V-$RokkaReleaseVersion) | Service: $CoordinatorServiceName (:57774 / :7774)" -ForegroundColor Gray
Write-Host "  • Aarkam Rokka Gateway       : v$RokkaReleaseVersion-GA (V-$RokkaReleaseVersion) | Service: $GatewayServiceName (:57772 / :7772)" -ForegroundColor Gray
Write-Host "  • Aarkam Abodi Node Agent    : >= v$RequiredAbodiMinVersion (Service: Aarkam.Abodi, mTLS :57775 / :57776)" -ForegroundColor Gray
Write-Host "  • Aarkam Kdouja SAT Engine   : v$RequiredKdoujaSatVersion (SDK v$RequiredKdoujaSdkVersion, Primitives v$RequiredKdoujaPrimVersion)" -ForegroundColor Gray
Write-Host "  • Aarkam Ahmodi Cauchy EC    : v$RequiredAhmodiVersion (Default Profile: $DefaultStoragePolicy)" -ForegroundColor Gray
Write-Host "  • Aarkam AM Fleet CLI        : >= v$RequiredAmCliMinVersion" -ForegroundColor Gray
Write-Host "  • Zero-Trust SPIFFE Domain   : spiffe://$TrustDomain" -ForegroundColor Gray

# ------------------------------------------------------------------------------
# Step 1: Verify Architecture, OS, Hardware Resources & Rokka Coordinator Footprint
# ------------------------------------------------------------------------------
if ([IntPtr]::Size -ne 8 -or ($env:PROCESSOR_ARCHITECTURE -ne "AMD64" -and $env:PROCESSOR_ARCHITEW6432 -ne "AMD64")) {
    Write-Err "Unsupported CPU architecture. Rokka v$RokkaReleaseVersion requires 64-bit (x64 / AMD64) Windows."
    exit 1
}
Write-Ok "CPU architecture check passed (x64 / AMD64)."

if ($PSVersionTable.PSVersion.Major -lt 5) {
    Write-Err "PowerShell 5.1 or newer is required (Detected: $($PSVersionTable.PSVersion))."
    exit 1
}
Write-Ok "PowerShell runtime check passed (v$($PSVersionTable.PSVersion))."

if ($isAdmin) {
    Write-Ok "Administrator privilege check passed."
} elseif ($CheckOnly.IsPresent) {
    Write-Warn "Running in -CheckOnly mode without Administrator elevation. Service registration requires Run as Administrator."
} elseif ($UserOnly.IsPresent) {
    Write-Warn "Running in -UserOnly mode. Windows Services and Firewall rules will be skipped."
}

$osCaption  = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
$buildNum   = [System.Environment]::OSVersion.Version.Build
$totalRamMB = 8192
$totalRamGB = 8.0
try {
    $osInfo = Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    $osCaption  = $osInfo.Caption
    $buildNum   = [int]$osInfo.BuildNumber
    $totalRamMB = [math]::Round($osInfo.TotalVisibleMemorySize / 1024)
    $totalRamGB = [math]::Round($osInfo.TotalVisibleMemorySize / 1048576, 1)
} catch {
    try {
        $memBytes = [System.GC]::GetGCMemoryInfo().TotalAvailableMemoryBytes
        if ($memBytes -gt 0) {
            $totalRamMB = [math]::Round($memBytes / 1MB)
            $totalRamGB = [math]::Round($memBytes / 1GB, 1)
        }
    } catch { }
}
try {
    $csInfo = Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop
    if ($csInfo.TotalPhysicalMemory -gt 0) {
        $totalRamGB = [math]::Round($csInfo.TotalPhysicalMemory / 1GB, 1)
        $totalRamMB = [math]::Round($csInfo.TotalPhysicalMemory / 1MB)
    }
} catch { }

$physicalCores = 0
$logicalProcessors = [System.Environment]::ProcessorCount
try {
    $cpus = @(Get-CimInstance -ClassName Win32_Processor -ErrorAction Stop)
    if ($cpus.Count -gt 0) {
        $physicalCores = ($cpus | Measure-Object -Property NumberOfCores -Sum).Sum
        $logicalProcessors = ($cpus | Measure-Object -Property NumberOfLogicalProcessors -Sum).Sum
    }
} catch { }

Write-Info "Detected OS: $osCaption (Build $buildNum) | RAM: $totalRamGB GB"

if ($buildNum -lt 19044) {
    Write-Warn "Windows Build $buildNum is older than recommended baseline (Windows Server 2022 Build 20348+ / Windows 10 21H2 Build 19044+)."
} else {
    Write-Ok "Windows OS build compatibility verified (Build $buildNum)."
}

if ($totalRamMB -lt 3800) {
    Write-Warn "Host has $totalRamGB GB RAM. Minimum 4.0 GB (16.0 GB+ recommended for production Rokka Quorum & Gateway)."
} else {
    Write-Ok "Memory check passed ($totalRamGB GB available)."
}

$physicalDiskCount = 0
try {
    $physDisks = @(Get-CimInstance -Namespace "root\Microsoft\Windows\Storage" -ClassName "MSFT_PhysicalDisk" -ErrorAction Stop)
    $physicalDiskCount = $physDisks.Count
} catch {
    try {
        $wmiDisks = @(Get-CimInstance -ClassName "Win32_DiskDrive" -ErrorAction Stop)
        $physicalDiskCount = $wmiDisks.Count
    } catch {
        $physicalDiskCount = 1
    }
}
if ($physicalDiskCount -le 0) { $physicalDiskCount = 1 }

$coordinatorFootprint = Get-RokkaCoordinatorFootprint `
    -OsCaption $osCaption `
    -PhysicalCores $physicalCores `
    -LogicalProcessors $logicalProcessors `
    -TotalRamGB $totalRamGB `
    -PhysicalDiskCount $physicalDiskCount
Write-Ok "Computed Rokka Coordinator Footprint: $($coordinatorFootprint.ArkFingerprint)"
Write-Info "Hardware Resource Footprint:          $($coordinatorFootprint.HardwareSummary)"

# Verify Windows Time Service (w32time) for Raft quorum & mTLS clock synchronization
$w32time = Get-Service -Name "w32time" -ErrorAction SilentlyContinue
if ($null -ne $w32time) {
    if ($w32time.Status -ne "Running") {
        if (-not $CheckOnly.IsPresent -and $isAdmin) {
            Write-Info "Starting Windows Time Service (w32time) for Raft quorum & mTLS clock synchronization..."
            Set-Service -Name "w32time" -StartupType Automatic
            Start-Service -Name "w32time"
            Write-Ok "Windows Time Service (w32time) started."
        } else {
            Write-Warn "Windows Time Service (w32time) is not running. Raft consensus and mTLS require synchronized system clocks."
        }
    } else {
        Write-Ok "Windows Time Service (w32time) is active and running."
    }
}

# Check free disk space on DataDir volume
$dataRoot = [System.IO.Path]::GetPathRoot($DataDir)
try {
    $dataDriveInfo = New-Object System.IO.DriveInfo($dataRoot)
    $freeGB = [math]::Round($dataDriveInfo.AvailableFreeSpace / 1GB, 2)
    if ($dataDriveInfo.AvailableFreeSpace -lt 5368709120) {
        Write-Warn "Metadata volume ($dataRoot) has $freeGB GB free. At least 10 GB free space is recommended for Kdouja LSM WAL and metadata."
    } else {
        Write-Ok "Metadata volume ($dataRoot) free space check passed ($freeGB GB available)."
    }
} catch { }

if ($CheckOnly.IsPresent) {
    Write-Host ""
    Write-Host "==============================================================================" -ForegroundColor Green
    Write-Host " Aarkam Rokka (v$RokkaReleaseVersion-GA) Pre-Flight Check Complete (Windows x64)" -ForegroundColor Green
    Write-Host "==============================================================================" -ForegroundColor Green
    Write-Host "  Coordinator Service:          $CoordinatorServiceName"
    Write-Host "  Gateway Service:              $GatewayServiceName"
    Write-Host "  Deployment Role:              $Role (Default Storage Policy: $DefaultStoragePolicy)"
    Write-Host "  Cluster Code:                 $ClusterCodeDisplay"
    Write-Host "  Rokka Coordinator:            $RokkaUrl (HTTPS/mTLS :$CoordinatorHttpsPort | gRPC :$CoordinatorPort)"
    Write-Host "  Rokka Gateway:                $GatewayUrl (HTTPS :$GatewayHttpsPort | HTTP :$GatewayPort)"
    Write-Host "  SPIFFE Trust Domain:          spiffe://$TrustDomain"
    Write-Host "  Install Directory:            $InstallDir"
    Write-Host "  Data & Metadata Directory:    $DataDir"
    Write-Host "------------------------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host " ROKKA CLUSTER ACTIVATION & SOVEREIGN GENESIS CEREMONY INFORMATION" -ForegroundColor Yellow
    Write-Host "------------------------------------------------------------------------------" -ForegroundColor Cyan
    Write-Host "  AarkamCP (Customer Portal) Url: $AarkamCpLoginUrl" -ForegroundColor White
    Write-Host "  AarkamCP Subscription Portal:   $AarkamCpSubscriptionUrl" -ForegroundColor White
    Write-Host "  Rokka Coordinator Footprint:    $($coordinatorFootprint.ArkFingerprint)" -ForegroundColor Green
    Write-Host "  Cluster Code (For Binding):     $ClusterCodeDisplay" -ForegroundColor White
    Write-Host "  Hardware Footprint:             $($coordinatorFootprint.HardwareSummary)" -ForegroundColor Gray
    Write-Host "==============================================================================" -ForegroundColor Green
    exit 0
}

# ------------------------------------------------------------------------------
# Step 2: Check Operator-Provisioned Environment Scope (Zero Secret Generation)
# ------------------------------------------------------------------------------
$envScope = if ($UserOnly.IsPresent) { [EnvironmentVariableTarget]::User } else { [EnvironmentVariableTarget]::Machine }
Write-Info "Environment variable target scope: $($envScope.ToString()) (operator-managed secrets are never generated by installer)."

# ------------------------------------------------------------------------------
# Step 3: Create Isolated Directory Hierarchy & Enforce Restricted NTFS ACLs
# ------------------------------------------------------------------------------
foreach ($dir in @($InstallDir, $binDir, $configDir, $DataDir, $metaDir, $catalogDir, $securityDir, $logsDir)) {
    if (-not (Test-Path -Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
}

function Set-RestrictedSecurityDirectoryAcl {
    param([string]$Path)
    $acl = Get-Acl -Path $Path
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($rule in $acl.Access) {
        $acl.RemoveAccessRule($rule) | Out-Null
    }

    $inheritFlags = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit
    $propFlags    = [System.Security.AccessControl.PropagationFlags]::None

    $systemSid = New-Object System.Security.Principal.SecurityIdentifier([System.Security.Principal.WellKnownSidType]::LocalSystemSid, $null)
    $adminSid  = New-Object System.Security.Principal.SecurityIdentifier([System.Security.Principal.WellKnownSidType]::BuiltinAdministratorsSid, $null)

    $systemRule = New-Object System.Security.AccessControl.FileSystemAccessRule($systemSid, [System.Security.AccessControl.FileSystemRights]::FullControl, $inheritFlags, $propFlags, [System.Security.AccessControl.AccessControlType]::Allow)
    $adminRule  = New-Object System.Security.AccessControl.FileSystemAccessRule($adminSid,  [System.Security.AccessControl.FileSystemRights]::FullControl, $inheritFlags, $propFlags, [System.Security.AccessControl.AccessControlType]::Allow)

    $acl.AddAccessRule($systemRule)
    $acl.AddAccessRule($adminRule)
    Set-Acl -Path $Path -AclObject $acl
}

if ($isAdmin -and -not $UserOnly.IsPresent) {
    Set-RestrictedSecurityDirectoryAcl -Path $securityDir
    Set-RestrictedSecurityDirectoryAcl -Path $metaDir
    Write-Ok "Configured restricted NTFS ACLs on security directory ($securityDir) and metadata store ($metaDir)."
}

# ------------------------------------------------------------------------------
# Step 4: Prepare PKI Vault Paths (Strictly Initialized by Compiled Binary)
# ------------------------------------------------------------------------------
$targetCaPfxPath     = Join-Path $securityDir "ca.pfx"
$metaCaPfxPath       = Join-Path $metaDir "ca.pfx"
$targetServerPfxPath = Join-Path $securityDir "rokka-server-tls.pfx"

if (Test-Path $targetCaPfxPath -PathType Leaf) {
    if ([System.IO.Path]::GetFullPath($targetCaPfxPath) -ine [System.IO.Path]::GetFullPath($metaCaPfxPath)) {
        Copy-Item -Path $targetCaPfxPath -Destination $metaCaPfxPath -Force
    }
    Write-Ok "Detected existing Cluster Root CA bundle at '$targetCaPfxPath'."
} else {
    Write-Info "Cluster Root CA bundle will be initialized by compiled binary (--init-security)."
}

if (Test-Path $targetServerPfxPath -PathType Leaf) {
    Write-Ok "Detected existing Server TLS bundle at '$targetServerPfxPath'."
} else {
    Write-Info "Server TLS bundle will be initialized by compiled binary (--init-security)."
}

# ------------------------------------------------------------------------------
# Step 5: Stop Active Services/Processes & Deploy Rokka Binaries
# ------------------------------------------------------------------------------
function Stop-RokkaServicesAndProcesses {
    param(
        [string[]]$ServiceNames,
        [string]$TargetBinDir
    )

    foreach ($svcName in $ServiceNames) {
        $svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
        if ($null -ne $svc -and $svc.Status -ne [System.ServiceProcess.ServiceControllerStatus]::Stopped) {
            Write-Info "Stopping Windows Service '$svcName' (Current status: $($svc.Status))..."
            try {
                Stop-Service -Name $svcName -Force -NoWait -ErrorAction SilentlyContinue
                $svc.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Stopped, [TimeSpan]::FromSeconds(10))
            } catch {
                Write-Warn "Service '$svcName' did not stop within 10s timeout; proceeding to force-terminate process..."
            }
        }
    }

    foreach ($procName in @("rokka-coordinator", "Rokka.Coordinator", "rokka-gateway", "Rokka.Gateway")) {
        $procs = @(Get-Process -Name $procName -ErrorAction SilentlyContinue)
        if ($procs.Count -gt 0) {
            $pids = ($procs | Select-Object -ExpandProperty Id) -join ", "
            Write-Info "Force-terminating active $procName process(es) [PID: $pids] to release file locks..."
            foreach ($p in $procs) {
                try {
                    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                    $p.WaitForExit(5000) | Out-Null
                } catch { }
            }
            & taskkill.exe /F /IM "$procName.exe" /T 2>$null | Out-Null
        }
    }

    if (Test-Path $TargetBinDir) {
        Get-ChildItem -Path $TargetBinDir -Filter "*.old_*" -ErrorAction SilentlyContinue | ForEach-Object {
            Remove-Item -Path $_.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}

if ($isAdmin -and -not $UserOnly.IsPresent) {
    Stop-RokkaServicesAndProcesses `
        -ServiceNames @($GatewayServiceName, $CoordinatorServiceName, $LegacyGatewayServiceName, $LegacyCoordinatorServiceName) `
        -TargetBinDir $binDir

    foreach ($legacySvc in @($LegacyGatewayServiceName, $LegacyCoordinatorServiceName)) {
        if ($null -ne (Get-Service -Name $legacySvc -ErrorAction SilentlyContinue)) {
            Write-Info "Removing legacy Windows Service registration '$legacySvc'..."
            & sc.exe delete $legacySvc | Out-Null
            Write-Ok "Removed legacy Windows Service '$legacySvc'."
        }
    }
}

# ------------------------------------------------------------------------------
# Step 5.5: Non-Destructive Legacy Identity & License Migration (C:\ProgramData\Rokka -> C:\ProgramData\Aarkam\Rokka)
# NOTE: Only portable security vault files and kdouja.license are migrated. Kdouja LSM manifests
# store absolute SSTable paths and must never be copied across different base directories.
# ------------------------------------------------------------------------------
$legacyDataRoot = "C:\ProgramData\Rokka"
if (-not $UserOnly.IsPresent -and
    -not $ResetMetadata.IsPresent -and
    (Test-Path $legacyDataRoot -PathType Container) -and
    ([System.IO.Path]::GetFullPath($DataDir).TrimEnd('\') -ine [System.IO.Path]::GetFullPath($legacyDataRoot).TrimEnd('\'))) {
    $migratedFiles = 0
    $legacySecDir = Join-Path $legacyDataRoot "Security"
    if (Test-Path $legacySecDir -PathType Container) {
        $srcRoot = [System.IO.Path]::GetFullPath($legacySecDir).TrimEnd('\')
        Get-ChildItem -Path $srcRoot -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object {
            $relPath = $_.FullName.Substring($srcRoot.Length).TrimStart('\')
            if ([string]::IsNullOrWhiteSpace($relPath)) { return }
            $destPath = Join-Path $securityDir $relPath
            if ($_.PSIsContainer) {
                if (-not (Test-Path $destPath)) { New-Item -ItemType Directory -Path $destPath -Force | Out-Null }
            } elseif (-not (Test-Path $destPath)) {
                $destParent = Split-Path -Parent $destPath
                if (-not (Test-Path $destParent)) { New-Item -ItemType Directory -Path $destParent -Force | Out-Null }
                Copy-Item -Path $_.FullName -Destination $destPath -Force -ErrorAction SilentlyContinue
                $migratedFiles++
            }
        }
    }
    foreach ($licPair in @(
        @{ Src = (Join-Path $legacyDataRoot "Coordinator\metadata\kdouja.license"); Dst = (Join-Path $metaDir "kdouja.license") },
        @{ Src = (Join-Path $legacyDataRoot "Gateway\catalog\kdouja.license");      Dst = (Join-Path $catalogDir "kdouja.license") }
    )) {
        if ((Test-Path $licPair.Src -PathType Leaf) -and (-not (Test-Path $licPair.Dst -PathType Leaf))) {
            Copy-Item -Path $licPair.Src -Destination $licPair.Dst -Force -ErrorAction SilentlyContinue
            $migratedFiles++
        }
    }
    if ($migratedFiles -gt 0) {
        if ((Test-Path $targetCaPfxPath -PathType Leaf) -and (-not (Test-Path $metaCaPfxPath -PathType Leaf))) {
            Copy-Item -Path $targetCaPfxPath -Destination $metaCaPfxPath -Force
        }
        if ($isAdmin) {
            Set-RestrictedSecurityDirectoryAcl -Path $securityDir
            Set-RestrictedSecurityDirectoryAcl -Path $metaDir
        }
        Write-Ok "Migrated $migratedFiles legacy identity/license file(s) from '$legacyDataRoot' to '$DataDir' (existing destination files preserved)."
    }
}

if ($ResetMetadata.IsPresent) {
    Write-Warn "Resetting existing Coordinator metadata and Gateway catalog directories (-ResetMetadata; preserving kdouja.license)..."
    foreach ($resetDir in @($metaDir, $catalogDir)) {
        $savedLicBytes = $null
        $licPath = Join-Path $resetDir "kdouja.license"
        if (Test-Path $licPath -PathType Leaf) {
            $savedLicBytes = [System.IO.File]::ReadAllBytes($licPath)
        }
        if (Test-Path $resetDir) {
            Remove-Item -Path $resetDir -Recurse -Force -ErrorAction Stop
        }
        New-Item -ItemType Directory -Path $resetDir -Force | Out-Null
        if ($null -ne $savedLicBytes) {
            [System.IO.File]::WriteAllBytes($licPath, $savedLicBytes)
        }
    }
    if (Test-Path $targetCaPfxPath) {
        Copy-Item -Path $targetCaPfxPath -Destination $metaCaPfxPath -Force
    }
    if ($isAdmin -and -not $UserOnly.IsPresent) {
        Set-RestrictedSecurityDirectoryAcl -Path $metaDir
    }
    Write-Ok "Coordinator metadata and Gateway catalog directories reset cleanly (kdouja.license preserved)."
}

$destCoord   = Join-Path $binDir "rokka-coordinator.exe"
$destGateway = Join-Path $binDir "rokka-gateway.exe"

$deployCoord   = ($Role -eq "All" -or $Role -eq "Coordinator")
$deployGateway = ($Role -eq "All" -or $Role -eq "Gateway")

if ($deployCoord) {
    if (-not [string]::IsNullOrWhiteSpace($resolvedCoordExe) -and (Test-Path $resolvedCoordExe)) {
        if ([System.IO.Path]::GetFullPath($resolvedCoordExe) -ine [System.IO.Path]::GetFullPath($destCoord)) {
            Copy-Item -Path $resolvedCoordExe -Destination $destCoord -Force
        }
        Write-Ok "Deployed Rokka Coordinator binary: $destCoord"
    } elseif (-not (Test-Path $destCoord)) {
        Write-Err "Could not locate rokka-coordinator.exe. Specify -SourcePath to the release directory or zip archive."
        exit 1
    }
}

if ($deployGateway) {
    if (-not [string]::IsNullOrWhiteSpace($resolvedGatewayExe) -and (Test-Path $resolvedGatewayExe)) {
        if ([System.IO.Path]::GetFullPath($resolvedGatewayExe) -ine [System.IO.Path]::GetFullPath($destGateway)) {
            Copy-Item -Path $resolvedGatewayExe -Destination $destGateway -Force
        }
        Write-Ok "Deployed Rokka Gateway binary:     $destGateway"
    } elseif (-not (Test-Path $destGateway)) {
        Write-Err "Could not locate rokka-gateway.exe. Specify -SourcePath to the release directory or zip archive."
        exit 1
    }
}

# Remove legacy duplicate PascalCase executables if present
foreach ($dup in @((Join-Path $binDir "Rokka.Coordinator.exe"), (Join-Path $binDir "Rokka.Gateway.exe"))) {
    if (Test-Path $dup) { Remove-Item -Path $dup -Force -ErrorAction SilentlyContinue }
}

if (-not [string]::IsNullOrWhiteSpace($tempZipExtract) -and (Test-Path $tempZipExtract)) {
    Remove-Item -Path $tempZipExtract -Recurse -Force -ErrorAction SilentlyContinue
}

# ------------------------------------------------------------------------------
# Step 6: Generate Decoupled Production Configurations (Zero Plaintext Secrets)
# ------------------------------------------------------------------------------
$coordConfigObj = @{
    SerilogConfig = @{
        LogDirectory = $logsDir
    }
    Logging = @{
        LogLevel = @{
            Default = "Information"
            "Microsoft.AspNetCore" = "Warning"
            "Microsoft.Hosting.Lifetime" = "Information"
        }
    }
    AllowedHosts = "*"
    Cluster = @{
        TrustDomain = $TrustDomain
        PublicEndpoint = $RokkaUrl
    }
    Security = @{
        RequireOperatorAuth = $true
        RequireNodeMtls = $false
        TrustDomain = $TrustDomain
        ClusterCaCertificatePath = $targetCaPfxPath
    }
    Aarkam = @{
        BaseDirectory = $metaDir
        UnsafeSkipCertValidation = "true"
        Storage = @{
            Transport = @{
                Mode = "Auto"
                SlotSizeBytes = 4194304
                SlotCount = 256
                Port = 1
                GidIndex = 0
                EnableHugePages = $true
                CircuitBreakerFailureThreshold = 3
            }
        }
    }
    Rokka = @{
        BaseDirectory = $metaDir
        DefaultStoragePolicy = $DefaultStoragePolicy
        Transcoder = @{
            Enabled = $true
            ScanIntervalSeconds = 60
            TargetPolicy = $DefaultStoragePolicy
            MaxBytesPerSecond = 40000000
            ReclaimOriginalReplicas = $true
        }
    }
    PeerCoordinators = @()
    Health = @{
        HeartbeatTimeoutSeconds = 30
        ScanIntervalSeconds = 5
        MinAvailableBytesThreshold = 1073741824
    }
    Kestrel = @{
        Certificates = @{
            Default = @{
                Path = $targetServerPfxPath
            }
        }
        Endpoints = @{
            "gRPC-Http" = @{
                Url = "http://0.0.0.0:$CoordinatorPort"
                Protocols = "Http2"
            }
            "Https" = @{
                Url = "https://0.0.0.0:$CoordinatorHttpsPort"
                Protocols = "Http1AndHttp2"
            }
        }
    }
}

$gwCoordinatorTarget = if ($Role -eq "Gateway" -and $PSBoundParameters.ContainsKey("RokkaUrl")) {
    $RokkaUrl
} else {
    "http://127.0.0.1:$CoordinatorPort"
}

$gwConfigObj = @{
    SerilogConfig = @{
        LogDirectory = $logsDir
    }
    Logging = @{
        LogLevel = @{
            Default = "Information"
            "Microsoft.AspNetCore" = "Warning"
            "Microsoft.Hosting.Lifetime" = "Information"
        }
    }
    AllowedHosts = "*"
    Cluster = @{
        TrustDomain = $TrustDomain
        PublicGatewayEndpoint = $GatewayUrl
    }
    Rokka = @{
        CoordinatorAddress = $gwCoordinatorTarget
        CatalogDirectory = $catalogDir
        DefaultStoragePolicy = $DefaultStoragePolicy
    }
    Aarkam = @{
        BaseDirectory = $catalogDir
        UnsafeSkipCertValidation = "true"
        Storage = @{
            Transport = @{
                Mode = "Auto"
                SlotSizeBytes = 4194304
                SlotCount = 256
                Port = 1
                GidIndex = 0
                EnableHugePages = $true
                CircuitBreakerFailureThreshold = 3
            }
        }
    }
    Kestrel = @{
        Certificates = @{
            Default = @{
                Path = $targetServerPfxPath
            }
        }
        Endpoints = @{
            "Http" = @{
                Url = "http://0.0.0.0:$GatewayPort"
                Protocols = "Http1"
            }
            "Https" = @{
                Url = "https://0.0.0.0:$GatewayHttpsPort"
                Protocols = "Http1AndHttp2"
            }
        }
    }
}

$coordConfigFile = Join-Path $configDir "coordinator.settings.json"
$gwConfigFile    = Join-Path $configDir "gateway.settings.json"

$coordConfigObj | ConvertTo-Json -Depth 6 | Set-Content -Path $coordConfigFile -Encoding UTF8
$gwConfigObj    | ConvertTo-Json -Depth 6 | Set-Content -Path $gwConfigFile -Encoding UTF8

# Keep Program Files\...\bin strictly immutable/binaries-only: remove any legacy config copies from Program Files
foreach ($staleCfg in @(
    (Join-Path $binDir "coordinator.settings.json"),
    (Join-Path $binDir "gateway.settings.json"),
    (Join-Path $binDir "appsettings.json")
)) {
    if (Test-Path $staleCfg) {
        Remove-Item -Path $staleCfg -Force -ErrorAction SilentlyContinue
    }
}
$legacyInstallConfigDir = Join-Path $InstallDir "config"
if (([System.IO.Path]::GetFullPath($legacyInstallConfigDir).TrimEnd('\') -ine [System.IO.Path]::GetFullPath($configDir).TrimEnd('\')) -and
    (Test-Path $legacyInstallConfigDir -PathType Container)) {
    Remove-Item -Path $legacyInstallConfigDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Ok "Generated decoupled configurations at '$coordConfigFile' and '$gwConfigFile'."

# ------------------------------------------------------------------------------
# Step 7: Persist Non-Secret Environment Variables & PATH
# ------------------------------------------------------------------------------
$envVars = @{
    "ASPNETCORE_ENVIRONMENT"                          = "Production"
    "DOTNET_CLI_TELEMETRY_OPTOUT"                     = "1"
    "ROKKA_COORDINATOR_URL"                           = $RokkaUrl
    "ROKKA_GATEWAY_URL"                               = $GatewayUrl
    "Kestrel__Certificates__Default__Path"            = $targetServerPfxPath
    "ASPNETCORE_Kestrel__Certificates__Default__Path" = $targetServerPfxPath
}

foreach ($kv in $envVars.GetEnumerator()) {
    [Environment]::SetEnvironmentVariable($kv.Key, $kv.Value, $envScope)
    Set-Item -Path "Env:\$($kv.Key)" -Value $kv.Value
}
Write-Ok "Configured runtime environment variables ($($envScope.ToString()) scope; operator-managed secrets remain externally provisioned)."

$currentPath = [Environment]::GetEnvironmentVariable("Path", $envScope)
$paths = ($currentPath -split ';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
if ($paths -notcontains $binDir) {
    $newPath = ($paths + $binDir) -join ';'
    [Environment]::SetEnvironmentVariable("Path", $newPath, $envScope)
    Write-Ok "Added '$binDir' to $($envScope.ToString()) PATH."
}
if (($env:Path -split ';') -notcontains $binDir) {
    $env:Path = "$binDir;$env:Path"
}

# ------------------------------------------------------------------------------
# Step 8: Configure Windows Defender Firewall Rules
# ------------------------------------------------------------------------------
if (-not $UserOnly.IsPresent) {
    Write-Info "Configuring Windows Defender Firewall rules for Rokka ports..."
    $fwRules = @()
    if ($deployCoord) {
        $fwRules += @{ DisplayName = "Aarkam Rokka Coordinator gRPC ($CoordinatorPort)"; Port = $CoordinatorPort }
        $fwRules += @{ DisplayName = "Aarkam Rokka Coordinator HTTPS mTLS ($CoordinatorHttpsPort)"; Port = $CoordinatorHttpsPort }
    }
    if ($deployGateway) {
        $fwRules += @{ DisplayName = "Aarkam Rokka Gateway HTTP ($GatewayPort)"; Port = $GatewayPort }
        $fwRules += @{ DisplayName = "Aarkam Rokka Gateway HTTPS ($GatewayHttpsPort)"; Port = $GatewayHttpsPort }
    }

    foreach ($r in $fwRules) {
        if (-not (Get-NetFirewallRule -DisplayName $r.DisplayName -ErrorAction SilentlyContinue)) {
            New-NetFirewallRule -DisplayName $r.DisplayName -Direction Inbound -Protocol TCP -LocalPort $r.Port -Action Allow -Profile Any | Out-Null
        }
    }
    Write-Ok "Windows Defender Firewall rules configured."
}

# ------------------------------------------------------------------------------
# Step 8.5: Ensure Local Hosts Resolution for Sovereign .aarkam Hostnames
# ------------------------------------------------------------------------------
if (-not $UserOnly.IsPresent) {
    $hostsPath = Join-Path $env:SystemRoot "System32\drivers\etc\hosts"
    $candidateHosts = @()
    foreach ($u in @($RokkaUrl, $GatewayUrl)) {
        if (-not [string]::IsNullOrWhiteSpace($u)) {
            try {
                $h = ([System.Uri]$u).Host
                $ipOut = $null
                if (-not [string]::IsNullOrWhiteSpace($h) -and
                    -not [System.Net.IPAddress]::TryParse($h, [ref]$ipOut) -and
                    $h.EndsWith(".aarkam", [System.StringComparison]::OrdinalIgnoreCase) -and
                    $candidateHosts -notcontains $h) {
                    $candidateHosts += $h
                }
            } catch { }
        }
    }

    if ($candidateHosts.Count -gt 0 -and (Test-Path $hostsPath)) {
        $existingHostsText = Get-Content -Path $hostsPath -Raw -ErrorAction SilentlyContinue
        $missingHosts = @()
        foreach ($h in $candidateHosts) {
            $alreadyInHosts = $existingHostsText -match "(?im)^\s*[^#\r\n]+\b$([Regex]::Escape($h))\b"
            if (-not $alreadyInHosts) {
                $resolves = $false
                try {
                    $addrs = [System.Net.Dns]::GetHostAddresses($h)
                    if ($addrs -and $addrs.Count -gt 0) { $resolves = $true }
                } catch { }
                if (-not $resolves) {
                    $missingHosts += $h
                }
            }
        }

        if ($missingHosts.Count -gt 0) {
            try {
                $entryLine = "127.0.0.1 $($missingHosts -join ' ') # Aarkam Rokka Sovereign Endpoints"
                $prefix = if ($existingHostsText -and -not $existingHostsText.EndsWith("`n")) { "`r`n" } else { "" }
                Add-Content -Path $hostsPath -Value "$prefix$entryLine" -Encoding Ascii
                & ipconfig /flushdns | Out-Null
                Write-Ok "Added local hosts entry ($entryLine) and flushed DNS cache."
                Write-Info "On remote Aarkam.Abodi storage nodes, map '$($missingHosts -join ' ')' to this server's LAN IP via internal DNS or hosts file."
            } catch {
                Write-Warn "Could not update '$hostsPath': $($_.Exception.Message). Add '127.0.0.1 $($missingHosts -join ' ')' manually so local Abodi/AM clients can resolve the Coordinator."
            }
        } else {
            Write-Ok "Sovereign hostname resolution verified for: $($candidateHosts -join ', ')."
        }
    }
}

# ------------------------------------------------------------------------------
# Step 9: Register & Start Windows Services ('Aarkam.Rokka' & 'Aarkam.Rokka.Gateway')
# ------------------------------------------------------------------------------
if (-not $UserOnly.IsPresent) {
    # Helper: Merge non-secret runtime Environment vars into service REG_MULTI_SZ without erasing existing operator secrets
    function Set-WindowsServiceEnvironment {
        param(
            [string]$SvcName,
            [hashtable]$Vars
        )
        $regPath = "HKLM:\SYSTEM\CurrentControlSet\Services\$SvcName"
        if (Test-Path $regPath) {
            $merged = @{}
            $existing = (Get-ItemProperty -Path $regPath -Name "Environment" -ErrorAction SilentlyContinue).Environment
            if ($null -ne $existing) {
                foreach ($line in $existing) {
                    $eqIdx = ([string]$line).IndexOf('=')
                    if ($eqIdx -gt 0) {
                        $k = ([string]$line).Substring(0, $eqIdx)
                        $v = ([string]$line).Substring($eqIdx + 1)
                        $merged[$k] = $v
                    }
                }
            }
            foreach ($entry in $Vars.GetEnumerator()) {
                $merged[$entry.Key] = $entry.Value
            }
            [string[]]$multiSz = @()
            foreach ($entry in ($merged.GetEnumerator() | Sort-Object Name)) {
                $multiSz += "$($entry.Key)=$($entry.Value)"
            }
            New-ItemProperty -Path $regPath -Name "Environment" -Value $multiSz -PropertyType MultiString -Force | Out-Null
        }
    }

    if ($deployCoord) {
        $coordBinPath = "`"$destCoord`" --config `"$coordConfigFile`""
        $coordDisplayName = "Aarkam Rokka Sovereign Storage Coordinator"
        $coordDescription = "Aarkam Rokka Sovereign Storage Coordinator, Raft MON Quorum Consensus, HRW Placement & Zero-Trust mTLS Node Enrollment CA"
        if ($null -eq (Get-Service -Name $CoordinatorServiceName -ErrorAction SilentlyContinue)) {
            Write-Info "Registering Windows Service '$CoordinatorServiceName'..."
            New-Service -Name $CoordinatorServiceName `
                -DisplayName $coordDisplayName `
                -BinaryPathName $coordBinPath `
                -StartupType Automatic `
                -Description $coordDescription | Out-Null
        } else {
            & sc.exe config $CoordinatorServiceName binPath= $coordBinPath start= auto | Out-Null
            & sc.exe config $CoordinatorServiceName DisplayName= $coordDisplayName | Out-Null
            & sc.exe description $CoordinatorServiceName $coordDescription | Out-Null
        }
        & sc.exe failure $CoordinatorServiceName reset= 86400 actions= restart/5000/restart/5000/restart/5000 | Out-Null
        Set-WindowsServiceEnvironment -SvcName $CoordinatorServiceName -Vars $envVars
        Write-Ok "Registered Windows Service '$CoordinatorServiceName' (Binary: $coordBinPath)."
    }

    if ($deployGateway) {
        $gwBinPath = "`"$destGateway`" --config `"$gwConfigFile`""
        $gwDisplayName = "Aarkam Rokka Sovereign Storage Gateway"
        $gwDescription = "Aarkam Rokka Sovereign Storage Gateway, AES-256-GCM Envelope Encryption & Ahmodi SIMD Cauchy Reed-Solomon Engine"
        if ($null -eq (Get-Service -Name $GatewayServiceName -ErrorAction SilentlyContinue)) {
            Write-Info "Registering Windows Service '$GatewayServiceName'..."
            New-Service -Name $GatewayServiceName `
                -DisplayName $gwDisplayName `
                -BinaryPathName $gwBinPath `
                -StartupType Automatic `
                -Description $gwDescription | Out-Null
        } else {
            & sc.exe config $GatewayServiceName binPath= $gwBinPath start= auto | Out-Null
            & sc.exe config $GatewayServiceName DisplayName= $gwDisplayName | Out-Null
            & sc.exe description $GatewayServiceName $gwDescription | Out-Null
        }
        if ($deployCoord) {
            & sc.exe config $GatewayServiceName depend= $CoordinatorServiceName | Out-Null
        }
        & sc.exe failure $GatewayServiceName reset= 86400 actions= restart/5000/restart/5000/restart/5000 | Out-Null
        Set-WindowsServiceEnvironment -SvcName $GatewayServiceName -Vars $envVars
        Write-Ok "Registered Windows Service '$GatewayServiceName' (Binary: $gwBinPath)."
    }

    function Write-CleanServiceStartupError {
        param(
            [string]$SvcName,
            [string]$BinaryMatch,
            [datetime]$SinceTime,
            [string]$DataDirectory
        )
        Write-Err "Service '$SvcName' could not be started."
        Write-Info "Verify your pre-provisioned PKI bundles and runtime environment variables, and check Windows Event Viewer (Application & System logs) for service '$SvcName'."
    }

    # Invoke compiled rokka-coordinator binary to initialize any missing keys/PKI and persist service environment
    # Zero cryptographic or secret logic executes in PowerShell.
    if (Test-Path $destCoord -PathType Leaf) {
        Write-Info "Delegating security bootstrap to compiled binary (rokka-coordinator --init-security)..."
        $secArgs = @(
            "--init-security",
            "--security-dir", $securityDir,
            "--meta-dir", $metaDir,
            "--coord-host", $coordHostName,
            "--gateway-host", $gwHostName,
            "--coord-url", $RokkaUrl,
            "--gateway-url", $GatewayUrl
        )
        if ($UserOnly.IsPresent) { $secArgs += "--user-only" }
        & $destCoord @secArgs
        if ($LASTEXITCODE -ne 0) {
            Write-Err "Compiled binary security bootstrap failed (exit code $LASTEXITCODE)."
            exit 1
        }
        $resolvedClusterCode = (& $destCoord --cluster-code 2>$null | Select-Object -First 1)
        if (-not [string]::IsNullOrWhiteSpace($resolvedClusterCode) -and -not $resolvedClusterCode.Trim().StartsWith("(")) {
            $ClusterCodeDisplay = "$($resolvedClusterCode.Trim())  (Immutable — generated once by rokka-coordinator --init-security; view via 'am cluster fingerprint')"
        }
        Write-Ok "Compiled binary security bootstrap completed."

        # Register the public Cluster Root CA certificate (ca.crt — public cert only, never private key)
        # in the local Windows Trusted Root store so AM CLI, Abodi, and local TLS clients trust the Coordinator out of the box.
        $publicCaCrtPath = Join-Path $securityDir "ca.crt"
        if (Test-Path $publicCaCrtPath -PathType Leaf) {
            try {
                $caCertObj = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($publicCaCrtPath)
                $existingRoot = Get-ChildItem -Path "Cert:\LocalMachine\Root" -ErrorAction SilentlyContinue | Where-Object { $_.Thumbprint -eq $caCertObj.Thumbprint }
                if (-not $existingRoot) {
                    Import-Certificate -FilePath $publicCaCrtPath -CertStoreLocation "Cert:\LocalMachine\Root" | Out-Null
                    Write-Ok "Trusted public Cluster Root CA ($($caCertObj.Thumbprint)) in Cert:\LocalMachine\Root."
                } else {
                    Write-Ok "Public Cluster Root CA ($($caCertObj.Thumbprint)) is already trusted in Cert:\LocalMachine\Root."
                }
            } catch {
                Write-Warn "Could not automatically import '$publicCaCrtPath' into Cert:\LocalMachine\Root: $($_.Exception.Message)"
                Write-Info "Import manually: Import-Certificate -FilePath `"$publicCaCrtPath`" -CertStoreLocation `"Cert:\LocalMachine\Root`""
            }
        }
    }

    $shouldStart = (-not $SkipStartServices.IsPresent) -or $StartServices.IsPresent
    if ($shouldStart) {
        if ($deployCoord -and (Test-Path $destCoord)) {
            Write-Info "Starting Windows Service '$CoordinatorServiceName'..."
            $coordStartTime = (Get-Date).AddSeconds(-2)
            try {
                Start-Service -Name $CoordinatorServiceName -ErrorAction Stop
                Start-Sleep -Seconds 2
                $cState = Get-Service -Name $CoordinatorServiceName
                if ($cState.Status -eq "Running") {
                    Write-Ok "Service '$CoordinatorServiceName' is active and running."
                    try {
                        $cResp = Invoke-WebRequest -Uri "http://127.0.0.1:$CoordinatorPort/health" -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
                        Write-Ok "Rokka Coordinator Health Probe (http://127.0.0.1:$CoordinatorPort/health) returned HTTP $($cResp.StatusCode)."
                    } catch {
                        Write-Warn "Coordinator health probe on http://127.0.0.1:$CoordinatorPort/health is still warming up."
                    }
                } else {
                    Write-Warn "Service '$CoordinatorServiceName' status is '$($cState.Status)'. Inspect Event Viewer or logs in '$logsDir'."
                }
            } catch {
                Write-CleanServiceStartupError -SvcName $CoordinatorServiceName -BinaryMatch "rokka-coordinator" -SinceTime $coordStartTime -DataDirectory $metaDir
                exit 1
            }
        }

        if ($deployGateway -and (Test-Path $destGateway)) {
            Write-Info "Starting Windows Service '$GatewayServiceName'..."
            $gwStartTime = (Get-Date).AddSeconds(-2)
            try {
                Start-Service -Name $GatewayServiceName -ErrorAction Stop
                Start-Sleep -Seconds 2
                $gState = Get-Service -Name $GatewayServiceName
                if ($gState.Status -eq "Running") {
                    Write-Ok "Service '$GatewayServiceName' is active and running."
                    try {
                        $gResp = Invoke-WebRequest -Uri "http://127.0.0.1:$GatewayPort/health" -UseBasicParsing -TimeoutSec 5 -ErrorAction Stop
                        Write-Ok "Rokka Gateway Health Probe (http://127.0.0.1:$GatewayPort/health) returned HTTP $($gResp.StatusCode)."
                    } catch {
                        Write-Warn "Gateway health probe on http://127.0.0.1:$GatewayPort/health is still warming up."
                    }
                } else {
                    Write-Warn "Service '$GatewayServiceName' status is '$($gState.Status)'. Inspect Event Viewer or logs in '$logsDir'."
                }
            } catch {
                Write-CleanServiceStartupError -SvcName $GatewayServiceName -BinaryMatch "rokka-gateway" -SinceTime $gwStartTime -DataDirectory $catalogDir
                exit 1
            }
        }
    } else {
        Write-Info "Skipped service startup (-SkipStartServices). Start manually via: Start-Service -Name '$CoordinatorServiceName', '$GatewayServiceName'"
    }
} else {
    if (Test-Path $destCoord -PathType Leaf) {
        Write-Info "Delegating security bootstrap to compiled binary (rokka-coordinator --init-security --user-only)..."
        $userSecArgs = @(
            "--init-security",
            "--security-dir", $securityDir,
            "--meta-dir", $metaDir,
            "--coord-host", $coordHostName,
            "--gateway-host", $gwHostName,
            "--coord-url", $RokkaUrl,
            "--gateway-url", $GatewayUrl,
            "--user-only"
        )
        & $destCoord @userSecArgs
        if ($LASTEXITCODE -ne 0) {
            Write-Err "Compiled binary security bootstrap failed (exit code $LASTEXITCODE)."
            exit 1
        }
        $resolvedClusterCode = (& $destCoord --cluster-code 2>$null | Select-Object -First 1)
        if (-not [string]::IsNullOrWhiteSpace($resolvedClusterCode) -and -not $resolvedClusterCode.Trim().StartsWith("(")) {
            $ClusterCodeDisplay = "$($resolvedClusterCode.Trim())  (Immutable — generated once by rokka-coordinator --init-security; view via 'am cluster fingerprint')"
        }
        Write-Ok "Compiled binary security bootstrap completed (User scope)."

        $publicCaCrtPath = Join-Path $securityDir "ca.crt"
        if (Test-Path $publicCaCrtPath -PathType Leaf) {
            try {
                $caCertObj = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($publicCaCrtPath)
                $existingRoot = Get-ChildItem -Path "Cert:\CurrentUser\Root" -ErrorAction SilentlyContinue | Where-Object { $_.Thumbprint -eq $caCertObj.Thumbprint }
                if (-not $existingRoot) {
                    Import-Certificate -FilePath $publicCaCrtPath -CertStoreLocation "Cert:\CurrentUser\Root" | Out-Null
                    Write-Ok "Trusted public Cluster Root CA ($($caCertObj.Thumbprint)) in Cert:\CurrentUser\Root."
                } else {
                    Write-Ok "Public Cluster Root CA ($($caCertObj.Thumbprint)) is already trusted in Cert:\CurrentUser\Root."
                }
            } catch {
                Write-Warn "Could not automatically import '$publicCaCrtPath' into Cert:\CurrentUser\Root: $($_.Exception.Message)"
            }
        }
    }
}

# ------------------------------------------------------------------------------
# Step 10: Print Complete Installation & Rokka Cluster Activation Summary
# ------------------------------------------------------------------------------
Write-Host ""
$coordinatorFootprint = Get-RokkaCoordinatorFootprint `
    -OsCaption $osCaption `
    -PhysicalCores $physicalCores `
    -LogicalProcessors $logicalProcessors `
    -TotalRamGB $totalRamGB `
    -PhysicalDiskCount $physicalDiskCount
Write-Host "==============================================================================" -ForegroundColor Green
Write-Host " Aarkam Rokka Sovereign Storage Engine (v$RokkaReleaseVersion-GA) Installation Complete (Windows x64)" -ForegroundColor Green
Write-Host "==============================================================================" -ForegroundColor Green
Write-Host "  Coordinator Service Name:     $CoordinatorServiceName"
Write-Host "  Gateway Service Name:         $GatewayServiceName"
Write-Host "  Deployment Role:              $Role (Default Storage Policy: $DefaultStoragePolicy)"
Write-Host "  Cluster Code:                 $ClusterCodeDisplay"
Write-Host "  Rokka Coordinator:            $RokkaUrl"
Write-Host "  Coordinator gRPC (Internal):  http://127.0.0.1:$CoordinatorPort (Health: http://127.0.0.1:$CoordinatorPort/health)"
Write-Host "  Rokka Gateway (HTTPS):        $GatewayUrl"
Write-Host "  Rokka Gateway (HTTP):         http://${gwHostName}:$GatewayPort (Health: http://127.0.0.1:$GatewayPort/health)"
Write-Host "  SPIFFE Trust Domain:          spiffe://$TrustDomain"
Write-Host "  Binary Directory:             $binDir"
Write-Host "  Configuration Directory:      $configDir"
Write-Host "  Security Directory:           $securityDir"
Write-Host "  Metadata Directory:           $metaDir"
Write-Host "  Gateway Catalog Directory:    $catalogDir"
Write-Host "  Logs Directory:               $logsDir"
Write-Host "  Service Status Command:       Get-Service -Name '$CoordinatorServiceName', '$GatewayServiceName'"
Write-Host "------------------------------------------------------------------------------" -ForegroundColor Cyan
Write-Host " NEXT STEPS — PROVISIONING & CLUSTER ACTIVATION" -ForegroundColor Yellow
Write-Host "------------------------------------------------------------------------------" -ForegroundColor Cyan
Write-Host "  AarkamCP (Customer Portal) Url: $AarkamCpLoginUrl" -ForegroundColor White
Write-Host "  AarkamCP Subscription Portal:   $AarkamCpSubscriptionUrl" -ForegroundColor White
Write-Host "  Rokka Coordinator Footprint:    $($coordinatorFootprint.ArkFingerprint)" -ForegroundColor Green
Write-Host "  Cluster Code (For Binding):     $ClusterCodeDisplay" -ForegroundColor White
Write-Host "  Host Diagnostic Profile:        $($coordinatorFootprint.HardwareSummary)" -ForegroundColor Gray
Write-Host ""
Write-Host "  [STEP 1] Backup Security Recovery Credentials:" -ForegroundColor Cyan
Write-Host "    Store the keys printed above by 'rokka-coordinator --init-security' safely in your enterprise vault."
Write-Host "    (All cryptographic keys and PKI bundles were initialized by the compiled binary; zero crypto runs in shell.)"
Write-Host ""
Write-Host "  [STEP 2] Bind Cluster Footprint & Download Activation Bundle on AarkamCP:" -ForegroundColor Cyan
Write-Host "    1. Sign in to AarkamCP:        $AarkamCpLoginUrl"
Write-Host "    2. Open Subscription Portal:   $AarkamCpSubscriptionUrl"
Write-Host "    3. Register Cluster Fingerprint ($($coordinatorFootprint.ArkFingerprint)) and ROKKA_CLUSTER_CODE (printed above by --init-security),"
Write-Host "       configure operators, and download your activation bundle (.arkbundle)."
Write-Host ""
Write-Host "  [STEP 3] Activate & Verify Offline via AM CLI:" -ForegroundColor Cyan
Write-Host "    am config set --endpoint `"$RokkaUrl`""
Write-Host "    am cluster fingerprint"
Write-Host "    am license inspect --bundle .\<your-bundle>.arkbundle"
Write-Host "    am license apply --bundle .\<your-bundle>.arkbundle"
Write-Host "    am auth login --username <operator-username>"
Write-Host "    am cluster status"
Write-Host "==============================================================================" -ForegroundColor Green
