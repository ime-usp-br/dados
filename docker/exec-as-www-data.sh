#!/bin/sh
# -----------------------------------------------------------------------------
# Executa um comando no container da aplicação (serviço `app`) como www-data.
#
# Uso:
#   ./docker/exec-as-www-data.sh php artisan cache:clear
#   ./docker/exec-as-www-data.sh sh
# -----------------------------------------------------------------------------
set -eu

if [ "$#" -eq 0 ]; then
    echo "Erro: nenhum comando fornecido." >&2
    echo "Uso: $0 <comando> [args...]" >&2
    exit 1
fi

exec docker compose exec -u www-data app "$@"
