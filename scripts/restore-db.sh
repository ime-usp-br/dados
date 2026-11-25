#!/usr/bin/env bash
# =============================================================================
# Restore padronizado do banco EXTERNO do projeto.
# =============================================================================
# - Recebe o arquivo de backup como argumento.
# - Valida existência, extensão e checksum (quando .sha256 disponível).
# - Exige confirmação explícita. Em APP_ENV=prod exige também --confirm-prod.
# - Operação DESTRUTIVA: sobrescreve objetos no banco de destino.
# - Não apaga o backup após o restore.
#
# Uso:
#   scripts/restore-db.sh backups/dados-dev-dados-20260101-120000.sql.gz
#   scripts/restore-db.sh --yes arquivo.sql.gz
#   APP_ENV=prod scripts/restore-db.sh --confirm-prod --yes arquivo.sql.gz
# =============================================================================
set -euo pipefail

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
# shellcheck source=lib/db-env.sh
. "${SCRIPT_DIR}/lib/db-env.sh"

log() {
    echo "[restore-db] $*"
}

die() {
    echo "[restore-db] ERRO: $*" >&2
    exit "${2:-2}"
}

usage() {
    cat >&2 <<'EOF'
Uso: scripts/restore-db.sh [--yes] [--confirm-prod] <arquivo.sql.gz>

  --yes           Não pergunta interativamente (ainda exige --confirm-prod em prod).
  --confirm-prod  Confirmação adicional obrigatória quando APP_ENV=prod.
EOF
    exit 2
}

FILE=""
ASSUME_YES=0
CONFIRM_PROD=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --yes) ASSUME_YES=1 ;;
        --confirm-prod) CONFIRM_PROD=1 ;;
        -h | --help) usage ;;
        -*) echo "[restore-db] Opção inválida: $1" >&2; usage ;;
        *)
            if [ -n "$FILE" ]; then
                echo "[restore-db] Mais de um arquivo informado." >&2
                usage
            fi
            FILE="$1"
            ;;
    esac
    shift
done

[ -n "$FILE" ] || usage
[ -f "$FILE" ] || die "arquivo não encontrado: ${FILE}"

case "$FILE" in
    *.sql.gz | *.sql) ;;
    *) die "extensão inválida: use .sql.gz ou .sql." ;;
esac

db_env_load || exit 2
db_env_require || exit 2
db_env_check_host || exit 2

APP_ENV="${APP_ENV:-dev}"

# Checksum opcional: valida quando o .sha256 estiver ao lado do arquivo.
if [ -f "${FILE}.sha256" ]; then
    log "Validando checksum..."
    if ! (
        cd "$(dirname "$FILE")"
        sha256sum -c "$(basename "$FILE").sha256" >/dev/null
    ); then
        die "checksum inválido para ${FILE}." 3
    fi
else
    log "Aviso: checksum ${FILE}.sha256 não encontrado; seguindo sem validação."
fi

if { [ "$APP_ENV" = "prod" ] || [ "$APP_ENV" = "production" ]; } && [ "$CONFIRM_PROD" -ne 1 ]; then
    die "APP_ENV=prod exige a flag --confirm-prod." 4
fi

cat >&2 <<EOF
[restore-db] ATENÇÃO: operação DESTRUTIVA.
[restore-db] Destino: ${DB_CONNECTION}://${DB_HOST}:${DB_PORT}/${DB_DATABASE}
[restore-db] Arquivo: ${FILE}
[restore-db] APP_ENV: ${APP_ENV}
EOF

if [ "$ASSUME_YES" -ne 1 ]; then
    if [ ! -r /dev/tty ]; then
        die "sem terminal para confirmação; use --yes (e --confirm-prod em prod)." 4
    fi
    printf "Digite 'RESTORE' para continuar: " >/dev/tty
    read -r _answer </dev/tty || die "confirmação não fornecida." 4
    [ "$_answer" = "RESTORE" ] || die "operação cancelada." 4
fi

case "$DB_CONNECTION" in
    mysql)
        command -v mysql >/dev/null 2>&1 || die "cliente 'mysql' não encontrado." 3

        log "Validando conexão..."
        if ! MYSQL_PWD="$DB_PASSWORD" mysql \
            --protocol=tcp \
            -h "$DB_HOST" \
            -P "$DB_PORT" \
            -u "$DB_USERNAME" \
            -e "SELECT 1" "$DB_DATABASE" >/dev/null 2>&1; then
            die "não foi possível conectar ao banco." 3
        fi

        log "Restaurando MySQL..."
        if [[ "$FILE" == *.gz ]]; then
            gunzip -c "$FILE" | MYSQL_PWD="$DB_PASSWORD" mysql \
                --protocol=tcp \
                -h "$DB_HOST" \
                -P "$DB_PORT" \
                -u "$DB_USERNAME" \
                "$DB_DATABASE"
        else
            MYSQL_PWD="$DB_PASSWORD" mysql \
                --protocol=tcp \
                -h "$DB_HOST" \
                -P "$DB_PORT" \
                -u "$DB_USERNAME" \
                "$DB_DATABASE" <"$FILE"
        fi
        ;;

    pgsql)
        command -v psql >/dev/null 2>&1 || die "cliente 'psql' não encontrado." 3

        log "Validando conexão..."
        if ! PGPASSWORD="$DB_PASSWORD" psql \
            -h "$DB_HOST" \
            -p "$DB_PORT" \
            -U "$DB_USERNAME" \
            -d "$DB_DATABASE" \
            -c "SELECT 1" >/dev/null 2>&1; then
            die "não foi possível conectar ao banco." 3
        fi

        log "Restaurando PostgreSQL..."
        if [[ "$FILE" == *.gz ]]; then
            gunzip -c "$FILE" | PGPASSWORD="$DB_PASSWORD" psql \
                --single-transaction \
                -v ON_ERROR_STOP=1 \
                -h "$DB_HOST" \
                -p "$DB_PORT" \
                -U "$DB_USERNAME" \
                -d "$DB_DATABASE"
        else
            PGPASSWORD="$DB_PASSWORD" psql \
                --single-transaction \
                -v ON_ERROR_STOP=1 \
                -h "$DB_HOST" \
                -p "$DB_PORT" \
                -U "$DB_USERNAME" \
                -d "$DB_DATABASE" <"$FILE"
        fi
        ;;

    *)
        die "DB_CONNECTION='${DB_CONNECTION}' não suportado." 2
        ;;
esac

log "Restore concluído. O arquivo de backup foi preservado: ${FILE}"
