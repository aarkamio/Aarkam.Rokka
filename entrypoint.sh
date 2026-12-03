#!/usr/bin/env bash
# =========================================================================
# Aarkam Rokka Sovereign Storage Fabric Container Entrypoint (v1.0.5-GA)
# Services: Aarkam.Rokka (rokka-coordinator) & Aarkam.Rokka.Gateway (rokka-gateway)
# Supports: ROKKA_ROLE = "all" (default), "coordinator", or "gateway"
# Security: Pure process launcher — zero key generation, zero CA creation,
#           and zero default secrets inside shell scripts.
# =========================================================================

set -Eeuo pipefail

if [ "$#" -gt 0 ]; then
    exec "$@"
fi

ROLE="${ROKKA_ROLE:-all}"
ROKKA_URL="${ROKKA_COORDINATOR_URL:-https://rokka-coordinator.aarkam:57774}"
GATEWAY_URL="${ROKKA_GATEWAY_URL:-https://rokka-gateway.aarkam:57772}"
AARKAMCP_LOGIN_URL="https://aarkam.io/Administration/Auth/Login"
AARKAMCP_SUBSCRIPTION_URL="https://aarkam.io/Administration/CurrentSubscription"

# Ensure persistent runtime directories exist
SECURITY_DIR="/var/lib/rokka/security"
META_DIR="/var/lib/rokka/metadata"
CATALOG_DIR="/var/lib/rokka/catalog"
mkdir -p "${SECURITY_DIR}" "${META_DIR}" "${CATALOG_DIR}"

# Sync operator-mounted Cluster Root CA into Coordinator metadata path if present (never generated here)
if [[ -f "${SECURITY_DIR}/ca.pfx" && ! -f "${META_DIR}/ca.pfx" ]]; then
    cp -f "${SECURITY_DIR}/ca.pfx" "${META_DIR}/ca.pfx"
fi

# Query canonical hardware fingerprint directly from compiled binary
FOOTPRINT="$(/app/rokka-coordinator --fingerprint 2>/dev/null | head -n1 | tr -d '\r\n' || echo 'Run: /app/rokka-coordinator --fingerprint')"

echo "=============================================================================="
echo " Aarkam Rokka Sovereign Storage Fabric (v1.0.5-GA)"
echo " Services: Aarkam.Rokka (Coordinator) & Aarkam.Rokka.Gateway (Gateway)"
echo " Role: ${ROLE}"
echo "------------------------------------------------------------------------------"
echo " Rokka Coordinator:              ${ROKKA_URL} (Ports: 57774 HTTPS / 7774 gRPC)"
echo " Rokka Gateway:                  ${GATEWAY_URL} (Ports: 57772 HTTPS / 7772 HTTP)"
echo " Rokka Coordinator Footprint:    ${FOOTPRINT}"
echo " AarkamCP (Customer Portal) Url: ${AARKAMCP_LOGIN_URL}"
echo " AarkamCP Subscription Portal:   ${AARKAMCP_SUBSCRIPTION_URL}"
echo "=============================================================================="

# Advisory preflight notices for operator-provisioned PKI and environment variables
case "${ROLE,,}" in
    coordinator|aarkam.rokka|all|both|cluster)
        if [[ ! -f "${SECURITY_DIR}/ca.pfx" && ! -f "${META_DIR}/ca.pfx" ]]; then
            echo "[WARN] Cluster Root CA bundle (${SECURITY_DIR}/ca.pfx) not found. Mount your pre-provisioned PKI bundle into ${SECURITY_DIR}." >&2
        fi
        if [[ -z "${ROKKA_CLUSTER_CA_PASSWORD:-}" && -z "${ROKKA_CLUSTER_CA_PASSWORD_FILE:-}" ]]; then
            echo "[WARN] ROKKA_CLUSTER_CA_PASSWORD (or ROKKA_CLUSTER_CA_PASSWORD_FILE) is not set." >&2
        fi
        ;;
esac

case "${ROLE,,}" in
    gateway|aarkam.rokka.gateway|all|both|cluster)
        if [[ -z "${ROKKA_MASTER_KEY:-}" && ! -f "/run/secrets/rokka_master_key" ]]; then
            echo "[WARN] ROKKA_MASTER_KEY (or /run/secrets/rokka_master_key) is not set." >&2
        fi
        ;;
esac

case "${ROLE,,}" in
    coordinator|aarkam.rokka)
        echo "[INFO] Launching Aarkam.Rokka (rokka-coordinator)..."
        exec /app/rokka-coordinator
        ;;
    gateway|aarkam.rokka.gateway)
        echo "[INFO] Launching Aarkam.Rokka.Gateway (rokka-gateway)..."
        exec /app/rokka-gateway
        ;;
    all|both|cluster)
        echo "[INFO] Launching both Aarkam.Rokka (rokka-coordinator) and Aarkam.Rokka.Gateway (rokka-gateway)..."
        /app/rokka-coordinator &
        COORD_PID=$!

        sleep 2

        /app/rokka-gateway &
        GW_PID=$!

        trap "echo '[INFO] Terminating Aarkam.Rokka and Aarkam.Rokka.Gateway daemons...'; kill -TERM $COORD_PID $GW_PID 2>/dev/null || true; wait $COORD_PID $GW_PID 2>/dev/null || true" SIGINT SIGTERM

        wait -n "$COORD_PID" "$GW_PID"
        ;;
    *)
        echo "[ERROR] Unknown ROKKA_ROLE: '${ROLE}'. Expected: 'coordinator', 'gateway', or 'all'."
        exit 1
        ;;
esac
