#!/usr/bin/env bash
# =========================================================================
# Aarkam Rokka Sovereign Storage Fabric Container Entrypoint (v1.0.6-GA)
# Services: Aarkam.Rokka (rokka-coordinator) & Aarkam.Rokka.Gateway (rokka-gateway)
# Supports: ROKKA_ROLE = "all" (default), "coordinator", or "gateway"
# Security: Delegates ALL key, PKI, and fingerprint operations strictly to the
#           compiled rokka-coordinator binary (zero crypto/secrets in shell).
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

SECURITY_DIR="/var/lib/rokka/security"
META_DIR="/var/lib/rokka/metadata"
CATALOG_DIR="/var/lib/rokka/catalog"
ENV_VAULT="${SECURITY_DIR}/rokka.env"
mkdir -p "${SECURITY_DIR}" "${META_DIR}" "${CATALOG_DIR}"

# Delegate security initialization (missing keys, immutable ClusterCode & PKI) to the compiled binary
if [[ -x "/app/rokka-coordinator" ]]; then
    /app/rokka-coordinator --init-security \
        --security-dir "${SECURITY_DIR}" \
        --meta-dir "${META_DIR}" \
        --env-file "${ENV_VAULT}" \
        --coord-url "${ROKKA_URL}" \
        --gateway-url "${GATEWAY_URL}" \
        --quiet || true
fi

# Load compiled-binary-managed runtime environment if present
if [[ -f "${ENV_VAULT}" ]]; then
    set -a
    # shellcheck source=/dev/null
    source "${ENV_VAULT}"
    set +a
fi

# Query canonical hardware fingerprint directly from compiled binary
FOOTPRINT="$(/app/rokka-coordinator --fingerprint 2>/dev/null | head -n1 | tr -d '\r\n' || echo 'Run: /app/rokka-coordinator --fingerprint')"

echo "=============================================================================="
echo " Aarkam Rokka Sovereign Storage Fabric (v1.0.6-GA)"
echo " Services: Aarkam.Rokka (Coordinator) & Aarkam.Rokka.Gateway (Gateway)"
echo " Role: ${ROLE}"
echo "------------------------------------------------------------------------------"
echo " Rokka Coordinator:              ${ROKKA_URL} (Ports: 57774 HTTPS / 7774 gRPC)"
echo " Rokka Gateway:                  ${GATEWAY_URL} (Ports: 57772 HTTPS / 7772 HTTP)"
echo " Cluster Code:                   ${ROKKA_CLUSTER_CODE:-${CLUSTER_CODE:-UNSET}}"
echo " Rokka Coordinator Footprint:    ${FOOTPRINT}"
echo " AarkamCP (Customer Portal) Url: ${AARKAMCP_LOGIN_URL}"
echo " AarkamCP Subscription Portal:   ${AARKAMCP_SUBSCRIPTION_URL}"
echo "=============================================================================="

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
