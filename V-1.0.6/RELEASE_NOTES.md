# Aarkam Rokka Release Notes (`v1.0.6`)

| Release Metadata | Specification |
| :--- | :--- |
| **Product** | Aarkam Rokka — Sovereign Distributed Storage Fabric (`Aarkam.Rokka` & `Aarkam.Rokka.Gateway`) |
| **Release Version** | `v1.0.6` (`V-1.0.6-GA`) |
| **Release Date** | December 2026 |
| **Supported Platforms** | Linux `x86_64`, Windows Server `x64`, Docker (`linux/amd64`) |
| **Compatible Ecosystem** | Abodi `v1.0.5+`, AM CLI `v1.0.5+`, Kdouja `v1.0.7` |
| **Official Repository** | `https://github.com/aarkamio/Aarkam.Rokka` |
| **Official Docker Image** | `aarkam/aarkam.rokka:v1.0.6` |

---

## 1. Key Achievements in `v1.0.6`

- **Immutable Generate-Once `ClusterCode` (`ClusterCodeResolver` & `SecurityBootstrapRunner`)**: `ClusterCode` is now strictly generated once by `rokka-coordinator --init-security`, persisted to `cluster.code` and `ROKKA_CLUSTER_CODE` / `CLUSTER_CODE` environment variables (never user-supplied, never read from `appsettings.json`, and never rotated even on `--rotate-keys`). Displayed automatically by `rokka-coordinator --fingerprint`, `rokka-coordinator --cluster-code`, and `am cluster fingerprint`.
- **Zero-Secret Shell Installers & Standardized Aarkam Data Paths**: Removed all sensitive parameters (`-ClusterCode`, `-CaPfxPath`, `-TlsPfxPath`, `-S3AccessKeyId` / `--ca-pfx`, `--tls-pfx`, `--s3-access-key`) from `install-rokka.ps1` and `install-rokka.sh`, and standardized data directories to `C:\ProgramData\Aarkam\Rokka` (Windows) and `/var/lib/aarkam/rokka` / `/etc/aarkam/rokka` (Linux).
- **Refactored Multi-Sink Serilog & Startup Guard**: Fixed boolean sink parsing, hourly log retention, product identity (`Aarkam.Rokka` / `Aarkam.Rokka.Gateway`), `AddHttpLogging` DI registration, and wrapped both `Rokka.Coordinator/Program.cs` and `Rokka.Gateway/Program.cs` in Serilog bootstrap `try / catch / finally` blocks.
- **Windows CA Passphrase Environment Resolution Fix**: `CoordinatorServicesRegistration.ResolveCaPassword()` now checks `Process` -> `Machine` -> `User` environment scopes on Windows so `am auth login` and Coordinator startup succeed reliably even from already-open shells or IDEs.

---

## 2. How to Use the Updates

### Deploying or Upgrading to `v1.0.6`
**Linux (`x86_64`):**
```bash
sha256sum -c SHA256SUMS.txt
unzip rokka-v1.0.6-linux-x64.zip -d rokka-install
cd rokka-install && chmod +x install-rokka.sh
sudo ./install-rokka.sh
```

**Windows Server (`x64`):**
```powershell
Expand-Archive -Path .\rokka-v1.0.6-win-x64.zip -DestinationPath .\rokka-install
cd .\rokka-install
.\install-rokka.ps1
```

**Docker:**
```bash
docker pull aarkam/aarkam.rokka:v1.0.6
docker compose up -d
```

### Retrieving Cluster Fingerprint, Cluster Code & Activating Offline
```bash
# Retrieve hardware fingerprint & immutable cluster code
rokka-coordinator --fingerprint
am cluster fingerprint

# Inspect and apply your AarkamCP activation bundle offline
am config set --endpoint "https://rokka-coordinator.aarkam:57774"
am license inspect --bundle ./cluster.arkbundle
am license apply --bundle ./cluster.arkbundle
am auth login --username <operator-username>
am cluster status
```

---

## 3. Distribution Packages (`V-1.0.6`)

| Package | Platform | Contents |
| :--- | :--- | :--- |
| **`rokka-v1.0.6-linux-x64.zip`** | Linux `x86_64` | Coordinator, Gateway, `install-rokka.sh`, settings & docs |
| **`rokka-v1.0.6-win-x64.zip`** | Windows Server `x64` | Coordinator, Gateway, `install-rokka.ps1`, settings & docs |
| **`rokka-coordinator-v1.0.6-linux-x64.zip`** | Linux `x86_64` | Standalone Coordinator bundle |
| **`rokka-coordinator-v1.0.6-win-x64.zip`** | Windows Server `x64` | Standalone Coordinator bundle |
| **`rokka-gateway-v1.0.6-linux-x64.zip`** | Linux `x86_64` | Standalone Gateway bundle |
| **`rokka-gateway-v1.0.6-win-x64.zip`** | Windows Server `x64` | Standalone Gateway bundle |
| **`aarkam/aarkam.rokka:v1.0.6`** | Docker (`linux/amd64`) | Unified & split-profile container image |

> Full SHA-256 checksums are published in [`SHA256SUMS.txt`](./SHA256SUMS.txt).
