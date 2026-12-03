#!/usr/bin/env bash
# ==============================================================================
# Aarkam Rokka Sovereign Storage Engine (v1.0.5-GA) — Linux Production Installer
# ==============================================================================
# Target OS:   Ubuntu 22.04 / 24.04 LTS, Debian 12+, RHEL / Rocky / AlmaLinux 9+
# Services:    Aarkam.Rokka (systemd unit Aarkam.Rokka.service — Coordinator)
#              Aarkam.Rokka.Gateway (systemd unit Aarkam.Rokka.Gateway.service — Gateway)
# Runtime:     Self-Contained Single-File .NET 10.0 Native Binaries
# Security:    Pure deployment script — zero cryptographic/key/PKI generation in shell.
#              All keys, certificates, and hardware fingerprints are managed exclusively
#              by compiled Aarkam binaries and your enterprise secret/PKI provider.
# ==============================================================================

set -Eeuo pipefail

ROKKA_RELEASE_VERSION="1.0.5"
REQUIRED_ABODI_MIN_VERSION="1.0.5"
REQUIRED_KDOUJA_SAT_VERSION="1.0.7"
REQUIRED_KDOUJA_SDK_VERSION="1.0.7"
REQUIRED_KDOUJA_PRIM_VERSION="1.0.7"
REQUIRED_AHMODI_VERSION="1.0.1"
REQUIRED_AM_CLI_MIN_VERSION="1.0.5"

# ------------------------------------------------------------------------------
# Standardized Aarkam V2 Service Names & Default Paths
# ------------------------------------------------------------------------------
COORDINATOR_SERVICE_NAME="Aarkam.Rokka"
GATEWAY_SERVICE_NAME="Aarkam.Rokka.Gateway"
LEGACY_COORDINATOR_SERVICE="rokka-coordinator"
LEGACY_GATEWAY_SERVICE="rokka-gateway"

INSTALL_DIR="/opt/aarkam/rokka"
CONFIG_DIR="/etc/rokka"
DATA_DIR="/var/lib/rokka"
META_DIR="/var/lib/rokka/metadata"
CATALOG_DIR="/var/lib/rokka/catalog"
SECURITY_DIR="/var/lib/rokka/security"
LOG_DIR="/var/log/rokka"
SERVICE_USER="rokka"
SERVICE_GROUP="rokka"

HOST_SHORT="$(hostname -s 2>/dev/null || hostname)"
CLUSTER_CODE=""
CLUSTER_CODE_SOURCE=""
ROLE="All"
DEFAULT_STORAGE_POLICY="4+2"
TRUST_DOMAIN="aarkam.cluster"

COORDINATOR_PORT=7774
COORDINATOR_HTTPS_PORT=57774
COORDINATOR_HTTPS_PORT_EXPLICIT="false"
GATEWAY_PORT=7772
GATEWAY_HTTPS_PORT=57772
GATEWAY_HTTPS_PORT_EXPLICIT="false"

ROKKA_URL=""
ROKKA_URL_EXPLICIT="false"
GATEWAY_URL=""
GATEWAY_URL_EXPLICIT="false"

BINARY_SOURCE=""
CA_PFX_SOURCE=""
TLS_PFX_SOURCE=""
S3_ACCESS_KEY_ID="rokka_admin"
RESET_METADATA="false"
RUN_AS_ROOT="false"
SKIP_SYSCTL="false"
SKIP_FIREWALL="false"
SKIP_START="false"
OFFLINE_MODE="false"
CHECK_ONLY="false"

AARKAMCP_LOGIN_URL="https://aarkam.io/Administration/Auth/Login"
AARKAMCP_SUBSCRIPTION_URL="https://aarkam.io/Administration/CurrentSubscription"

# ------------------------------------------------------------------------------
# Output Formatting Helpers
# ------------------------------------------------------------------------------
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

log_info()  { echo -e "${BLUE}[INFO]${NC}  $*"; }
log_ok()    { echo -e "${GREEN}[OK]${NC}    $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*" >&2; }

# ------------------------------------------------------------------------------
# Helper: Generate Default 15-Char Display ClusterCode (XXXX-XXXX-XXXXX)
# Non-secret identifier only (no cryptographic functions in shell).
# ------------------------------------------------------------------------------
generate_random_code_part() {
    local len="$1"
    local chars="0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    local part=""
    local i idx
    while true; do
        part=""
        for ((i = 0; i < len; i++)); do
            idx=$(( RANDOM % 36 ))
            part="${part}${chars:idx:1}"
        done
        if [[ "${#part}" -eq "${len}" && "${part}" =~ [0-9] && "${part}" =~ [A-Z] ]]; then
            echo "${part}"
            return 0
        fi
    done
}

generate_random_cluster_code() {
    local p1 p2 p3
    p1="$(generate_random_code_part 4)"
    p2="$(generate_random_code_part 4)"
    p3="$(generate_random_code_part 5)"
    echo "${p1}-${p2}-${p3}"
}

extract_cluster_code_from_file() {
    local file="$1"
    if [[ ! -f "${file}" ]]; then
        return 1
    fi
    local val
    val="$(grep -oE '"ClusterCode"[[:space:]]*:[[:space:]]*"[^"]+"' "${file}" 2>/dev/null | head -n 1 | sed -E 's/.*"ClusterCode"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/' || true)"
    val="$(echo "${val}" | tr -d '[:space:]')"
    if [[ -n "${val}" && "${val^^}" != "YOUR_CLUSTER_CODE" && "${val^^}" != "CLUSTER-PLACEHOLDER" && "${val}" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{2,63}$ ]]; then
        echo "${val}"
        return 0
    fi
    return 1
}

# ------------------------------------------------------------------------------
# Helper: Query Compiled Rokka Coordinator Binary for Canonical Cluster Fingerprint
# All cryptographic fingerprinting stays strictly inside compiled Aarkam binaries.
# ------------------------------------------------------------------------------
ROKKA_COORDINATOR_FOOTPRINT=""
ROKKA_HARDWARE_SUMMARY=""

resolve_rokka_binary_fingerprint() {
    local candidate fp
    for candidate in \
        "${BIN_DIR:-}/rokka-coordinator" \
        "${INSTALL_DIR:-}/bin/rokka-coordinator" \
        "${INSTALL_DIR:-}/rokka-coordinator" \
        "${SCRIPT_DIR:-}/rokka-coordinator" \
        "${SCRIPT_DIR:-}/linux/rokka-coordinator" \
        "${BINARY_SOURCE_DIR:-}/rokka-coordinator"; do
        if [[ -n "${candidate}" && -x "${candidate}" ]]; then
            fp="$("${candidate}" --fingerprint 2>/dev/null | head -n1 | tr -d '\r\n' || true)"
            if [[ "${fp}" == ARK-* ]]; then
                printf "%s" "${fp}"
                return 0
            fi
        fi
    done
    return 1
}

compute_rokka_coordinator_footprint() {
    local total_ram_mb="${1:-0}"
    local disk_count="${2:-1}"

    local host_raw
    host_raw="$(hostname 2>/dev/null || echo "${HOST_SHORT}")"
    local cores
    cores="$(nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null || echo 1)"
    local os_arch="X64"
    case "$(uname -m 2>/dev/null || echo x86_64)" in
        aarch64|arm64) os_arch="Arm64" ;;
        i386|i686)     os_arch="X86" ;;
        armv7*)        os_arch="Arm" ;;
        *)             os_arch="X64" ;;
    esac

    local ark_fp
    ark_fp="$(resolve_rokka_binary_fingerprint || true)"
    if [[ -z "${ark_fp}" ]]; then
        ark_fp="(Available after binary install — run: ${BIN_DIR:-/opt/rokka/bin}/rokka-coordinator --fingerprint)"
    fi
    ROKKA_COORDINATOR_FOOTPRINT="${ark_fp}"

    local phys_cores=""
    if command -v lscpu >/dev/null 2>&1; then
        local cps sockets
        cps="$(lscpu 2>/dev/null | awk -F: '/Core\(s\) per socket/ {gsub(/[^0-9]/,"",$2); print $2; exit}' || true)"
        sockets="$(lscpu 2>/dev/null | awk -F: '/Socket\(s\)/ {gsub(/[^0-9]/,"",$2); print $2; exit}' || true)"
        if [[ -n "${cps}" && -n "${sockets}" && "${cps}" -gt 0 && "${sockets}" -gt 0 ]]; then
            phys_cores="$((cps * sockets))"
        fi
    fi
    local cpu_summary
    if [[ -n "${phys_cores}" && "${phys_cores}" -gt 0 ]]; then
        cpu_summary="${phys_cores} Core(s) / ${cores} Thread(s) (${os_arch})"
    else
        cpu_summary="${cores} Logical CPU(s) (${os_arch})"
    fi
    local ram_gb
    ram_gb="$(awk -v mb="${total_ram_mb}" 'BEGIN { printf "%.1f", mb / 1024 }')"
    ROKKA_HARDWARE_SUMMARY="Host: ${host_raw} | ${cpu_summary} | ${ram_gb} GB RAM | ${disk_count} Physical Disk(s)"
}

usage() {
    cat <<EOF
Usage: sudo ./install-rokka.sh [OPTIONS]

Automated production installer for the Aarkam Rokka Sovereign Storage Engine (v${ROKKA_RELEASE_VERSION}-GA).
Registers systemd services following the Aarkam V2 service naming structure:
  • ${COORDINATOR_SERVICE_NAME}         (rokka-coordinator — Control Plane, Raft Quorum & Node CA)
  • ${GATEWAY_SERVICE_NAME} (rokka-gateway     — Sovereign Storage Gateway & Ahmodi Cauchy EC)

Options:
  --cluster-code <id>            Unique cluster identifier (if omitted: checks config or generates XXXX-XXXX-XXXXX)
  --rokka-url <url>              Rokka Coordinator endpoint (default: https://rokka-coordinator.aarkam:57774)
  --gateway-url <url>            Rokka Gateway endpoint (default: https://rokka-gateway.aarkam:57772)
  --trust-domain <domain>        Zero-Trust SPIFFE trust domain (default: ${TRUST_DOMAIN})
  --role <all|coordinator|gateway> Deployment role on this server (default: All)
  --coordinator-port <port>      Coordinator HTTP/2 gRPC & health port (default: ${COORDINATOR_PORT})
  --coordinator-https-port <pt>  Coordinator HTTPS / mTLS control plane port (default: ${COORDINATOR_HTTPS_PORT})
  --gateway-port <port>          Gateway HTTP port (default: ${GATEWAY_PORT})
  --gateway-https-port <port>    Gateway HTTPS port (default: ${GATEWAY_HTTPS_PORT})
  --storage-policy <policy>      Default Cauchy Reed-Solomon profile: 4+2 (default), 8+3, 8+4, or 16+4
  --install-dir <path>           Target installation directory (default: ${INSTALL_DIR})
  --data-dir <path>              Target data & metadata directory (default: ${DATA_DIR})
  --source, --source-path <path> Path to pre-published Rokka binaries or release .zip archive
  --ca-pfx <path>                Path to pre-provisioned Cluster Root CA bundle (ca.pfx) to copy into security dir
  --tls-pfx <path>               Path to pre-provisioned Server TLS bundle (rokka-server-tls.pfx) to copy into security dir
  --s3-access-key <id>           Root S3 Access Key ID (default: ${S3_ACCESS_KEY_ID})
  --reset-metadata               Clear existing Coordinator metadata and Gateway catalog before starting
  --run-as-root                  Run systemd services as root instead of dedicated '${SERVICE_USER}' account
  --skip-sysctl                  Skip Linux kernel and network sysctl tuning
  --skip-firewall                Skip UFW / firewalld port configuration
  --skip-hosts-entry             Skip adding local /etc/hosts entries for unresolved .aarkam hostnames
  --skip-start                   Configure and enable systemd units without starting them immediately
  --start-services               Start Aarkam.Rokka and Aarkam.Rokka.Gateway immediately (default)
  --offline                      Air-gapped mode: skip apt/dnf package manager calls if tools exist
  --check-only                   Run pre-flight system requirements & Rokka Coordinator Footprint checks only
  -h, --help                     Display this help message
EOF
    exit 0
}

# ------------------------------------------------------------------------------
# Parse Command-Line Arguments
# ------------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        --cluster-code)           CLUSTER_CODE="$2"; shift 2 ;;
        --rokka-url)              ROKKA_URL="$2"; ROKKA_URL_EXPLICIT="true"; shift 2 ;;
        --gateway-url)            GATEWAY_URL="$2"; GATEWAY_URL_EXPLICIT="true"; shift 2 ;;
        --trust-domain)           TRUST_DOMAIN="$2"; shift 2 ;;
        --role)                   ROLE="$2"; shift 2 ;;
        --coordinator-port)       COORDINATOR_PORT="$2"; shift 2 ;;
        --coordinator-https-port) COORDINATOR_HTTPS_PORT="$2"; COORDINATOR_HTTPS_PORT_EXPLICIT="true"; shift 2 ;;
        --gateway-port)           GATEWAY_PORT="$2"; shift 2 ;;
        --gateway-https-port)     GATEWAY_HTTPS_PORT="$2"; GATEWAY_HTTPS_PORT_EXPLICIT="true"; shift 2 ;;
        --storage-policy)         DEFAULT_STORAGE_POLICY="$2"; shift 2 ;;
        --install-dir)            INSTALL_DIR="$2"; shift 2 ;;
        --data-dir)               DATA_DIR="$2"; shift 2 ;;
        --source|--source-path)   BINARY_SOURCE="$2"; shift 2 ;;
        --ca-pfx)                 CA_PFX_SOURCE="$2"; shift 2 ;;
        --tls-pfx)                TLS_PFX_SOURCE="$2"; shift 2 ;;
        --s3-access-key)          S3_ACCESS_KEY_ID="$2"; shift 2 ;;
        --reset-metadata)         RESET_METADATA="true"; shift ;;
        --run-as-root)            RUN_AS_ROOT="true"; shift ;;
        --skip-sysctl)            SKIP_SYSCTL="true"; shift ;;
        --skip-firewall)          SKIP_FIREWALL="true"; shift ;;
        --skip-hosts-entry)       SKIP_HOSTS_ENTRY="true"; shift ;;
        --skip-start)             SKIP_START="true"; shift ;;
        --start-services|--start-service) SKIP_START="false"; shift ;;
        --offline)                OFFLINE_MODE="true"; shift ;;
        --check-only)             CHECK_ONLY="true"; shift ;;
        -h|--help)                usage ;;
        *)                        log_error "Unknown option: $1"; usage ;;
    esac
done

echo -e "${BLUE}==============================================================================${NC}"
echo -e "${CYAN} Aarkam Rokka Sovereign Storage Engine — Linux Server Installer               ${NC}"
echo -e "${BLUE} Release Version: v${ROKKA_RELEASE_VERSION}-GA (V-${ROKKA_RELEASE_VERSION}) | Services: ${COORDINATOR_SERVICE_NAME} & ${GATEWAY_SERVICE_NAME} ${NC}"
echo -e "${BLUE}==============================================================================${NC}"

# Normalize Role
case "${ROLE,,}" in
    all|both|cluster) ROLE="All" ;;
    coordinator)      ROLE="Coordinator" ;;
    gateway)          ROLE="Gateway" ;;
    *)
        log_error "Invalid --role '${ROLE}'. Expected 'All', 'Coordinator', or 'Gateway'."
        exit 1
        ;;
esac

# Resolve Default Rokka Coordinator URL: https://rokka-coordinator.aarkam:57774 if user did not specify one
if [[ -z "${ROKKA_URL}" ]]; then
    if [[ "${COORDINATOR_HTTPS_PORT}" == "443" ]]; then
        ROKKA_URL="https://rokka-coordinator.aarkam"
    else
        ROKKA_URL="https://rokka-coordinator.aarkam:${COORDINATOR_HTTPS_PORT}"
    fi
else
    ROKKA_URL="${ROKKA_URL%/}"
    if [[ "${ROKKA_URL}" != http://* && "${ROKKA_URL}" != https://* ]]; then
        ROKKA_URL="https://${ROKKA_URL}"
    fi
    if [[ "${COORDINATOR_HTTPS_PORT_EXPLICIT}" == "false" ]]; then
        extracted_port="$(echo "${ROKKA_URL}" | sed -nE 's|^https?://[^/:]+:([0-9]+).*|\1|p')"
        if [[ -n "${extracted_port}" ]]; then
            COORDINATOR_HTTPS_PORT="${extracted_port}"
        fi
    fi
fi

# Resolve Default Rokka Gateway URL: https://rokka-gateway.aarkam:57772 if user did not specify one
if [[ -z "${GATEWAY_URL}" ]]; then
    if [[ "${GATEWAY_HTTPS_PORT}" == "443" ]]; then
        GATEWAY_URL="https://rokka-gateway.aarkam"
    else
        GATEWAY_URL="https://rokka-gateway.aarkam:${GATEWAY_HTTPS_PORT}"
    fi
else
    GATEWAY_URL="${GATEWAY_URL%/}"
    if [[ "${GATEWAY_URL}" != http://* && "${GATEWAY_URL}" != https://* ]]; then
        GATEWAY_URL="https://${GATEWAY_URL}"
    fi
    if [[ "${GATEWAY_HTTPS_PORT_EXPLICIT}" == "false" ]]; then
        extracted_gw_port="$(echo "${GATEWAY_URL}" | sed -nE 's|^https?://[^/:]+:([0-9]+).*|\1|p')"
        if [[ -n "${extracted_gw_port}" ]]; then
            GATEWAY_HTTPS_PORT="${extracted_gw_port}"
        fi
    fi
fi

COORD_HOST="$(echo "${ROKKA_URL}" | sed -E 's|^https?://([^/:]+).*|\1|')"
GW_HOST="$(echo "${GATEWAY_URL}" | sed -E 's|^https?://([^/:]+).*|\1|')"

BIN_DIR="${INSTALL_DIR}/bin"
META_DIR="${DATA_DIR}/metadata"
CATALOG_DIR="${DATA_DIR}/catalog"
SECURITY_DIR="${DATA_DIR}/security"

# ------------------------------------------------------------------------------
# Step 0: Locate Release Payload & Resolve ClusterCode
# ------------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMP_ZIP_DIR=""
RESOLVED_COORD=""
RESOLVED_GW=""

cleanup_temp() {
    if [[ -n "${TEMP_ZIP_DIR}" && -d "${TEMP_ZIP_DIR}" ]]; then
        rm -rf "${TEMP_ZIP_DIR}"
    fi
}
trap cleanup_temp EXIT

CANDIDATE_SOURCES=(
    "${BINARY_SOURCE}"
    "$(pwd)"
    "${SCRIPT_DIR}"
    "${SCRIPT_DIR}/linux"
    "${SCRIPT_DIR}/V-${ROKKA_RELEASE_VERSION}/linux"
    "${SCRIPT_DIR}/V-${ROKKA_RELEASE_VERSION}/rokka-v${ROKKA_RELEASE_VERSION}-linux-x64.zip"
    "${SCRIPT_DIR}/rokka-v${ROKKA_RELEASE_VERSION}-linux-x64.zip"
    "${SCRIPT_DIR}/../dist/bundles/rokka-v${ROKKA_RELEASE_VERSION}-linux-x64.zip"
    "${SCRIPT_DIR}/../dist/staging/linux-x64"
    "${SCRIPT_DIR}/../dist/linux-x64"
    "${SCRIPT_DIR}/.."
)

for cand in "${CANDIDATE_SOURCES[@]}"; do
    if [[ -z "${cand}" || ! -e "${cand}" ]]; then continue; fi

    if [[ -f "${cand}" && "${cand}" == *.zip ]]; then
        if [[ "${CHECK_ONLY}" == "false" ]]; then
            log_info "Extracting release bundle '${cand}'..."
            TEMP_ZIP_DIR="$(mktemp -d /tmp/rokka_inst_XXXXXX)"
            unzip -q "${cand}" -d "${TEMP_ZIP_DIR}"
            cand="${TEMP_ZIP_DIR}"
        else
            log_ok "Located release archive: ${cand}"
            break
        fi
    fi

    if [[ -d "${cand}" ]]; then
        c_cand=""
        g_cand=""
        if [[ -f "${cand}/rokka-coordinator" ]]; then c_cand="${cand}/rokka-coordinator"; elif [[ -f "${cand}/Rokka.Coordinator" ]]; then c_cand="${cand}/Rokka.Coordinator"; fi
        if [[ -f "${cand}/rokka-gateway" ]]; then g_cand="${cand}/rokka-gateway"; elif [[ -f "${cand}/Rokka.Gateway" ]]; then g_cand="${cand}/Rokka.Gateway"; fi

        if [[ -n "${c_cand}" || -n "${g_cand}" ]]; then
            [[ -n "${c_cand}" ]] && RESOLVED_COORD="$(cd "$(dirname "${c_cand}")" && pwd)/$(basename "${c_cand}")"
            [[ -n "${g_cand}" ]] && RESOLVED_GW="$(cd "$(dirname "${g_cand}")" && pwd)/$(basename "${g_cand}")"
            break
        fi
    fi
done

[[ -n "${RESOLVED_COORD}" ]] && log_ok "Located Rokka Coordinator native binary: ${RESOLVED_COORD}"
[[ -n "${RESOLVED_GW}" ]]    && log_ok "Located Rokka Gateway native binary:     ${RESOLVED_GW}"

if [[ -n "${CLUSTER_CODE}" ]]; then
    CLUSTER_CODE_SOURCE="CLI Parameter (--cluster-code)"
else
    SETTINGS_CANDIDATES=(
        "$(pwd)/coordinator.settings.json"
        "${SCRIPT_DIR}/coordinator.settings.json"
        "${SCRIPT_DIR}/linux/coordinator.settings.json"
        "${CONFIG_DIR}/coordinator.settings.json"
        "${BIN_DIR}/coordinator.settings.json"
    )
    for cfg in "${SETTINGS_CANDIDATES[@]}"; do
        if found_code="$(extract_cluster_code_from_file "${cfg}")"; then
            CLUSTER_CODE="${found_code}"
            CLUSTER_CODE_SOURCE="Loaded from ${cfg}"
            log_ok "Resolved existing ClusterCode '${CLUSTER_CODE}' from '${cfg}'."
            break
        fi
    done

    if [[ -z "${CLUSTER_CODE}" ]]; then
        CLUSTER_CODE="$(generate_random_cluster_code)"
        CLUSTER_CODE_SOURCE="Auto-Generated (XXXX-XXXX-XXXXX, 15 chars)"
        log_info "Generated ClusterCode: ${CLUSTER_CODE} (15 chars [4-4-5])"
    fi
fi

log_info "Validating Aarkam V2 Ecosystem Version Compatibility Matrix:"
echo "  • Aarkam Rokka Coordinator   : v${ROKKA_RELEASE_VERSION}-GA (V-${ROKKA_RELEASE_VERSION}) | Service: ${COORDINATOR_SERVICE_NAME} (:57774 / :7774)"
echo "  • Aarkam Rokka Gateway       : v${ROKKA_RELEASE_VERSION}-GA (V-${ROKKA_RELEASE_VERSION}) | Service: ${GATEWAY_SERVICE_NAME} (:57772 / :7772)"
echo "  • Aarkam Abodi Node Agent    : >= v${REQUIRED_ABODI_MIN_VERSION} (Service: Aarkam.Abodi, mTLS :57775 / :57776)"
echo "  • Aarkam Kdouja SAT Engine   : v${REQUIRED_KDOUJA_SAT_VERSION} (SDK v${REQUIRED_KDOUJA_SDK_VERSION}, Primitives v${REQUIRED_KDOUJA_PRIM_VERSION})"
echo "  • Aarkam Ahmodi Cauchy EC    : v${REQUIRED_AHMODI_VERSION} (Default Profile: ${DEFAULT_STORAGE_POLICY})"
echo "  • Aarkam AM Fleet CLI        : >= v${REQUIRED_AM_CLI_MIN_VERSION}"
echo "  • Zero-Trust SPIFFE Domain   : spiffe://${TRUST_DOMAIN}"

# ------------------------------------------------------------------------------
# Step 1: Root, Architecture, OS, Memory & Rokka Coordinator Footprint Checks
# ------------------------------------------------------------------------------
if [[ "${EUID}" -ne 0 ]]; then
    if [[ "${CHECK_ONLY}" == "true" ]]; then
        log_warn "Running in --check-only mode as non-root user (EUID=${EUID}). Production install requires sudo/root."
    else
        log_error "This installer must be executed with root privileges (use sudo)."
        exit 1
    fi
else
    log_ok "Root privilege check passed."
fi

ARCH="$(uname -m)"
if [[ "${ARCH}" != "x86_64" && "${ARCH}" != "amd64" ]]; then
    log_error "Unsupported CPU architecture '${ARCH}'. Rokka v${ROKKA_RELEASE_VERSION} requires 64-bit x86_64 (amd64)."
    exit 1
fi
log_ok "CPU architecture check passed (${ARCH})."

OS_ID="linux"
PRETTY_NAME="Linux"
if [[ -f /etc/os-release ]]; then
    # shellcheck source=/dev/null
    source /etc/os-release
    OS_ID="${ID:-linux}"
fi
KERNEL_REL="$(uname -r)"
log_info "Detected OS: ${PRETTY_NAME} | Kernel: ${KERNEL_REL} | Arch: ${ARCH}"

TOTAL_MEM_KB="$(awk '/MemTotal/ {print $2}' /proc/meminfo 2>/dev/null || echo 8388608)"
TOTAL_MEM_MB="$((TOTAL_MEM_KB / 1024))"
if (( TOTAL_MEM_MB < 3800 )); then
    log_warn "Host has ${TOTAL_MEM_MB} MB RAM. Minimum recommended for Rokka Coordinator + Gateway is 4,096 MB (16,384 MB+ for production)."
else
    log_ok "Memory check passed: ${TOTAL_MEM_MB} MB RAM available."
fi

DISK_COUNT="$(lsblk -dn -o TYPE 2>/dev/null | grep -c '^disk$' || echo 1)"
compute_rokka_coordinator_footprint "${TOTAL_MEM_MB}" "${DISK_COUNT}"
log_ok "Computed Rokka Coordinator Footprint: ${ROKKA_COORDINATOR_FOOTPRINT}"
log_info "Hardware Resource Footprint:          ${ROKKA_HARDWARE_SUMMARY}"

if command -v timedatectl >/dev/null 2>&1; then
    if timedatectl status 2>/dev/null | grep -qi "System clock synchronized: yes"; then
        log_ok "System clock is NTP synchronized (Raft quorum & mTLS clock-skew compliant)."
    else
        log_warn "System clock NTP synchronization not confirmed by timedatectl. Ensure chronyd or systemd-timesyncd is active."
    fi
fi

DATA_CHECK_PATH="${DATA_DIR}"
while [[ ! -d "${DATA_CHECK_PATH}" && "${DATA_CHECK_PATH}" != "/" ]]; do
    DATA_CHECK_PATH="$(dirname "${DATA_CHECK_PATH}")"
done
FREE_KB="$(df -Pk "${DATA_CHECK_PATH}" 2>/dev/null | awk 'NR==2 {print $4}' || echo 0)"
FREE_GB="$((FREE_KB / 1024 / 1024))"
if (( FREE_KB < 5242880 )); then
    log_warn "Metadata filesystem (${DATA_CHECK_PATH}) has ~${FREE_GB} GB free. At least 10 GB free space is recommended."
else
    log_ok "Metadata filesystem (${DATA_CHECK_PATH}) free space check passed (${FREE_GB} GB available)."
fi

if [[ "${CHECK_ONLY}" == "true" ]]; then
    echo ""
    echo -e "${GREEN}==============================================================================${NC}"
    echo -e "${GREEN} Aarkam Rokka (v${ROKKA_RELEASE_VERSION}-GA) Pre-Flight Check Complete (Linux x86_64)${NC}"
    echo -e "${GREEN}==============================================================================${NC}"
    echo "  Coordinator Service:          ${COORDINATOR_SERVICE_NAME}"
    echo "  Gateway Service:              ${GATEWAY_SERVICE_NAME}"
    echo "  Deployment Role:              ${ROLE} (Default Storage Policy: ${DEFAULT_STORAGE_POLICY})"
    echo "  Cluster Code:                 ${CLUSTER_CODE} (${CLUSTER_CODE_SOURCE})"
    echo "  Rokka Coordinator:            ${ROKKA_URL} (HTTPS/mTLS :${COORDINATOR_HTTPS_PORT} | gRPC :${COORDINATOR_PORT})"
    echo "  Rokka Gateway:                ${GATEWAY_URL} (HTTPS :${GATEWAY_HTTPS_PORT} | HTTP :${GATEWAY_PORT})"
    echo "  SPIFFE Trust Domain:          spiffe://${TRUST_DOMAIN}"
    echo "  Install Directory:            ${INSTALL_DIR}"
    echo "  Data & Metadata Directory:    ${DATA_DIR}"
    echo -e "${CYAN}------------------------------------------------------------------------------${NC}"
    echo -e "${YELLOW} ROKKA CLUSTER ACTIVATION & SOVEREIGN GENESIS CEREMONY INFORMATION${NC}"
    echo -e "${CYAN}------------------------------------------------------------------------------${NC}"
    echo "  AarkamCP (Customer Portal) Url: ${AARKAMCP_LOGIN_URL}"
    echo "  AarkamCP Subscription Portal:   ${AARKAMCP_SUBSCRIPTION_URL}"
    echo -e "  Rokka Coordinator Footprint:    ${GREEN}${ROKKA_COORDINATOR_FOOTPRINT}${NC}"
    echo "  Cluster Code (For Binding):     ${CLUSTER_CODE}"
    echo "  Hardware Footprint:             ${ROKKA_HARDWARE_SUMMARY}"
    echo -e "${GREEN}==============================================================================${NC}"
    exit 0
fi

# ------------------------------------------------------------------------------
# Step 2: Ensure System Prerequisites (openssl, curl, unzip, libicu, libssl3)
# ------------------------------------------------------------------------------
if [[ "${OFFLINE_MODE}" == "false" ]]; then
    case "${OS_ID}" in
        ubuntu|debian)
            export DEBIAN_FRONTEND=noninteractive
            apt-get update -qq 2>/dev/null || true
            apt-get install -y -qq curl ca-certificates openssl unzip libsqlite3-0 libicu-dev libssl3 iproute2 2>/dev/null || true
            ;;
        rhel|rocky|almalinux|centos|fedora)
            dnf install -y -q curl ca-certificates openssl unzip sqlite-libs libicu openssl-libs iproute 2>/dev/null || true
            ;;
    esac
fi

# ------------------------------------------------------------------------------
# Step 3: Check Operator-Provisioned Environment File (Zero Secret Generation)
# ------------------------------------------------------------------------------
ENV_SECRET_FILE="${CONFIG_DIR}/rokka.env"
if [[ -f "${ENV_SECRET_FILE}" ]]; then
    log_ok "Preserving existing environment file at '${ENV_SECRET_FILE}'."
else
    log_info "No existing environment file found at '${ENV_SECRET_FILE}'; a non-secret template will be created."
fi

# ------------------------------------------------------------------------------
# Step 4: Create Dedicated Service Account & Isolated Directory Hierarchy
# ------------------------------------------------------------------------------
log_info "Provisioning service account and isolated filesystem layout..."

if ! getent group "${SERVICE_GROUP}" >/dev/null 2>&1; then
    groupadd --system "${SERVICE_GROUP}"
fi

if ! id -u "${SERVICE_USER}" >/dev/null 2>&1; then
    useradd --system \
        --gid "${SERVICE_GROUP}" \
        --home-dir "${DATA_DIR}" \
        --no-create-home \
        --shell /usr/sbin/nologin \
        --comment "Aarkam Rokka Sovereign Storage Engine" \
        "${SERVICE_USER}"
    log_ok "Created system user '${SERVICE_USER}'."
fi

mkdir -p "${INSTALL_DIR}" "${BIN_DIR}" "${CONFIG_DIR}" "${DATA_DIR}" "${META_DIR}" "${CATALOG_DIR}" "${SECURITY_DIR}" "${LOG_DIR}"
chmod 0755 "${INSTALL_DIR}" "${BIN_DIR}"
chmod 0750 "${CONFIG_DIR}" "${DATA_DIR}" "${META_DIR}" "${CATALOG_DIR}" "${LOG_DIR}"
chmod 0700 "${SECURITY_DIR}"

# ------------------------------------------------------------------------------
# Step 5: Stage Pre-Provisioned PKI Bundles (Never Generated by Installer)
# ------------------------------------------------------------------------------
CA_PFX_PATH="${SECURITY_DIR}/ca.pfx"
META_CA_PFX_PATH="${META_DIR}/ca.pfx"
SERVER_PFX_PATH="${SECURITY_DIR}/rokka-server-tls.pfx"

if [[ -n "${CA_PFX_SOURCE}" ]]; then
    if [[ ! -f "${CA_PFX_SOURCE}" ]]; then
        log_error "Specified --ca-pfx file '${CA_PFX_SOURCE}' does not exist."
        exit 1
    fi
    cp -f "${CA_PFX_SOURCE}" "${CA_PFX_PATH}"
    chmod 0600 "${CA_PFX_PATH}"
    log_ok "Staged pre-provisioned Cluster Root CA bundle to '${CA_PFX_PATH}'."
fi

if [[ -f "${CA_PFX_PATH}" ]]; then
    cp -f "${CA_PFX_PATH}" "${META_CA_PFX_PATH}"
    chmod 0600 "${META_CA_PFX_PATH}"
    log_ok "Detected pre-provisioned Cluster Root CA bundle at '${CA_PFX_PATH}'."
else
    log_warn "Cluster Root CA bundle ('${CA_PFX_PATH}') is not yet staged. Place your pre-provisioned PKI bundle before starting Aarkam.Rokka."
fi

if [[ -n "${TLS_PFX_SOURCE}" ]]; then
    if [[ ! -f "${TLS_PFX_SOURCE}" ]]; then
        log_error "Specified --tls-pfx file '${TLS_PFX_SOURCE}' does not exist."
        exit 1
    fi
    cp -f "${TLS_PFX_SOURCE}" "${SERVER_PFX_PATH}"
    chmod 0600 "${SERVER_PFX_PATH}"
    log_ok "Staged pre-provisioned Server TLS bundle to '${SERVER_PFX_PATH}'."
elif [[ -f "${SERVER_PFX_PATH}" ]]; then
    log_ok "Detected pre-provisioned Server TLS bundle at '${SERVER_PFX_PATH}'."
else
    log_warn "Server TLS bundle ('${SERVER_PFX_PATH}') is not yet staged. Place your pre-provisioned TLS certificate before starting HTTPS endpoints."
fi

# ------------------------------------------------------------------------------
# Step 6: Stop Active Services/Processes & Deploy Rokka Binaries
# ------------------------------------------------------------------------------
for unit in "${GATEWAY_SERVICE_NAME}" "${COORDINATOR_SERVICE_NAME}" "${LEGACY_GATEWAY_SERVICE}" "${LEGACY_COORDINATOR_SERVICE}"; do
    if systemctl is-active --quiet "${unit}.service" 2>/dev/null; then
        log_info "Stopping running ${unit}.service..."
        systemctl stop "${unit}.service" || true
    fi
done

for legacy_unit in "${LEGACY_GATEWAY_SERVICE}" "${LEGACY_COORDINATOR_SERVICE}"; do
    if [[ -f "/etc/systemd/system/${legacy_unit}.service" && ! -L "/etc/systemd/system/${legacy_unit}.service" ]]; then
        log_info "Removing legacy systemd unit file /etc/systemd/system/${legacy_unit}.service..."
        systemctl disable "${legacy_unit}.service" 2>/dev/null || true
        rm -f "/etc/systemd/system/${legacy_unit}.service"
    fi
done

for proc in "rokka-coordinator" "rokka-gateway" "Rokka.Coordinator" "Rokka.Gateway"; do
    if pgrep -x "${proc}" >/dev/null 2>&1; then
        log_info "Force-terminating lingering ${proc} process(es)..."
        pkill -9 -x "${proc}" 2>/dev/null || true
        sleep 1
    fi
done

if [[ "${RESET_METADATA}" == "true" ]]; then
    log_warn "Resetting existing Coordinator metadata and Gateway catalog directories (--reset-metadata)..."
    rm -rf "${META_DIR}" "${CATALOG_DIR}"
    mkdir -p "${META_DIR}" "${CATALOG_DIR}"
    chmod 0750 "${META_DIR}" "${CATALOG_DIR}"
    if [[ -f "${CA_PFX_PATH}" ]]; then
        cp -f "${CA_PFX_PATH}" "${META_CA_PFX_PATH}"
        chmod 0600 "${META_CA_PFX_PATH}"
    fi
    log_ok "Coordinator metadata and Gateway catalog directories reset cleanly."
fi

DEPLOY_COORD="false"
DEPLOY_GW="false"
[[ "${ROLE}" == "All" || "${ROLE}" == "Coordinator" ]] && DEPLOY_COORD="true"
[[ "${ROLE}" == "All" || "${ROLE}" == "Gateway" ]]     && DEPLOY_GW="true"

if [[ "${DEPLOY_COORD}" == "true" ]]; then
    if [[ -n "${RESOLVED_COORD}" && -f "${RESOLVED_COORD}" ]]; then
        if [[ "$(cd "$(dirname "${RESOLVED_COORD}")" && pwd)/$(basename "${RESOLVED_COORD}")" != "${BIN_DIR}/rokka-coordinator" ]]; then
            cp -f "${RESOLVED_COORD}" "${BIN_DIR}/rokka-coordinator"
        fi
        chmod 0755 "${BIN_DIR}/rokka-coordinator"
        ln -sf "${BIN_DIR}/rokka-coordinator" "/usr/local/bin/rokka-coordinator"
        log_ok "Deployed Rokka Coordinator binary to '${BIN_DIR}/rokka-coordinator'."
    elif [[ ! -x "${BIN_DIR}/rokka-coordinator" ]]; then
        log_error "Could not locate rokka-coordinator binary. Specify --source to a valid release directory or zip archive."
        exit 1
    fi
fi

if [[ "${DEPLOY_GW}" == "true" ]]; then
    if [[ -n "${RESOLVED_GW}" && -f "${RESOLVED_GW}" ]]; then
        if [[ "$(cd "$(dirname "${RESOLVED_GW}")" && pwd)/$(basename "${RESOLVED_GW}")" != "${BIN_DIR}/rokka-gateway" ]]; then
            cp -f "${RESOLVED_GW}" "${BIN_DIR}/rokka-gateway"
        fi
        chmod 0755 "${BIN_DIR}/rokka-gateway"
        ln -sf "${BIN_DIR}/rokka-gateway" "/usr/local/bin/rokka-gateway"
        log_ok "Deployed Rokka Gateway binary to '${BIN_DIR}/rokka-gateway'."
    elif [[ ! -x "${BIN_DIR}/rokka-gateway" ]]; then
        log_error "Could not locate rokka-gateway binary. Specify --source to a valid release directory or zip archive."
        exit 1
    fi
fi

# ------------------------------------------------------------------------------
# Step 7: Generate Decoupled Production Configurations & Restricted Environment File
# ------------------------------------------------------------------------------
cat > "${CONFIG_DIR}/coordinator.settings.json" <<EOF
{
  "Logging": {
    "LogLevel": {
      "Default": "Information",
      "Microsoft.AspNetCore": "Warning",
      "Microsoft.Hosting.Lifetime": "Information"
    }
  },
  "AllowedHosts": "*",
  "Cluster": {
    "ClusterCode": "${CLUSTER_CODE}",
    "TrustDomain": "${TRUST_DOMAIN}",
    "PublicEndpoint": "${ROKKA_URL}"
  },
  "Security": {
    "RequireOperatorAuth": true,
    "RequireNodeMtls": false,
    "TrustDomain": "${TRUST_DOMAIN}",
    "ClusterCaCertificatePath": "${CA_PFX_PATH}"
  },
  "Aarkam": {
    "BaseDirectory": "${META_DIR}",
    "UnsafeSkipCertValidation": "true",
    "Storage": {
      "Transport": {
        "Mode": "Auto",
        "SlotSizeBytes": 4194304,
        "SlotCount": 256,
        "Port": 1,
        "GidIndex": 0,
        "EnableHugePages": true,
        "CircuitBreakerFailureThreshold": 3
      }
    }
  },
  "Rokka": {
    "BaseDirectory": "${META_DIR}",
    "DefaultStoragePolicy": "${DEFAULT_STORAGE_POLICY}",
    "Transcoder": {
      "Enabled": true,
      "ScanIntervalSeconds": 60,
      "TargetPolicy": "${DEFAULT_STORAGE_POLICY}",
      "MaxBytesPerSecond": 40000000,
      "ReclaimOriginalReplicas": true
    }
  },
  "PeerCoordinators": [],
  "Health": {
    "HeartbeatTimeoutSeconds": 30,
    "ScanIntervalSeconds": 5,
    "MinAvailableBytesThreshold": 1073741824
  },
  "Kestrel": {
    "Certificates": {
      "Default": {
        "Path": "${SERVER_PFX_PATH}"
      }
    },
    "Endpoints": {
      "gRPC-Http": {
        "Url": "http://0.0.0.0:${COORDINATOR_PORT}",
        "Protocols": "Http2"
      },
      "Https": {
        "Url": "https://0.0.0.0:${COORDINATOR_HTTPS_PORT}",
        "Protocols": "Http1AndHttp2"
      }
    }
  }
}
EOF

GW_COORD_TARGET="http://127.0.0.1:${COORDINATOR_PORT}"
if [[ "${ROLE}" == "Gateway" && "${ROKKA_URL_EXPLICIT}" == "true" ]]; then
    GW_COORD_TARGET="${ROKKA_URL}"
fi

cat > "${CONFIG_DIR}/gateway.settings.json" <<EOF
{
  "Logging": {
    "LogLevel": {
      "Default": "Information",
      "Microsoft.AspNetCore": "Warning",
      "Microsoft.Hosting.Lifetime": "Information"
    }
  },
  "AllowedHosts": "*",
  "Cluster": {
    "ClusterCode": "${CLUSTER_CODE}",
    "TrustDomain": "${TRUST_DOMAIN}",
    "PublicGatewayEndpoint": "${GATEWAY_URL}"
  },
  "Rokka": {
    "CoordinatorAddress": "${GW_COORD_TARGET}",
    "CatalogDirectory": "${CATALOG_DIR}",
    "DefaultStoragePolicy": "${DEFAULT_STORAGE_POLICY}",
    "S3": {
      "AccessKeyId": "${S3_ACCESS_KEY_ID}"
    }
  },
  "Aarkam": {
    "BaseDirectory": "${CATALOG_DIR}",
    "UnsafeSkipCertValidation": "true",
    "Storage": {
      "Transport": {
        "Mode": "Auto",
        "SlotSizeBytes": 4194304,
        "SlotCount": 256,
        "Port": 1,
        "GidIndex": 0,
        "EnableHugePages": true,
        "CircuitBreakerFailureThreshold": 3
      }
    }
  },
  "Kestrel": {
    "Certificates": {
      "Default": {
        "Path": "${SERVER_PFX_PATH}"
      }
    },
    "Endpoints": {
      "Http": {
        "Url": "http://0.0.0.0:${GATEWAY_PORT}",
        "Protocols": "Http1"
      },
      "Https": {
        "Url": "https://0.0.0.0:${GATEWAY_HTTPS_PORT}",
        "Protocols": "Http1AndHttp2"
      }
    }
  }
}
EOF

cp -f "${CONFIG_DIR}/coordinator.settings.json" "${BIN_DIR}/coordinator.settings.json"
cp -f "${CONFIG_DIR}/gateway.settings.json" "${BIN_DIR}/gateway.settings.json"
rm -f "${BIN_DIR}/appsettings.json"

if [[ ! -f "${ENV_SECRET_FILE}" ]]; then
    umask 0077
    cat > "${ENV_SECRET_FILE}" <<EOF
# Aarkam Rokka Service Environment File (Populate operator-managed secrets before starting services)
ASPNETCORE_ENVIRONMENT=Production
DOTNET_PRINT_TELEMETRY_MESSAGE=false
DOTNET_CLI_TELEMETRY_OPTOUT=1
ROKKA_COORDINATOR_URL=${ROKKA_URL}
ROKKA_GATEWAY_URL=${GATEWAY_URL}
ROKKA_ACCESS_KEY_ID=${S3_ACCESS_KEY_ID}
Kestrel__Certificates__Default__Path=${SERVER_PFX_PATH}
ASPNETCORE_Kestrel__Certificates__Default__Path=${SERVER_PFX_PATH}
# Supply the following operator-provisioned values via your enterprise secret manager:
# ROKKA_MASTER_KEY=
# ROKKA_WAL_ENCRYPTION_KEY=
# ROKKA_CLUSTER_CA_PASSWORD=
# ROKKA_CLUSTER_SECRET=
# ROKKA_SECRET_ACCESS_KEY=
# Jwt__Key=
# Kestrel__Certificates__Default__Password=
# ASPNETCORE_Kestrel__Certificates__Default__Password=
EOF
fi

cat > /etc/profile.d/rokka.sh <<EOF
export PATH="${BIN_DIR}:\$PATH"
export ROKKA_COORDINATOR_URL="${ROKKA_URL}"
export ROKKA_GATEWAY_URL="${GATEWAY_URL}"
EOF
chmod 0644 /etc/profile.d/rokka.sh

SVC_USER="${SERVICE_USER}"
SVC_GROUP="${SERVICE_GROUP}"
if [[ "${RUN_AS_ROOT}" == "true" ]]; then
    SVC_USER="root"
    SVC_GROUP="root"
fi

chown -R "${SVC_USER}:${SVC_GROUP}" "${INSTALL_DIR}" "${CONFIG_DIR}" "${DATA_DIR}" "${LOG_DIR}"
chmod 0640 "${CONFIG_DIR}/coordinator.settings.json" "${CONFIG_DIR}/gateway.settings.json" "${BIN_DIR}/coordinator.settings.json" "${BIN_DIR}/gateway.settings.json"
chmod 0600 "${ENV_SECRET_FILE}"
log_ok "Generated decoupled configurations and Zero-Trust environment vault (${ENV_SECRET_FILE})."

# ------------------------------------------------------------------------------
# Step 8: Apply Linux Kernel & High-Throughput Network sysctl Tuning
# ------------------------------------------------------------------------------
if [[ "${SKIP_SYSCTL}" == "false" ]]; then
    log_info "Applying production Linux kernel & storage network sysctl tuning..."
    cat > /etc/sysctl.d/99-aarkam-rokka.conf <<EOF
# Aarkam Rokka Sovereign Storage Engine & Gateway Kernel Tuning
fs.file-max = 2097152
fs.aio-max-nr = 1048576
vm.swappiness = 1
vm.max_map_count = 262144
net.core.somaxconn = 65535
net.core.rmem_max = 16777216
net.core.wmem_max = 16777216
net.ipv4.tcp_max_syn_backlog = 65535
net.ipv4.tcp_tw_reuse = 1
EOF
    sysctl --system >/dev/null 2>&1 || log_warn "Some sysctl parameters could not be applied (containerized environment?)."
    log_ok "Applied sysctl parameters."
fi

# ------------------------------------------------------------------------------
# Step 8.5: Ensure Local /etc/hosts Resolution for Sovereign .aarkam Hostnames
# ------------------------------------------------------------------------------
if [[ "${SKIP_HOSTS_ENTRY:-false}" == "false" ]]; then
    MISSING_HOSTS=()
    for url_item in "${ROKKA_URL}" "${GATEWAY_URL}"; do
        host_item="$(echo "${url_item}" | sed -E 's|^https?://||; s|/.*$||; s|:[0-9]+$||')"
        if [[ -n "${host_item}" && "${host_item}" == *.aarkam ]]; then
            if ! grep -Eq "^[[:space:]]*[^#].*[[:space:]]${host_item}([[:space:]]|$)" /etc/hosts 2>/dev/null; then
                if ! getent hosts "${host_item}" >/dev/null 2>&1; then
                    MISSING_HOSTS+=("${host_item}")
                fi
            fi
        fi
    done

    if [[ ${#MISSING_HOSTS[@]} -gt 0 ]]; then
        HOSTS_LINE="127.0.0.1 ${MISSING_HOSTS[*]} # Aarkam Rokka Sovereign Endpoints"
        echo "${HOSTS_LINE}" >> /etc/hosts
        log_ok "Added local /etc/hosts entry: ${HOSTS_LINE}"
        log_info "On remote Aarkam.Abodi storage nodes, map '${MISSING_HOSTS[*]}' to this server's LAN IP via internal DNS or /etc/hosts."
    fi
fi

# ------------------------------------------------------------------------------
# Step 9: Register systemd Services ('Aarkam.Rokka' & 'Aarkam.Rokka.Gateway')
# ------------------------------------------------------------------------------
if [[ "${DEPLOY_COORD}" == "true" ]]; then
    log_info "Creating hardened systemd unit /etc/systemd/system/${COORDINATOR_SERVICE_NAME}.service..."
    cat > "/etc/systemd/system/${COORDINATOR_SERVICE_NAME}.service" <<EOF
[Unit]
Description=Aarkam Rokka Sovereign Storage Coordinator, Raft Quorum & Node CA (v${ROKKA_RELEASE_VERSION})
Documentation=https://aarkam.io/docs/rokka
After=network-online.target local-fs.target
Wants=network-online.target

[Service]
Type=simple
User=${SVC_USER}
Group=${SVC_GROUP}
WorkingDirectory=${BIN_DIR}
EnvironmentFile=${ENV_SECRET_FILE}
ExecStart=${BIN_DIR}/rokka-coordinator --config ${CONFIG_DIR}/coordinator.settings.json
Restart=always
RestartSec=5s
TimeoutStopSec=30s

LimitNOFILE=1048576
LimitMEMLOCK=infinity
TasksMax=infinity

AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE CAP_DAC_READ_SEARCH

NoNewPrivileges=true
ProtectSystem=full
ProtectHome=true
PrivateTmp=true
ReadWritePaths=${INSTALL_DIR} ${CONFIG_DIR} ${DATA_DIR} ${META_DIR} ${SECURITY_DIR} ${LOG_DIR}

[Install]
WantedBy=multi-user.target
Alias=aarkam-rokka.service rokka-coordinator.service
EOF
fi

if [[ "${DEPLOY_GW}" == "true" ]]; then
    log_info "Creating hardened systemd unit /etc/systemd/system/${GATEWAY_SERVICE_NAME}.service..."
    AFTER_UNIT="network-online.target local-fs.target"
    WANTS_UNIT="network-online.target"
    if [[ "${DEPLOY_COORD}" == "true" ]]; then
        AFTER_UNIT="network-online.target local-fs.target ${COORDINATOR_SERVICE_NAME}.service"
        WANTS_UNIT="network-online.target ${COORDINATOR_SERVICE_NAME}.service"
    fi

    cat > "/etc/systemd/system/${GATEWAY_SERVICE_NAME}.service" <<EOF
[Unit]
Description=Aarkam Rokka Sovereign Storage & Ahmodi Cauchy Erasure Coding Gateway (v${ROKKA_RELEASE_VERSION})
Documentation=https://aarkam.io/docs/rokka
After=${AFTER_UNIT}
Wants=${WANTS_UNIT}

[Service]
Type=simple
User=${SVC_USER}
Group=${SVC_GROUP}
WorkingDirectory=${BIN_DIR}
EnvironmentFile=${ENV_SECRET_FILE}
ExecStart=${BIN_DIR}/rokka-gateway --config ${CONFIG_DIR}/gateway.settings.json
Restart=always
RestartSec=5s
TimeoutStopSec=30s

LimitNOFILE=1048576
LimitMEMLOCK=infinity
TasksMax=infinity

AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE CAP_DAC_READ_SEARCH

NoNewPrivileges=true
ProtectSystem=full
ProtectHome=true
PrivateTmp=true
ReadWritePaths=${INSTALL_DIR} ${CONFIG_DIR} ${DATA_DIR} ${CATALOG_DIR} ${SECURITY_DIR} ${LOG_DIR}

[Install]
WantedBy=multi-user.target
Alias=aarkam-rokka-gateway.service rokka-gateway.service
EOF
fi

systemctl daemon-reload
[[ "${DEPLOY_COORD}" == "true" ]] && systemctl enable "${COORDINATOR_SERVICE_NAME}.service" >/dev/null 2>&1 || true
[[ "${DEPLOY_GW}" == "true" ]]    && systemctl enable "${GATEWAY_SERVICE_NAME}.service" >/dev/null 2>&1 || true
log_ok "Registered and enabled systemd service unit(s): ${COORDINATOR_SERVICE_NAME}, ${GATEWAY_SERVICE_NAME}"

# ------------------------------------------------------------------------------
# Step 10: Configure Host Firewall (UFW / firewalld)
# ------------------------------------------------------------------------------
if [[ "${SKIP_FIREWALL}" == "false" ]]; then
    if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "Status: active"; then
        log_info "Configuring UFW firewall rules for Rokka ports..."
        if [[ "${DEPLOY_COORD}" == "true" ]]; then
            ufw allow "${COORDINATOR_PORT}/tcp" comment "Aarkam Rokka Coordinator gRPC" >/dev/null || true
            ufw allow "${COORDINATOR_HTTPS_PORT}/tcp" comment "Aarkam Rokka Coordinator HTTPS mTLS" >/dev/null || true
        fi
        if [[ "${DEPLOY_GW}" == "true" ]]; then
            ufw allow "${GATEWAY_PORT}/tcp" comment "Aarkam Rokka Gateway HTTP" >/dev/null || true
            ufw allow "${GATEWAY_HTTPS_PORT}/tcp" comment "Aarkam Rokka Gateway HTTPS" >/dev/null || true
        fi
        log_ok "UFW rules updated."
    elif command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        log_info "Configuring firewalld rules for Rokka ports..."
        if [[ "${DEPLOY_COORD}" == "true" ]]; then
            firewall-cmd --permanent --add-port="${COORDINATOR_PORT}/tcp" >/dev/null || true
            firewall-cmd --permanent --add-port="${COORDINATOR_HTTPS_PORT}/tcp" >/dev/null || true
        fi
        if [[ "${DEPLOY_GW}" == "true" ]]; then
            firewall-cmd --permanent --add-port="${GATEWAY_PORT}/tcp" >/dev/null || true
            firewall-cmd --permanent --add-port="${GATEWAY_HTTPS_PORT}/tcp" >/dev/null || true
        fi
        firewall-cmd --reload >/dev/null || true
        log_ok "firewalld rules updated."
    fi
fi

# ------------------------------------------------------------------------------
# Step 11: Start Services & Probe Health Endpoints (Only if Pre-Provisioned)
# ------------------------------------------------------------------------------
HAS_ENV_SECRETS="false"
if grep -Eq '^[[:space:]]*ROKKA_CLUSTER_CA_PASSWORD=.+' "${ENV_SECRET_FILE}" 2>/dev/null; then
    HAS_ENV_SECRETS="true"
fi

if [[ "${SKIP_START}" == "true" ]]; then
    log_info "Skipped service startup (--skip-start). Start manually via: sudo systemctl start ${COORDINATOR_SERVICE_NAME} ${GATEWAY_SERVICE_NAME}"
elif [[ ! -f "${CA_PFX_PATH}" || "${HAS_ENV_SECRETS}" != "true" ]]; then
    log_warn "Pre-provisioned PKI bundle ('${CA_PFX_PATH}') or operator secrets in '${ENV_SECRET_FILE}' are not yet configured."
    log_info "Services are installed and enabled. Provision your certificates and environment secrets, then run:"
    log_info "  sudo systemctl start ${COORDINATOR_SERVICE_NAME} ${GATEWAY_SERVICE_NAME}"
else
    if [[ "${DEPLOY_COORD}" == "true" && -x "${BIN_DIR}/rokka-coordinator" ]]; then
        log_info "Starting ${COORDINATOR_SERVICE_NAME} service..."
        systemctl restart "${COORDINATOR_SERVICE_NAME}.service" || true
        sleep 2
        if systemctl is-active --quiet "${COORDINATOR_SERVICE_NAME}.service"; then
            log_ok "${COORDINATOR_SERVICE_NAME} is active and running."
            if command -v curl >/dev/null 2>&1; then
                if curl -fsS --max-time 5 "http://127.0.0.1:${COORDINATOR_PORT}/health" >/dev/null 2>&1; then
                    log_ok "Rokka Coordinator Health Probe (http://127.0.0.1:${COORDINATOR_PORT}/health) succeeded."
                else
                    log_warn "Coordinator health probe on http://127.0.0.1:${COORDINATOR_PORT}/health is still warming up."
                fi
            fi
        else
            log_error "Service '${COORDINATOR_SERVICE_NAME}' could not be started."
            log_warn "Check systemd logs for details: sudo journalctl -u ${COORDINATOR_SERVICE_NAME} -n 50 --no-pager"
        fi
    fi

    if [[ "${DEPLOY_GW}" == "true" && -x "${BIN_DIR}/rokka-gateway" ]]; then
        log_info "Starting ${GATEWAY_SERVICE_NAME} service..."
        systemctl restart "${GATEWAY_SERVICE_NAME}.service" || true
        sleep 2
        if systemctl is-active --quiet "${GATEWAY_SERVICE_NAME}.service"; then
            log_ok "${GATEWAY_SERVICE_NAME} is active and running."
            if command -v curl >/dev/null 2>&1; then
                if curl -fsS --max-time 5 "http://127.0.0.1:${GATEWAY_PORT}/health" >/dev/null 2>&1; then
                    log_ok "Rokka Gateway Health Probe (http://127.0.0.1:${GATEWAY_PORT}/health) succeeded."
                else
                    log_warn "Gateway health probe on http://127.0.0.1:${GATEWAY_PORT}/health is still warming up."
                fi
            fi
        else
            log_error "Service '${GATEWAY_SERVICE_NAME}' could not be started."
            log_warn "Check systemd logs for details: sudo journalctl -u ${GATEWAY_SERVICE_NAME} -n 50 --no-pager"
        fi
    fi
fi

# ------------------------------------------------------------------------------
# Step 12: Print Complete Installation & Rokka Cluster Activation Summary
# ------------------------------------------------------------------------------
echo ""
echo -e "${GREEN}==============================================================================${NC}"
echo -e "${GREEN} Aarkam Rokka Sovereign Storage Engine (v${ROKKA_RELEASE_VERSION}-GA) Installation Complete (Linux x86_64)${NC}"
echo -e "${GREEN}==============================================================================${NC}"
echo "  Coordinator Service Name:     ${COORDINATOR_SERVICE_NAME}"
echo "  Gateway Service Name:         ${GATEWAY_SERVICE_NAME}"
echo "  Deployment Role:              ${ROLE} (Default Storage Policy: ${DEFAULT_STORAGE_POLICY})"
echo "  Cluster Code:                 ${CLUSTER_CODE} (${CLUSTER_CODE_SOURCE})"
echo "  Rokka Coordinator:            ${ROKKA_URL}"
echo "  Coordinator gRPC (Internal):  http://127.0.0.1:${COORDINATOR_PORT} (Health: http://127.0.0.1:${COORDINATOR_PORT}/health)"
echo "  Rokka Gateway (HTTPS):        ${GATEWAY_URL}"
echo "  Rokka Gateway (HTTP):         http://${GW_HOST}:${GATEWAY_PORT} (Health: http://127.0.0.1:${GATEWAY_PORT}/health)"
echo "  SPIFFE Trust Domain:          spiffe://${TRUST_DOMAIN}"
echo "  Binary Directory:             ${BIN_DIR}"
echo "  Configuration Directory:      ${CONFIG_DIR}"
echo "  Security Directory:           ${SECURITY_DIR} (mode 0700)"
echo "  Service Environment File:     ${ENV_SECRET_FILE} (mode 0600)"
echo "  Metadata Directory:           ${META_DIR}"
echo "  Gateway Catalog Directory:    ${CATALOG_DIR}"
echo "  Service Status Command:       sudo systemctl status ${COORDINATOR_SERVICE_NAME} ${GATEWAY_SERVICE_NAME}"
echo "  Live Logs Command:            sudo journalctl -u ${COORDINATOR_SERVICE_NAME} -u ${GATEWAY_SERVICE_NAME} -f"
compute_rokka_coordinator_footprint "${TOTAL_MEM_MB}" "${DISK_COUNT}"
echo -e "${CYAN}------------------------------------------------------------------------------${NC}"
echo -e "${YELLOW} NEXT STEPS — PROVISIONING & CLUSTER ACTIVATION${NC}"
echo -e "${CYAN}------------------------------------------------------------------------------${NC}"
echo "  AarkamCP (Customer Portal) Url: ${AARKAMCP_LOGIN_URL}"
echo "  AarkamCP Subscription Portal:   ${AARKAMCP_SUBSCRIPTION_URL}"
echo -e "  Rokka Coordinator Footprint:    ${GREEN}${ROKKA_COORDINATOR_FOOTPRINT}${NC}"
echo "  Cluster Code (For Binding):     ${CLUSTER_CODE}"
echo "  Host Diagnostic Profile:        ${ROKKA_HARDWARE_SUMMARY}"
echo ""
echo -e "  ${CYAN}[STEP 1] Provision Certificates & Environment Secrets (Managed Outside Installer):${NC}"
echo "    1. Place your organization's Cluster CA and Server TLS bundles in ${SECURITY_DIR}"
echo "       (ca.pfx and rokka-server-tls.pfx, mode 0600)."
echo "    2. Populate your required runtime environment variables in ${ENV_SECRET_FILE} (mode 0600)."
echo "    3. Start services: sudo systemctl start ${COORDINATOR_SERVICE_NAME} ${GATEWAY_SERVICE_NAME}"
echo ""
echo -e "  ${CYAN}[STEP 2] Bind Cluster Footprint & Download Activation Bundle on AarkamCP:${NC}"
echo "    1. Sign in to AarkamCP:        ${AARKAMCP_LOGIN_URL}"
echo "    2. Open Subscription Portal:   ${AARKAMCP_SUBSCRIPTION_URL}"
echo "    3. Register Cluster Fingerprint (${ROKKA_COORDINATOR_FOOTPRINT}) and Cluster Code (${CLUSTER_CODE}),"
echo "       configure operators, and download your activation bundle (.arkbundle)."
echo ""
echo -e "  ${CYAN}[STEP 3] Activate & Verify Offline via AM CLI:${NC}"
echo "    am config set --endpoint \"${ROKKA_URL}\""
echo "    am cluster fingerprint"
echo "    am license inspect --bundle ./<your-bundle>.arkbundle"
echo "    am license apply --bundle ./<your-bundle>.arkbundle"
echo "    am auth login --username <operator-username>"
echo "    am cluster status"
echo -e "${GREEN}==============================================================================${NC}"
