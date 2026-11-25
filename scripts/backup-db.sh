#!/usr/bin/env bash
# =============================================================================
# Backup padronizado do banco EXTERNO do projeto.
# =============================================================================
# - Funciona contra DB_HOST por domínio (nunca contra container local).
# - MySQL/MariaDB (mysqldump) ou PostgreSQL (pg_dump), conforme DB_CONNECTION.
# - Senha via MYSQL_PWD/PGPASSWORD (nunca em argumento de linha de comando).
# - Gera <projeto>-<env>-<db>-YYYYmmdd-HHMMSS.sql.gz + .sha256.
# - Aplica retenção por BACKUP_RETENTION_DAYS.
#
# Uso (host ou container):
#   scripts/backup-db.sh
#   make backup-db
# =============================================================================
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=lib/db-env.sh
. "${SCRIPT_DIR}/lib/db-env.sh"

log() {
    echo "[backup-db] $*"
}

die() {
    echo "[backup-db] ERRO: $*" >&2
    exit "${2:-2}"
}

db_env_load || exit 2
db_env_require || exit 2
db_env_check_host || exit 2

PROJECT_NAME="${PROJECT_NAME:-dados}"
APP_ENV="${APP_ENV:-dev}"
BACKUP_DIR="${BACKUP_DIR:-backups}"
BACKUP_RETENTION_DAYS="${BACKUP_RETENTION_DAYS:-7}"

case "$BACKUP_RETENTION_DAYS" in
    '' | *[!0-9]*) die "BACKUP_RETENTION_DAYS inválido: '${BACKUP_RETENTION_DAYS}'." ;;
esac

mkdir -p "$BACKUP_DIR" || die "Não foi possível criar BACKUP_DIR='${BACKUP_DIR}'."

sanitize() {
    printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '_'
}

DB_LABEL=$(sanitize "${DB_DATABASE}")
PROJECT_LABEL=$(sanitize "$PROJECT_NAME")
ENV_LABEL=$(sanitize "$APP_ENV")
TIMESTAMP=$(date +%Y%m%d-%H%M%S)
OUT="${BACKUP_DIR%/}/${PROJECT_LABEL}-${ENV_LABEL}-${DB_LABEL}-${TIMESTAMP}.sql.gz"
TMP="${OUT}.tmp.$$"

cleanup() {
    rm -f "$TMP"
}
trap cleanup EXIT HUP INT TERM

case "$DB_CONNECTION" in
    mysql)
        command -v mysql >/dev/null 2>&1 || die "cliente 'mysql' não encontrado." 3
        command -v mysqldump >/dev/null 2>&1 || die "cliente 'mysqldump' não encontrado." 3

        log "Validando conexão com ${DB_HOST}:${DB_PORT}/${DB_DATABASE}..."
        if ! MYSQL_PWD="$DB_PASSWORD" mysql \
            --protocol=tcp \
            -h "$DB_HOST" \
            -P "$DB_PORT" \
            -u "$DB_USERNAME" \
            -e "SELECT 1" "$DB_DATABASE" >/dev/null 2>&1; then
            die "não foi possível conectar ao banco (verifique DNS/firewall/credenciais)." 3
        fi

        log "Gerando dump MySQL..."
        if ! MYSQL_PWD="$DB_PASSWORD" mysqldump \
            --protocol=tcp \
            -h "$DB_HOST" \
            -P "$DB_PORT" \
            -u "$DB_USERNAME" \
            --single-transaction \
            --quick \
            --skip-lock-tables \
            --no-tablespaces \
            --default-character-set=utf8mb4 \
            "$DB_DATABASE" | gzip -9 >"$TMP"; then
            die "falha ao gerar o dump MySQL." 4
        fi
        ;;

    pgsql)
        command -v psql >/dev/null 2>&1 || die "cliente 'psql' não encontrado." 3
        command -v pg_dump >/dev/null 2>&1 || die "cliente 'pg_dump' não encontrado." 3

        log "Validando conexão com ${DB_HOST}:${DB_PORT}/${DB_DATABASE}..."
        if ! PGPASSWORD="$DB_PASSWORD" psql \
            -h "$DB_HOST" \
            -p "$DB_PORT" \
            -U "$DB_USERNAME" \
            -d "$DB_DATABASE" \
            -c "SELECT 1" >/dev/null 2>&1; then
            die "não foi possível conectar ao banco (verifique DNS/firewall/credenciais)." 3
        fi

        log "Gerando dump PostgreSQL..."
        if ! PGPASSWORD="$DB_PASSWORD" pg_dump \
            -h "$DB_HOST" \
            -p "$DB_PORT" \
            -U "$DB_USERNAME" \
            -d "$DB_DATABASE" \
            --clean \
            --if-exists \
            --no-owner \
            --no-privileges \
            --format=plain | gzip -9 >"$TMP"; then
            die "falha ao gerar o dump PostgreSQL." 4
        fi
        ;;

    *)
        die "DB_CONNECTION='${DB_CONNECTION}' não suportado (use mysql/mariadb ou pgsql/postgres)." 2
        ;;
esac

mv "$TMP" "$OUT"
trap - EXIT HUP INT TERM

(
    cd "$BACKUP_DIR"
    sha256sum "$(basename "$OUT")" >"$(basename "$OUT").sha256"
)

log "Backup criado: ${OUT}"
log "Checksum:      ${OUT}.sha256"

# Retenção: remove backups e checksums mais antigos que o período configurado.
if [ "$BACKUP_RETENTION_DAYS" -gt 0 ]; then
    find "$BACKUP_DIR" -maxdepth 1 -type f \
        -name "${PROJECT_LABEL}-${ENV_LABEL}-${DB_LABEL}-*.sql.gz" \
        -mtime +"$BACKUP_RETENTION_DAYS" -print 2>/dev/null |
        while IFS= read -r _old; do
            log "Removendo backup expirado: ${_old}"
            rm -f "$_old" "${_old}.sha256"
        done
fi

log "OK"
