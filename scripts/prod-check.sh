#!/usr/bin/env bash
# =============================================================================
# Valida o contrato de deploy da stack única (docker-compose.yml).
# =============================================================================
# Uso:
#   scripts/prod-check.sh
#   ENV_FILE=.env.example scripts/prod-check.sh
#   make prod-check
#
# Falha (exit != 0) se encontrar banco na stack, portas publicadas, bind mount
# de código, env_file obrigatório, valores de ambiente literais ou alinhamento
# incorreto de redes/variáveis.
# =============================================================================
set -euo pipefail

COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.yml}"
ENV_FILE="${ENV_FILE:-.env}"

ENV_ARGS=()
if [ -f "$ENV_FILE" ]; then
    ENV_ARGS=(--env-file "$ENV_FILE")
fi

dc() {
    docker compose "${ENV_ARGS[@]}" -f "$COMPOSE_FILE" "$@"
}

FAILED=0

fail() {
    echo "[prod-check] FALHA: $*" >&2
    FAILED=1
}

ok() {
    echo "[prod-check] OK: $*"
}

non_comment() {
    grep -vE '^[[:space:]]*#' "$COMPOSE_FILE"
}

# -----------------------------------------------------------------------------
# Verificações no arquivo (evitam que o config normalize/omita algo)
# -----------------------------------------------------------------------------
if non_comment | grep -E '^[[:space:]]+ports:' >/dev/null; then
    fail "docker-compose.yml publica portas (use apenas expose)."
else
    ok "nenhuma porta publicada"
fi

if non_comment | grep -E '^[[:space:]]*env_file:' >/dev/null; then
    fail "docker-compose.yml usa env_file."
else
    ok "sem env_file"
fi

if non_comment | grep -E '^[[:space:]]*container_name:' >/dev/null; then
    fail "docker-compose.yml fixa container_name."
else
    ok "sem container_name fixo"
fi

if non_comment | grep -E '^name:' >/dev/null; then
    fail "docker-compose.yml fixa o nome do projeto."
else
    ok "sem nome de projeto fixo"
fi

if non_comment | grep -E '^[[:space:]]*-[[:space:]]*(\.:|\.\.?/)' >/dev/null; then
    fail "docker-compose.yml usa bind mount de código."
else
    ok "sem bind mount de código"
fi

if non_comment | grep -E '^[[:space:]]{2}(db|mysql|postgres|postgresql|mariadb):[[:space:]]*$' >/dev/null; then
    fail "docker-compose.yml contém serviço de banco."
else
    ok "sem serviço de banco"
fi

if non_comment | grep -E '^[[:space:]]+(APP_ENV|APP_DEBUG|DB_HOST):[[:space:]]*"?[A-Za-z0-9]' >/dev/null; then
    fail "docker-compose.yml contém valor literal de ambiente."
else
    ok "variáveis de ambiente vêm do Portainer/shell"
fi

# -----------------------------------------------------------------------------
# Config resolvido
# -----------------------------------------------------------------------------
if ! CONFIG_JSON=$(dc config --format json 2>/tmp/dados-prod-check.err); then
    cat /tmp/dados-prod-check.err >&2
    fail "docker compose config falhou."
    exit 1
fi

services=$(jq -r '.services | keys[]' <<<"$CONFIG_JSON")

for service in $services; do
    case "$service" in
        db | mysql | postgres | postgresql | mariadb)
            fail "serviço de banco na stack: ${service}"
            ;;
    esac
done

if jq -e '[.services[] | select((.ports // []) | length > 0)] | length > 0' <<<"$CONFIG_JSON" >/dev/null; then
    fail "config resolvido contém portas publicadas."
else
    ok "config sem portas publicadas"
fi

if jq -e '[.services[] | (.volumes // [])[] | select(.type == "bind")] | length > 0' <<<"$CONFIG_JSON" >/dev/null; then
    fail "config resolvido contém bind mount."
else
    ok "config sem bind mounts"
fi

if jq -e '.networks | has("db")' <<<"$CONFIG_JSON" >/dev/null; then
    fail "rede 'db' declarada."
else
    ok "sem rede db"
fi

if jq -e '[.services[] | (.networks // {}) | has("db")] | any' <<<"$CONFIG_JSON" >/dev/null; then
    fail "serviço conectado à rede 'db'."
fi

if jq -e '[.services[] | (.depends_on // {}) | has("db") or has("mysql") or has("postgres") or has("mariadb")] | any' <<<"$CONFIG_JSON" >/dev/null; then
    fail "serviço depende de banco da stack."
else
    ok "sem depends_on de banco"
fi

for service in app worker scheduler; do
    if jq -e --arg s "$service" '.services[$s].networks | has("web")' <<<"$CONFIG_JSON" >/dev/null; then
        fail "serviço ${service} está na rede web (somente o nginx deve estar)."
    fi
done

if jq -e '.networks.web.external == true' <<<"$CONFIG_JSON" >/dev/null; then
    ok "rede web é externa"
else
    fail "rede web não é externa."
fi

app_env=$(jq -r '.services.web.environment.APP_ENV // empty' <<<"$CONFIG_JSON")
case "$app_env" in
    dev | homolog | prod) ok "APP_ENV=${app_env}" ;;
    *) fail "APP_ENV inválido ou ausente: '${app_env}'." ;;
esac

db_host=$(jq -r '.services.web.environment.DB_HOST // empty' <<<"$CONFIG_JSON")
case "$db_host" in
    "" | db | mysql | postgres | postgresql | mariadb | localhost | 127.0.0.1 | app | web | worker | scheduler)
        fail "DB_HOST inválido: '${db_host}'. Use o domínio do banco externo."
        ;;
    *.*) ok "DB_HOST é domínio: ${db_host}" ;;
    *) fail "DB_HOST não parece um domínio: '${db_host}'." ;;
esac

for service in $services; do
    if [ "$db_host" = "$service" ]; then
        fail "DB_HOST aponta para o serviço Compose '${service}'."
    fi
done

for var in APP_KEY APP_URL DB_DATABASE DB_USERNAME DB_PASSWORD; do
    value=$(jq -r --arg var "$var" '.services.web.environment[$var] // empty' <<<"$CONFIG_JSON")
    if [ -z "$value" ]; then
        fail "${var} não definido no ambiente resolvido."
    fi
done

laravel_env=$(jq -r '.services.web.environment.LARAVEL_ENV // empty' <<<"$CONFIG_JSON")
case "$app_env" in
    dev) expected_laravel_env=local ;;
    *) expected_laravel_env=production ;;
esac
if [ "$laravel_env" = "$expected_laravel_env" ]; then
    ok "LARAVEL_ENV=${laravel_env} (mapeado de APP_ENV=${app_env})"
else
    fail "LARAVEL_ENV deve ser ${expected_laravel_env} quando APP_ENV=${app_env} (valor: '${laravel_env}')."
fi

app_debug=$(jq -r '.services.web.environment.APP_DEBUG // empty' <<<"$CONFIG_JSON")
if [ "$app_env" != "dev" ] && [ "$app_debug" != "false" ]; then
    fail "APP_DEBUG deve ser false em ${app_env} (valor atual: '${app_debug}')."
else
    ok "APP_DEBUG coerente com APP_ENV"
fi

run_seeders=$(jq -r '.services.web.environment.RUN_SEEDERS // empty' <<<"$CONFIG_JSON")
if [ "$app_env" != "dev" ] && [ "$run_seeders" = "true" ]; then
    fail "RUN_SEEDERS=true é permitido somente em dev (APP_ENV=${app_env})."
else
    ok "RUN_SEEDERS coerente"
fi

log_channel=$(jq -r '.services.web.environment.LOG_CHANNEL // empty' <<<"$CONFIG_JSON")
case "$log_channel" in
    stdout | stderr) ok "LOG_CHANNEL=${log_channel}" ;;
    *) fail "LOG_CHANNEL deve ser stdout ou stderr (valor: '${log_channel}')." ;;
esac

web_port=$(jq -r '.services.web.environment.WEB_PORT // empty' <<<"$CONFIG_JSON")
if [ "$web_port" = "8080" ]; then
    ok "WEB_PORT=8080 (coerente com docker/nginx/default.conf)"
else
    fail "WEB_PORT deve ser 8080 (nginx fixa a porta interna em 8080)."
fi

expected_alias="dados-${app_env}-web"
aliases=$(jq -r '.services.web.networks.web.aliases[]?' <<<"$CONFIG_JSON")
if grep -qx "$expected_alias" <<<"$aliases"; then
    ok "alias na rede web: ${expected_alias}"
else
    fail "alias '${expected_alias}' ausente na rede web."
fi

images=$(jq -r '[.services.app.image, .services.web.image, .services.worker.image, .services.scheduler.image] | unique | length' <<<"$CONFIG_JSON")
if [ "$images" = "1" ]; then
    ok "app/web/worker/scheduler usam a mesma imagem"
else
    fail "serviços da aplicação não usam a mesma imagem."
fi

for service in app web worker scheduler; do
    restart=$(jq -r --arg s "$service" '.services[$s].restart // empty' <<<"$CONFIG_JSON")
    if [ "$restart" != "unless-stopped" ]; then
        fail "serviço ${service} sem restart: unless-stopped."
    fi
    grace=$(jq -r --arg s "$service" '.services[$s].stop_grace_period // empty' <<<"$CONFIG_JSON")
    if [ -z "$grace" ]; then
        fail "serviço ${service} sem stop_grace_period."
    fi
done

for service in app web; do
    if ! jq -e --arg s "$service" '.services[$s].healthcheck != null' <<<"$CONFIG_JSON" >/dev/null; then
        fail "serviço ${service} sem healthcheck."
    fi
done

if [ "$FAILED" -ne 0 ]; then
    echo "[prod-check] FALHOU." >&2
    exit 1
fi

echo "[prod-check] OK: contrato de deploy validado."
