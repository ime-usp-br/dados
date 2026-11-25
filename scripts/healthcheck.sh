#!/bin/sh
# =============================================================================
# Valida o healthcheck HTTP real da aplicação.
# =============================================================================
# Execute dentro do container web (ou em qualquer host que alcance a URL):
#   scripts/healthcheck.sh
#   HEALTHCHECK_URL=https://dados.ime.usp.br/health scripts/healthcheck.sh
# =============================================================================
set -eu

WEB_PORT="${WEB_PORT:-8080}"
HEALTHCHECK_URL="${HEALTHCHECK_URL:-http://127.0.0.1:${WEB_PORT}/health}"
HEALTHCHECK_TIMEOUT="${HEALTHCHECK_TIMEOUT:-5}"

echo "[healthcheck] GET ${HEALTHCHECK_URL}"

if command -v curl >/dev/null 2>&1; then
    exec curl -fsS --max-time "$HEALTHCHECK_TIMEOUT" "$HEALTHCHECK_URL"
fi

if command -v wget >/dev/null 2>&1; then
    exec wget -q -T "$HEALTHCHECK_TIMEOUT" -O - "$HEALTHCHECK_URL"
fi

echo "[healthcheck] ERRO: curl ou wget não encontrado." >&2
exit 1
