#!/bin/sh
# =============================================================================
# Normalização comum das variáveis de banco (usado pelos scripts de operação).
# =============================================================================
# Aceita DB_* (preferencial) ou DATABASE_URL. Nunca imprime credenciais.
# =============================================================================

db_env_load() {
    if [ -z "${DB_HOST:-}" ] && [ -n "${DATABASE_URL:-}" ]; then
        if ! command -v php >/dev/null 2>&1; then
            echo "[db] ERRO: php é necessário para interpretar DATABASE_URL." >&2
            return 1
        fi

        _db_env_parsed=$(php -r '
            $u = parse_url(getenv("DATABASE_URL"));
            if ($u === false || empty($u["host"])) {
                exit(1);
            }
            $scheme = strtolower($u["scheme"] ?? "mysql");
            $map = [
                "mysql" => "mysql",
                "mariadb" => "mysql",
                "postgres" => "pgsql",
                "postgresql" => "pgsql",
            ];
            $driver = $map[$scheme] ?? $scheme;
            $defaultPort = $driver === "pgsql" ? 5432 : 3306;
            $parts = [
                "DB_CONNECTION" => $driver,
                "DB_HOST" => $u["host"],
                "DB_PORT" => (string) ($u["port"] ?? $defaultPort),
                "DB_DATABASE" => urldecode(ltrim($u["path"] ?? "", "/")),
                "DB_USERNAME" => urldecode($u["user"] ?? ""),
                "DB_PASSWORD" => urldecode($u["pass"] ?? ""),
            ];
            foreach ($parts as $key => $value) {
                echo $key, "=", escapeshellarg($value), "\n";
            }
        ') || {
            echo "[db] ERRO: DATABASE_URL inválida." >&2
            return 1
        }

        eval "$_db_env_parsed"
        export DB_CONNECTION DB_HOST DB_PORT DB_DATABASE DB_USERNAME DB_PASSWORD
    fi

    DB_DATABASE="${DB_DATABASE:-${DB_NAME:-}}"
    DB_USERNAME="${DB_USERNAME:-${DB_USER:-}}"
    DB_PASSWORD="${DB_PASSWORD:-${DB_PASS:-}}"

    case "${DB_CONNECTION:-mysql}" in
        mariadb) DB_CONNECTION="mysql" ;;
        postgres | postgresql) DB_CONNECTION="pgsql" ;;
    esac

    export DB_CONNECTION DB_DATABASE DB_USERNAME DB_PASSWORD
}

db_env_require() {
    for _db_env_var in DB_CONNECTION DB_HOST DB_PORT DB_DATABASE DB_USERNAME DB_PASSWORD; do
        eval "_db_env_value=\${${_db_env_var}:-}"
        if [ -z "$_db_env_value" ]; then
            echo "[db] ERRO: ${_db_env_var} não definido." >&2
            return 1
        fi
    done
}

db_env_check_host() {
    case "${DB_HOST:-}" in
        db | mysql | postgres | postgresql | mariadb | localhost | 127.0.0.1 | app | web | worker | scheduler)
            if [ "${DB_ALLOW_LOCAL_HOST:-false}" != "true" ]; then
                echo "[db] ERRO: DB_HOST='${DB_HOST}' não é permitido. Use o domínio do banco externo." >&2
                return 1
            fi
            ;;
    esac
}
