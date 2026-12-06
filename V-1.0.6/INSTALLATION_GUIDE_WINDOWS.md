# Aarkam Rokka (`v1.0.6-GA`) — Windows Server Installation Guide

This guide provides a complete, step-by-step reference for installing, securing, activating, and operating **Aarkam Rokka Sovereign Storage Engine (`v1.0.6-GA`)** on **Windows Server 2022 / 2025** (and Windows 10/11 Enterprise/Pro x64 for evaluation).

> **Other Platforms:**
> - **Linux (Ubuntu / Debian / RHEL / Rocky / AlmaLinux):** [INSTALLATION_GUIDE_LINUX.md](INSTALLATION_GUIDE_LINUX.md)
> - **Docker & Docker Compose:** [INSTALLATION_GUIDE_CONTAINERS.md](INSTALLATION_GUIDE_CONTAINERS.md)
> - **Overview & Platform Matrix:** [INSTALLATION_GUIDE.md](INSTALLATION_GUIDE.md)

---

## 1. Architecture & Components Installed

A standard Windows installation deploys **both** sovereign services onto the host and registers them as native Windows Services with automatic crash recovery:

| Windows Service | Binary | Default Ports | Role |
| :--- | :--- | :---: | :--- |
| **`Aarkam.Rokka`** | `rokka-coordinator.exe` | **57774** (HTTPS/mTLS)<br>**7774** (Internal gRPC / HTTP/2) | Control Plane: Raft MON Quorum, HRW Placement, Node Enrollment CA, Operator Auth, Metadata LSM Store |
| **`Aarkam.Rokka.Gateway`** | `rokka-gateway.exe` | **57772** (HTTPS S3/KV)<br>**7772** (HTTP S3/KV) | Data Plane: S3-Compatible REST & Key-Value Gateway, AES-256-GCM Envelope Encryption, Ahmodi Cauchy Reed-Solomon EC |

`Aarkam.Rokka.Gateway` is registered with a Windows Service dependency on `Aarkam.Rokka` so the Coordinator always starts first.

---

## 2. Ecosystem Version Compatibility Matrix

| Component | Required Version | Notes |
| :--- | :---: | :--- |
| **Aarkam Rokka (`Aarkam.Rokka` & `Aarkam.Rokka.Gateway`)** | **`v1.0.6-GA`** | Self-contained single-file .NET 10.0 x64 binaries (no .NET SDK required on host) |
| **Aarkam Abodi Node Agent (`Aarkam.Abodi`)** | **`>= v1.0.5`** | Storage node daemon (`:57775` / `:57776` mTLS) |
| **Aarkam Kdouja SAT Engine** | **`v1.0.7`** | Embedded LSM metadata & catalog storage engine |
| **Aarkam Ahmodi Cauchy EC** | **`v1.0.1`** | SIMD Reed-Solomon erasure coding (`4+2`, `8+3`, `8+4`, `16+4`) |
| **Aarkam AM Fleet CLI (`am`)** | **`>= v1.0.5`** | Operator CLI for licensing, auth, and cluster management |

---

## 3. Prerequisites & Hardware Baseline

### Operating System & Privileges
- **OS:** Windows Server 2022 (Build 20348+) or Windows Server 2025 (64-bit x64 / AMD64). Windows 10 21H2+ / Windows 11 x64 supported for evaluation.
- **Shell:** PowerShell 5.1 or PowerShell 7+ run **as Administrator** (required for `Program Files`, NTFS ACL hardening, Firewall rules, `hosts`, Trusted Root CA import, and Windows Service registration).
- **Time Synchronization:** Windows Time Service (`w32time`) must be running. Raft consensus and mTLS certificates require synchronized system clocks (skew < 5 seconds). The installer starts `w32time` automatically if stopped.

### Hardware Recommendations

| Resource | Evaluation / Lab | Production Minimum | Production Recommended |
| :--- | :---: | :---: | :---: |
| **CPU** | 2 vCPU (x64) | 4 Cores (x64, AVX2) | 8+ Cores (x64, AVX2/AVX-512) |
| **RAM** | 4 GB | 8 GB | 16–32 GB |
| **Metadata Disk (`C:\ProgramData\Aarkam\Rokka`)** | 10 GB free | 50 GB NVMe/SSD | 100+ GB Enterprise NVMe (RAID-1) |
| **Network** | 1 Gbps | 10 Gbps | 25/100 Gbps (RDMA optional) |

### Required Network Ports (Inbound on Coordinator/Gateway Host)

| Port | Protocol | Direction | Purpose |
| :---: | :---: | :---: | :--- |
| **`57774`** | TCP (HTTPS / mTLS) | Inbound | Coordinator control plane, `am` CLI, `Aarkam.Abodi` heartbeats & enrollment |
| **`7774`** | TCP (HTTP/2 gRPC) | Internal / Loopback | Local Gateway → Coordinator gRPC & `/health` liveness probe |
| **`57772`** | TCP (HTTPS) | Inbound | S3-compatible REST API & Key-Value data plane |
| **`7772`** | TCP (HTTP) | Internal / VPC | Internal S3 REST API & `/health` liveness probe |

---

## 4. Windows Directory Architecture (Best-Practice Layout)

Rokka strictly separates **immutable executable binaries** from **mutable machine state**:

```text
C:\Program Files\Aarkam\Rokka\                # Immutable Code (Safe to wipe/replace on upgrade)
└── bin\
    ├── rokka-coordinator.exe                 # Coordinator self-contained binary
    └── rokka-gateway.exe                     # Gateway self-contained binary

C:\ProgramData\Aarkam\Rokka\                  # Mutable Machine State (Preserved across upgrades; Backup/DR target)
├── Config\                                   # Live machine configuration
│   ├── coordinator.settings.json             # Coordinator runtime config
│   └── gateway.settings.json                 # Gateway runtime config
├── Security\                                 # [ACL: SYSTEM + Administrators ONLY]
│   ├── ca.pfx                                # Cluster Root CA private bundle (PKCS#12)
│   ├── ca.crt                                # Cluster Root CA public certificate (PEM — safe to distribute)
│   ├── rokka-server-tls.pfx                  # Server TLS certificate for Coordinator & Gateway
│   ├── cluster.code                          # Immutable cluster identifier (generated once)
│   └── rokka.env                             # Restricted key/environment reference
├── Coordinator\
│   └── metadata\                             # [ACL: SYSTEM + Administrators ONLY]
│       ├── kdouja.license                    # Commercial Kdouja SAT license (.arklic)
│       ├── ca.pfx                            # Synced Root CA copy for Coordinator engine
│       ├── manifest\                         # Kdouja LSM manifest
│       ├── pages\                            # Kdouja LSM SSTable pages
│       └── wal\                              # Encrypted Write-Ahead Log
├── Gateway\
│   └── catalog\                              # S3 bucket & object catalog (Kdouja LSM)
│       ├── kdouja.license                    # Commercial Kdouja SAT license (.arklic)
│       └── ...
└── Logs\                                     # Serilog hourly-rolling structured logs
    ├── rokka-*.log
    └── ...
```

### Why This Separation Matters
- **Zero-risk upgrades:** Replacing `C:\Program Files\Aarkam\Rokka\bin\` never touches certificates, `cluster.code`, databases, licenses, or operator configs.
- **Single backup boundary:** Backing up `C:\ProgramData\Aarkam\Rokka\` captures 100% of your cluster state.
- **Security isolation:** `Security\` and `Coordinator\metadata\` have NTFS inheritance disabled and are locked exclusively to `NT AUTHORITY\SYSTEM` and `BUILTIN\Administrators`.
- **Automatic legacy migration:** If upgrading from an older installation under `C:\ProgramData\Rokka\`, the installer automatically copies missing state files (`Security`, `Coordinator\metadata`, `Gateway\catalog`) into `C:\ProgramData\Aarkam\Rokka\` without overwriting existing files.

---

## 5. Step-by-Step Installation

### Step 5.1 — Download & Verify Release Artifacts
1. Download the Windows release package (`rokka-v1.0.6-win-x64.zip`), `install-rokka.ps1`, and `SHA256SUMS.txt` into a staging folder (for example, `C:\Rokka-Install\`).
2. Verify the archive checksum in PowerShell:
   ```powershell
   Get-FileHash .\rokka-v1.0.6-win-x64.zip -Algorithm SHA256
   Get-Content .\SHA256SUMS.txt | Select-String "win-x64"
   ```

### Step 5.2 — Run Pre-Flight Check (Optional)
Before making any changes to the server, run `-CheckOnly` to validate OS build, RAM, disk space, and hardware footprint:
```powershell
.\install-rokka.ps1 -CheckOnly
```

### Step 5.3 — Run the Automated Production Installer
Open **PowerShell as Administrator**, navigate to the folder containing `install-rokka.ps1` and `rokka-v1.0.6-win-x64.zip`, and run:

```powershell
.\install-rokka.ps1
```

#### What the Installer Does Under the Hood (Step by Step)
1. **System & Resource Validation:** Verifies x64 architecture, PowerShell 5.1+, Administrator elevation, OS build, RAM, free disk space on `$DataDir`, and ensures `w32time` is running.
2. **Directory Creation & NTFS ACL Hardening:** Creates the `Program Files` and `ProgramData` directory trees and locks `Security\` and `Coordinator\metadata\` to `SYSTEM` + `Administrators`.
3. **Graceful Stop & Legacy Migration:** Stops any running `Aarkam.Rokka` / `Aarkam.Rokka.Gateway` (or legacy `Rokka.Coordinator` / `Rokka.Gateway`) services, removes legacy service registrations, and non-destructively migrates any legacy state from `C:\ProgramData\Rokka\` → `C:\ProgramData\Aarkam\Rokka\`.
4. **Binary Deployment:** Extracts and installs `rokka-coordinator.exe` and `rokka-gateway.exe` into `C:\Program Files\Aarkam\Rokka\bin\` and cleans up any stale config files in `Program Files`.
5. **Decoupled Configuration Generation:** Writes `coordinator.settings.json` and `gateway.settings.json` (including `SerilogConfig:LogDirectory`) to `C:\ProgramData\Aarkam\Rokka\Config\` with **zero plaintext secrets**.
6. **Runtime Environment & PATH:** Persists non-secret URLs and TLS paths in `Machine` scope and adds `C:\Program Files\Aarkam\Rokka\bin` to `PATH`.
7. **Windows Defender Firewall:** Creates inbound TCP allow rules for ports `7774`, `57774`, `7772`, and `57772`.
8. **Local `.aarkam` Hostname Resolution:** Checks whether `rokka-coordinator.aarkam` and `rokka-gateway.aarkam` resolve via DNS or `C:\Windows\System32\drivers\etc\hosts`; if unresolved, appends `127.0.0.1 rokka-coordinator.aarkam rokka-gateway.aarkam` and flushes DNS cache.
9. **Windows Service Registration:** Registers `Aarkam.Rokka` and `Aarkam.Rokka.Gateway` pointing to `--config "C:\ProgramData\Aarkam\Rokka\Config\..."`, configures automatic restart-on-failure (5s backoff), and merges non-secret environment variables into each service's `REG_MULTI_SZ` `Environment` registry value.
10. **Compiled Security Bootstrap (`rokka-coordinator --init-security`):** Delegates all cryptographic key generation, PKI creation (`ca.pfx`, `ca.crt`, `rokka-server-tls.pfx`), immutable `ClusterCode` generation, and secret persistence strictly to the compiled `rokka-coordinator.exe` binary. **Zero cryptographic logic runs in PowerShell.**
11. **Local OS Root CA Trust:** Automatically imports the **public** `C:\ProgramData\Aarkam\Rokka\Security\ca.crt` into `Cert:\LocalMachine\Root` (idempotent, verified by thumbprint) so `am` CLI, local `Aarkam.Abodi`, and TLS clients trust the Coordinator immediately.
12. **Service Startup & Health Probes:** Starts `Aarkam.Rokka` then `Aarkam.Rokka.Gateway`, and probes `http://127.0.0.1:7774/health` and `http://127.0.0.1:7772/health`.

---

## 6. Installer Parameters Reference

All security credentials, PKI bundles, and cluster codes are managed exclusively by the compiled binary (`rokka-coordinator --init-security`) and are **never** passed as script parameters.

| Parameter | Default | Description |
| :--- | :--- | :--- |
| `-RokkaUrl` | `https://rokka-coordinator.aarkam:57774` | Public/internal HTTPS endpoint for the Coordinator |
| `-GatewayUrl` | `https://rokka-gateway.aarkam:57772` | Public/internal HTTPS endpoint for the Gateway |
| `-TrustDomain` | `aarkam.cluster` | Zero-Trust SPIFFE trust domain |
| `-CoordinatorPort` | `7774` | Coordinator internal HTTP/2 gRPC & `/health` port |
| `-CoordinatorHttpsPort` | `57774` | Coordinator HTTPS / mTLS control plane port |
| `-GatewayPort` | `7772` | Gateway HTTP REST & `/health` port |
| `-GatewayHttpsPort` | `57772` | Gateway HTTPS REST port |
| `-DefaultStoragePolicy` | `4+2` | Default Ahmodi Cauchy RS policy (`4+2`, `8+3`, `8+4`, `16+4`) |
| `-DataDir` | `C:\ProgramData\Aarkam\Rokka` | Root directory for Config, Security, Metadata, Catalog, and Logs |
| `-SourcePath` | *(Auto-detected)* | Path to release `.zip` archive or extracted binary folder |
| `-ResetMetadata` | `$false` | Wipes `Coordinator\metadata` and `Gateway\catalog` before starting (fresh reinstall only) |
| `-SkipStartServices` | `$false` | Registers services without starting them immediately |
| `-UserOnly` | `$false` | Non-admin evaluation install under `%LOCALAPPDATA%\Aarkam\Rokka` (no Windows Services) |
| `-CheckOnly` | `$false` | Runs pre-flight checks and prints footprint without modifying the system |

---

## 7. Security Model Explained

### Zero-Secret Shell Scripts
`install-rokka.ps1` contains **no** key generation, **no** certificate creation, and **no** hardcoded secrets. During Step 10, it invokes:
```powershell
rokka-coordinator.exe --init-security --security-dir "C:\ProgramData\Aarkam\Rokka\Security" --meta-dir "C:\ProgramData\Aarkam\Rokka\Coordinator\metadata" ...
```
The compiled binary performs all cryptographic operations in memory:
- Generates missing keys (`ROKKA_MASTER_KEY`, `ROKKA_WAL_ENCRYPTION_KEY`, `ROKKA_CLUSTER_CA_PASSWORD`, `ROKKA_CLUSTER_SECRET`, `ROKKA_ACCESS_KEY_ID`, `ROKKA_SECRET_ACCESS_KEY`).
- Generates the **immutable `ClusterCode`** once (stored in `C:\ProgramData\Aarkam\Rokka\Security\cluster.code` and persisted in `ROKKA_CLUSTER_CODE` / `CLUSTER_CODE`). It never changes across upgrades or key rotations.
- Generates `ca.pfx`, `ca.crt`, and `rokka-server-tls.pfx` (with SANs for `rokka-coordinator.aarkam`, `rokka-gateway.aarkam`, `localhost`, `127.0.0.1`, and the host's machine name) if not already present.
- Persists runtime secrets directly into Windows `Machine` environment scope and the Windows Service `REG_MULTI_SZ` `Environment` keys for `Aarkam.Rokka` and `Aarkam.Rokka.Gateway`.

> **Important:** Immediately record and store the recovery credentials printed by `--init-security` in your enterprise password vault (e.g., CyberArk, HashiCorp Vault, or offline HSM backup). If `ROKKA_WAL_ENCRYPTION_KEY` or `ROKKA_MASTER_KEY` is lost, encrypted metadata/objects cannot be decrypted.

### Key Rotation vs. Immutable `ClusterCode`
If you ever need to rotate cryptographic keys/certificates in a lab or during a planned rotation ceremony, invoke `rokka-coordinator.exe --init-security --rotate-keys`. Note that:
- `ClusterCode` remains **immutable** (never rotated).
- Rotating `ROKKA_WAL_ENCRYPTION_KEY` requires resetting or re-encrypting the WAL, and rotating `ca.pfx` requires redistributing the new `ca.crt` to all nodes and clients.

---

## 8. Licensing & Sovereign Genesis Activation

### 8.1 — Embedded Kdouja Engine License (`.arklic`)
Fresh nodes start with a 30-day evaluation period. On nodes that were previously commercially activated (or when applying a commercial Kdouja SAT license), place your `.arklic` file as `kdouja.license` in **both** Kdouja store directories before starting the services:

```powershell
# Run in Administrator PowerShell
Copy-Item ".\ARK-SOV-SAT-KDOUJA-ENTERPRISE-*.arklic" "C:\ProgramData\Aarkam\Rokka\Coordinator\metadata\kdouja.license" -Force
Copy-Item ".\ARK-SOV-SAT-KDOUJA-ENTERPRISE-*.arklic" "C:\ProgramData\Aarkam\Rokka\Gateway\catalog\kdouja.license" -Force
Start-Service -Name "Aarkam.Rokka", "Aarkam.Rokka.Gateway"
```

### 8.2 — Cluster Genesis Bundle Activation (`.arkbundle`) via AM CLI
1. Retrieve your canonical hardware fingerprint and immutable `ClusterCode`:
   ```powershell
   rokka-coordinator --fingerprint
   ```
   *(Or via AM CLI: `am cluster fingerprint`)*
2. Sign in to **AarkamCP** (`https://aarkam.io/Administration/CurrentSubscription`), register the `ARK-FP-...` fingerprint and `ClusterCode`, configure your initial enterprise operators, and download the signed `.arkbundle`.
3. Apply the bundle offline using **AM CLI**:
   ```powershell
   am config set --endpoint "https://rokka-coordinator.aarkam:57774"
   am license inspect --bundle .\cluster-genesis.arkbundle
   am license apply --bundle .\cluster-genesis.arkbundle
   am auth login --username "<operator-username>"
   am cluster status
   ```

---

## 9. Connecting Remote `Aarkam.Abodi` Nodes & Operator Workstations

When `Aarkam.Abodi` storage nodes or `am` CLI workstations run on **separate machines**:

1. **DNS / Hosts Resolution:** Map `rokka-coordinator.aarkam` and `rokka-gateway.aarkam` to this server's LAN IP in your internal DNS server (recommended) or each client's `C:\Windows\System32\drivers\etc\hosts` (`/etc/hosts` on Linux):
   ```text
   10.20.30.10  rokka-coordinator.aarkam rokka-gateway.aarkam
   ```
2. **Distribute & Trust Public Root CA (`ca.crt`):** Copy **only** the public certificate `C:\ProgramData\Aarkam\Rokka\Security\ca.crt` (never `ca.pfx`) to each remote Windows workstation/node and import it:
   ```powershell
   Import-Certificate -FilePath ".\ca.crt" -CertStoreLocation "Cert:\LocalMachine\Root"
   ```
   On remote Linux nodes:
   ```bash
   sudo cp ./ca.crt /usr/local/share/ca-certificates/aarkam-rokka-ca.crt
   sudo update-ca-certificates
   ```

---

## 10. Operations, Logs, Upgrades & Backup

### Service Management & Health Checks
```powershell
# Check status
Get-Service -Name "Aarkam.Rokka", "Aarkam.Rokka.Gateway"

# Restart services cleanly (Coordinator first, then Gateway)
Restart-Service -Name "Aarkam.Rokka" -Force
Restart-Service -Name "Aarkam.Rokka.Gateway"

# Health probes
Invoke-RestMethod http://127.0.0.1:7774/health
Invoke-RestMethod http://127.0.0.1:7772/health
```

### Viewing Logs
- **Application Logs (Serilog):** `C:\ProgramData\Aarkam\Rokka\Logs\` (hourly rolling files, retained per `SerilogConfig:RetentionDays`).
  ```powershell
  Get-ChildItem "C:\ProgramData\Aarkam\Rokka\Logs" | Sort-Object LastWriteTime -Descending | Select-Object -First 5
  Get-Content (Get-ChildItem "C:\ProgramData\Aarkam\Rokka\Logs\*.log" | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName -Tail 100 -Wait
  ```
- **Windows Event Viewer (Service / Crash Diagnostics):**
  ```powershell
  Get-WinEvent -LogName Application -MaxEvents 20 | Where-Object { $_.Message -match "Rokka|Kdouja|Aarkam" } | Format-List TimeCreated, ProviderName, Message
  ```

### Upgrading to a Newer Version
Simply download the new release archive and re-run `.\install-rokka.ps1` as Administrator. The installer stops both services, replaces only the binaries in `C:\Program Files\Aarkam\Rokka\bin\`, preserves all state in `C:\ProgramData\Aarkam\Rokka\`, and restarts both services.

### Backup & Disaster Recovery
1. Stop services briefly (or use VSS snapshot) for a point-in-time consistent backup:
   ```powershell
   Stop-Service -Name "Aarkam.Rokka.Gateway", "Aarkam.Rokka"
   Compress-Archive -Path "C:\ProgramData\Aarkam\Rokka\*" -DestinationPath "D:\Backups\rokka-state-$(Get-Date -Format yyyyMMdd-HHmm).zip"
   Start-Service -Name "Aarkam.Rokka", "Aarkam.Rokka.Gateway"
   ```
2. Store the backup archive encrypted alongside your vaulted `rokka.env` / recovery keys.

### Clean Uninstall
```powershell
# Run in Administrator PowerShell
Stop-Service -Name "Aarkam.Rokka.Gateway", "Aarkam.Rokka" -Force -ErrorAction SilentlyContinue
sc.exe delete Aarkam.Rokka.Gateway
sc.exe delete Aarkam.Rokka
Remove-Item "C:\Program Files\Aarkam\Rokka" -Recurse -Force -ErrorAction SilentlyContinue
# Optional: remove all data, configs, logs, and certificates (IRREVERSIBLE)
# Remove-Item "C:\ProgramData\Aarkam\Rokka" -Recurse -Force
```

---

## 11. Troubleshooting Runbook

| Symptom | Root Cause | Resolution |
| :--- | :--- | :--- |
| **`LicenseViolationException`: "This node was previously commercially activated..."** | `kdouja.license` is missing from `C:\ProgramData\Aarkam\Rokka\Coordinator\metadata\` (or `Gateway\catalog\`). | Copy your valid `.arklic` file to `C:\ProgramData\Aarkam\Rokka\Coordinator\metadata\kdouja.license` and `Gateway\catalog\kdouja.license`, then start both services. |
| **`TLS_CERTIFICATE_ERROR` when running `am auth login`** | Public `ca.crt` is not trusted in Windows' Trusted Root store on the machine running `am`. | Run `Import-Certificate -FilePath "C:\ProgramData\Aarkam\Rokka\Security\ca.crt" -CertStoreLocation "Cert:\LocalMachine\Root"` in Administrator PowerShell. |
| **Storage nodes (`Aarkam.Abodi`) flip to `Offline` after 30s** | `rokka-coordinator.aarkam` does not resolve to the Coordinator IP on the Abodi host. | Add an internal DNS A-record or `hosts` entry mapping `rokka-coordinator.aarkam` to the Coordinator's LAN IP (or `127.0.0.1` if local). |
| **Service fails to start with no log in `Logs\`** | Early startup crash before Serilog file sink initialized (e.g., missing env var or corrupt config JSON). | Inspect Event Viewer (`Get-WinEvent -LogName Application -MaxEvents 15`) or run `& "C:\Program Files\Aarkam\Rokka\bin\rokka-coordinator.exe" --config "C:\ProgramData\Aarkam\Rokka\Config\coordinator.settings.json"` directly in Admin PowerShell to see console output. |
| **`Access to the path ... is denied`** | Command was run in a non-elevated PowerShell window. | `Security\` and `Coordinator\metadata\` are intentionally restricted to `SYSTEM` + `Administrators`. Re-open PowerShell **as Administrator**. |
