#!/bin/sh
# =============================================================================
# Entrypoint único da stack de aplicação (dev, homologação e produção).
# =============================================================================
# O mesmo arquivo é usado por app (php-fpm), web (nginx), worker e scheduler.
# O papel é definido por CONTAINER_ROLE. As diferenças entre ambientes estão
# somente nas variáveis de ambiente configuradas no Portainer.
#
# Garantias:
#   - espera o banco externo por DOMÍNIO antes de iniciar app/worker/scheduler;
#   - aplica migrations somente no papel `app` e se RUN_MIGRATIONS=true;
#   - executa seeders somente em dev e se RUN_SEEDERS=true;
#   - aquece cache somente se WARM_CACHE=true;
#   - inicia o processo final com `exec` (PID 1, logs em stdout/stderr);
#   - falha com mensagem clara quando o banco não responde.
# =============================================================================
set -eu

log() {
    echo "[entrypoint] $*"
}

die() {
    echo "[entrypoint] ERRO: $*" >&2
    exit 1
}

# Comando explícito tem prioridade (usado por `docker compose run ... -- cmd`
# e por utilitários de operação).
if [ "$#" -gt 0 ]; then
    log "Executando comando explícito: $*"
    exec "$@"
fi

CONTAINER_ROLE="${CONTAINER_ROLE:-app}"
APP_ENV="${APP_ENV:-dev}"

case "$CONTAINER_ROLE" in
    app | web | worker | scheduler) ;;
    *) die "CONTAINER_ROLE inválido: '${CONTAINER_ROLE}' (use app, web, worker ou scheduler)." ;;
esac

log "Papel: ${CONTAINER_ROLE}; APP_ENV=${APP_ENV}; APP_DEBUG=${APP_DEBUG:-false}"

# O nginx não acessa o banco: sobe direto, sem esperar DB.
if [ "$CONTAINER_ROLE" = "web" ]; then
    log "Iniciando nginx em 0.0.0.0:${WEB_PORT:-8080}..."
    exec nginx -g "daemon off;"
fi

# Diretórios graváveis do Laravel. Idempotente e seguro com volumes nomeados.
mkdir -p \
    storage/app/public \
    storage/framework/cache/data \
    storage/framework/sessions \
    storage/framework/testing \
    storage/framework/views \
    storage/logs \
    bootstrap/cache \
    backups 2>/dev/null || true

if [ -z "${APP_KEY:-}" ]; then
    die "APP_KEY não definida. Configure o valor no campo de variáveis da stack (Portainer)."
fi

case "$APP_KEY" in
    base64:*) ;;
    *) die "APP_KEY inválida (esperado valor iniciado com 'base64:')." ;;
esac

# Espera o banco externo por domínio. O script valida DB_HOST e falha em
# timeout com mensagem clara, sem imprimir credenciais.
log "Aguardando banco externo em ${DB_HOST:-<não definido>}:${DB_PORT:-<não definido>}..."
/var/www/scripts/wait-for-db.sh

case "$CONTAINER_ROLE" in
    app)
        if [ "${RUN_MIGRATIONS:-true}" = "true" ]; then
            log "Aplicando migrations..."
            php artisan migrate --force || die "Falha ao aplicar migrations."
        else
            log "RUN_MIGRATIONS=false: migrations não serão aplicadas."
        fi

        if [ "${WARM_CACHE:-false}" = "true" ]; then
            log "Aquecendo cache de views (WARM_CACHE=true)..."
            php artisan view:cache || die "Falha ao aquecer cache de views."
        fi

        if [ "${RUN_SEEDERS:-false}" = "true" ]; then
            case "$APP_ENV" in
                dev | local) ;;
                *) die "RUN_SEEDERS=true é permitido somente com APP_ENV=dev." ;;
            esac
            log "Executando seeders (RUN_SEEDERS=true, APP_ENV=${APP_ENV})..."
            php artisan db:seed --force || die "Falha ao executar seeders."
        fi

        log "Iniciando php-fpm..."
        exec php-fpm
        ;;

    worker)
        # Nunca executa migrations nem seeders: evita concorrência entre réplicas.
        log "Iniciando queue worker..."
        exec php artisan queue:work --tries=3 --sleep=3
        ;;

    scheduler)
        # Nunca executa migrations nem seeders.
        log "Iniciando scheduler do Laravel..."
        exec php artisan schedule:work
        ;;
esac
