#!/bin/sh
# =============================================================================
# Espera o banco EXTERNO por DOMÍNIO (nunca por serviço Compose).
# =============================================================================
# Uso:
#   scripts/wait-for-db.sh
#   scripts/wait-for-db.sh php artisan test   # espera e executa o comando
#
# Variáveis: DB_CONNECTION, DB_HOST, DB_PORT, DB_DATABASE/DB_NAME,
#             DB_USERNAME/DB_USER, DB_PASSWORD/DB_PASS, DATABASE_URL,
#             DB_WAIT_TIMEOUT (segundos), DB_WAIT_INTERVAL (segundos).
# =============================================================================
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=lib/db-env.sh
. "${SCRIPT_DIR}/lib/db-env.sh"

log() {
    echo "[wait-for-db] $*"
}

die() {
    echo "[wait-for-db] ERRO: $*" >&2
    exit 1
}

db_env_load || exit 1
db_env_require || exit 1
db_env_check_host || exit 1

if ! command -v php >/dev/null 2>&1; then
    die "php não encontrado. Execute este script no container da aplicação."
fi

DB_WAIT_TIMEOUT="${DB_WAIT_TIMEOUT:-90}"
DB_WAIT_INTERVAL="${DB_WAIT_INTERVAL:-3}"

case "$DB_WAIT_TIMEOUT" in
    "" | *[!0-9]*) die "DB_WAIT_TIMEOUT inválido: '${DB_WAIT_TIMEOUT}'." ;;
esac
case "$DB_WAIT_INTERVAL" in
    "" | *[!0-9]*) die "DB_WAIT_INTERVAL inválido: '${DB_WAIT_INTERVAL}'." ;;
    *) [ "$DB_WAIT_INTERVAL" -gt 0 ] || die "DB_WAIT_INTERVAL deve ser maior que zero." ;;
esac

db_can_connect() {
    php -r '
        $driver = getenv("DB_CONNECTION") ?: "mysql";
        $host = getenv("DB_HOST");
        $port = getenv("DB_PORT");
        $database = getenv("DB_DATABASE");
        $username = getenv("DB_USERNAME");
        $password = getenv("DB_PASSWORD");

        if ($driver === "pgsql") {
            $dsn = "pgsql:host={$host};port={$port};dbname={$database};connect_timeout=3";
            $options = [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION];
        } elseif ($driver === "sqlite") {
            $dsn = "sqlite:" . ($database ?: ":memory:");
            $options = [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION];
        } else {
            $dsn = "mysql:host={$host};port={$port};dbname={$database};charset=utf8mb4";
            $options = [
                PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
                PDO::ATTR_TIMEOUT => 3,
            ];
        }

        $pdo = new PDO($dsn, $username, $password, $options);
        $pdo->query("SELECT 1");
    ' >/dev/null 2>&1
}

log "Banco alvo: ${DB_CONNECTION}://${DB_HOST}:${DB_PORT}/${DB_DATABASE}"

_elapsed=0
_attempt=0
while [ "$_elapsed" -lt "$DB_WAIT_TIMEOUT" ]; do
    _attempt=$((_attempt + 1))
    if db_can_connect; then
        log "Banco disponível (tentativa ${_attempt})."
        if [ "$#" -gt 0 ]; then
            exec "$@"
        fi
        exit 0
    fi
    if [ "$_attempt" -eq 1 ] || [ $((_attempt % 5)) -eq 0 ]; then
        log "Banco ainda indisponível; aguardando ${DB_WAIT_INTERVAL}s..."
    fi
    sleep "$DB_WAIT_INTERVAL"
    _elapsed=$((_elapsed + DB_WAIT_INTERVAL))
done

die "timeout de ${DB_WAIT_TIMEOUT}s aguardando ${DB_HOST}:${DB_PORT}/${DB_DATABASE}. Verifique DNS, firewall e credenciais."
