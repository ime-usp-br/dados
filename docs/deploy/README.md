# Deploy - Dados (dev, homologação e produção)

Este documento descreve o contrato de deploy da aplicação. A mesma stack roda
nos três ambientes; as diferenças ficam **somente** nas variáveis configuradas
no Portainer. O banco é externo e acessado por domínio. O Nginx Proxy Manager
(NPM) é o único ponto de exposição HTTP.

## 1. Arquitetura

```
Internet
  |
  v
Nginx Proxy Manager (TLS, HSTS, headers)
  |  rede externa `web`
  v
dados-<env>-web:8080  (container `web`, nginx)
  |  rede interna `default`
  v
app:9000              (container `app`, php-fpm + Laravel)
  |  DNS externo
  v
db-<env>.<dominio>:3306 (banco central do ambiente, fora da stack)
```

- `web`: nginx, único serviço na rede `web`, com alias
  `dados-<APP_ENV>-web`.
- `app`: php-fpm; não publica portas e não entra na rede `web`.
- `worker`: mesma imagem do `app`; sem portas, sem rede `web`, sem migrations
  e sem seeders.
- `scheduler`: mesma imagem do `app`; executa o cron do Laravel
  (`schedule:work`).
- `mysql`/`db`: **não existem** na stack de deploy.
- Rede `db`: **não existe**.
- Bind mount de código: **não existe** na stack de deploy.

## 2. Ambientes

| Item | dev | homologação | produção |
| --- | --- | --- | --- |
| Branch alvo | `main` | `main` | `main` |
| Stack no Portainer | `dados` (ou `dados-dev`) | `dados` (ou `dados-homolog`) | `dados` (ou `dados-prod`) |
| Compose | `docker-compose.yml` | `docker-compose.yml` | `docker-compose.yml` |
| Alias na rede `web` | `dados-dev-web` | `dados-homolog-web` | `dados-prod-web` |
| NPM -> origem | `http://dados-dev-web:8080` | `http://dados-homolog-web:8080` | `http://dados-prod-web:8080` |
| Domínio público | `dev.dados.ime.usp.br` (a confirmar) | `homolog.dados.ime.usp.br` (a confirmar) | `dados.ime.usp.br` |
| Banco (`DB_HOST`) | `db-dev.<dominio>` (não identificado) | `db-homolog.<dominio>` (não identificado) | `db.<dominio>` (não identificado) |
| `APP_ENV` | `dev` | `homolog` | `prod` |
| `LARAVEL_ENV` | `local` | `production` | `production` |
| `APP_DEBUG` | `true` | `false` | `false` |
| `RUN_SEEDERS` | `true` | `false` | `false` |
| `RUN_MIGRATIONS` | `true` | `true` | `true` |
| `WARM_CACHE` | `false` | `true` | `true` |

> **Não identificado:** os domínios reais de banco e os Proxy Hosts de dev e
> homologação não estão registrados no repositório. Confirme com a
> infraestrutura antes do primeiro deploy. Os valores acima são o formato
> esperado, não uma configuração pronta.

### Regra de branches

- A branch atual (`main`) é a branch alvo da infraestrutura.
- `main`/`master` é a referência estável; as demais são temporárias.
- Não existe `docs/deploy/BRANCHES.md` nem documento vivo de mapeamento.
- Se a produção atual estiver temporariamente em outra branch ou infra, ela
  **não** é alterada por este documento. O cutover está na seção 12.

## 3. Arquivos do contrato

| Arquivo | Papel |
| --- | --- |
| `docker-compose.yml` | Stack única da aplicação (dev/homolog/prod) |
| `docker-compose.test.yml` | Stack isolada de testes, com MySQL efêmero |
| `docker-compose.local.yml` | Overlay opcional local (porta em loopback) |
| `.env.example` | Contrato único de variáveis, copiável para o Portainer |
| `Makefile` | Operações locais padronizadas |
| `Dockerfile` | Build multi-stage (vendor, assets, runtime, test) |
| `docker/entrypoint.sh` | Entrypoint único por `CONTAINER_ROLE` |
| `docker/nginx/default.conf` | nginx interno (porta 8080) |
| `docker/php/www.conf` | php-fpm com `clear_env=no` |
| `scripts/wait-for-db.sh` | Espera o banco externo por domínio |
| `scripts/healthcheck.sh` | Valida o endpoint `/health` |
| `scripts/backup-db.sh` | Backup MySQL/MariaDB ou PostgreSQL |
| `scripts/restore-db.sh` | Restore com confirmação e checksum |
| `scripts/prod-check.sh` | Valida o contrato no compose resolvido |
| `docs/deploy/_legacy/` | Snapshot do compose antigo com MySQL embutido |

Não existem `docker-compose.db.yml`, serviço `db`, rede `db`,
`.env.dev`, `.env.homolog` ou `.env.prod`.

## 4. Variáveis

O `.env.example` é o contrato. As chaves são iguais nos três ambientes; somente
os valores mudam. No Portainer, cole o conteúdo no campo **Environment
variables** da stack; não crie `.env` no servidor. Para uso local via CLI,
`cp .env.example .env` é opcional e o `.env` é ignorado pelo Git.

### 4.1 Núcleo

| Variável | Obrigatória | Secreta | dev | homologação | produção | Observações |
| --- | --- | --- | --- | --- | --- | --- |
| `APP_ENV` | sim | não | `dev` | `homolog` | `prod` | Canônica para scripts/docs |
| `LARAVEL_ENV` | sim | não | `local` | `production` | `production` | Nativa do Laravel (`config/app.php`) |
| `APP_DEBUG` | sim | não | `true` | `false` | `false` | Nunca `true` fora de dev |
| `APP_KEY` | sim | sim | chave de dev | chave de homolog | chave de prod | `php artisan key:generate --show` |
| `APP_URL` | sim | não | `http://localhost:8080` | `https://homolog.dados.ime.usp.br` | `https://dados.ime.usp.br` | URL pública |
| `APP_NAME` | não | não | `Dados` | `Dados` | `Dados` | |
| `TZ` | não | não | `America/Sao_Paulo` | idem | idem | |
| `FORCE_HTTPS` | não | não | `false` | `true` | `true` | Força esquema HTTPS no Laravel |
| `WEB_PORT` | não | não | `8080` | `8080` | `8080` | Porta interna do nginx; não altere sem alterar a imagem |
| `CONTAINER_ROLE` | não | não | definido por serviço | idem | idem | `app`, `web`, `worker`, `scheduler` |
| `RUN_MIGRATIONS` | não | não | `true` | `true` | `true` | Somente no papel `app` |
| `RUN_SEEDERS` | não | não | `true` | `false` | `false` | Proibido em `prod` |
| `WARM_CACHE` | não | não | `false` | `true` | `true` | `view:cache` (não usa `config:cache`) |

### 4.2 Banco externo

| Variável | Obrigatória | Secreta | dev | homologação | produção | Observações |
| --- | --- | --- | --- | --- | --- | --- |
| `DB_CONNECTION` | sim | não | `mysql` | `mysql` | `mysql` | `mysql`/`mariadb` ou `pgsql`/`postgres` |
| `DB_HOST` | sim | não | `db-dev.<dominio>` | `db-homolog.<dominio>` | `db.<dominio>` | **Domínio DNS**, nunca serviço Compose |
| `DB_PORT` | sim | não | `3306` | `3306` | `3306` | Conforme o banco central |
| `DB_DATABASE` | sim | não | banco do projeto | idem | idem | Solicitar à infra |
| `DB_USERNAME` | sim | não | usuário do projeto | idem | idem | Solicitar à infra |
| `DB_PASSWORD` | sim | sim | senha do projeto | idem | idem | Nunca versionar |
| `DATABASE_URL` | não | sim | vazio | vazio | vazio | Opcional; se preenchido, tem precedência |
| `DB_WAIT_TIMEOUT` | não | não | `90` | `90` | `90` | Segundos de espera no boot |
| `DB_WAIT_INTERVAL` | não | não | `3` | `3` | `3` | Intervalo entre tentativas |
| `DB_ALLOW_LOCAL_HOST` | não | não | `false` | `false` | `false` | Só a stack de testes usa `true` |

Regras:

- `DB_HOST` não pode ser `db`, `mysql`, `postgres`, `mariadb`, `localhost`,
  `127.0.0.1`, `app`, `web`, `worker` ou `scheduler`.
- O banco não usa a rede `web` e não é exposto pelo NPM.
- A aplicação não tem `depends_on` de banco.
- O DNS do banco precisa resolver **dentro** do container da aplicação.
- A infraestrutura cria banco, usuário, permissões, DNS e backup central.

### 4.3 Logs, cache, fila e backup

| Variável | dev | homologação | produção | Observações |
| --- | --- | --- | --- | --- |
| `LOG_CHANNEL` | `stderr` | `stderr` | `stderr` | Logs em stdout/stderr |
| `LOG_LEVEL` | `debug` | `warning` | `warning` | |
| `CACHE_DRIVER` | `file` | `file` | `file` | |
| `SESSION_DRIVER` | `file` | `file` | `file` | |
| `QUEUE_CONNECTION` | `sync` | `sync` | `sync` | Worker mantido para filas futuras |
| `REDIS_URL` | vazio | vazio | vazio | Opcional |
| `PROJECT_NAME` | `dados` | `dados` | `dados` | Nome nos backups |
| `BACKUP_DIR` | `/var/www/backups` | idem | idem | Volume `backups` |
| `BACKUP_RETENTION_DAYS` | `7` | `7` | `7` | Retenção local do projeto |

### 4.4 E-mail, Senha Única, Replicado e integrações

| Variável | dev | homologação | produção | Observações |
| --- | --- | --- | --- | --- |
| `MAIL_MAILER` | `log` | `smtp` | `smtp` | Configure credenciais no Portainer |
| `MAIL_HOST` | `smtp.ime.usp.br` | idem | idem | |
| `MAIL_PORT` | `587` | idem | idem | |
| `MAIL_USERNAME`/`MAIL_PASSWORD` | vazio/`null` | credenciais | credenciais | Segredos |
| `SENHAUNICA_*` | conforme dev | conforme homolog | conforme prod | Segredos |
| `REPLICADO_*` | conforme ambiente | idem | idem | Banco corporativo somente leitura |
| `EXTERNAL_REPORT_*`, `API_ACESSO_TOKEN` | conforme ambiente | idem | idem | Segredos |

## 5. Portainer - checklist

1. Confirmar/criar a rede externa:
   ```bash
   docker network create web   # se ainda não existir
   ```
2. Criar a stack da aplicação usando o `docker-compose.yml` do repositório.
3. Configurar as variáveis no campo **Environment variables** da stack.
   Não criar `.env` no servidor.
4. Configurar `DB_HOST` com o domínio do banco daquele ambiente.
5. Configurar o Proxy Host no NPM (seção 6).
6. Validar o healthcheck:
   ```bash
   docker compose exec -T web scripts/healthcheck.sh
   ```
7. Rodar migrations (se `RUN_MIGRATIONS=true`, o boot já roda; para manual):
   ```bash
   docker compose exec -T app php artisan migrate --force
   ```
8. Fazer smoke test (`/health`, `/`, login quando aplicável).
9. Registrar stack, domínio, branch e imagem/tag usados no deploy.

## 6. Nginx Proxy Manager - checklist

Para cada ambiente, criar um **Proxy Host**:

- **Domain Names**
  - dev: `dev.dados.ime.usp.br` (a confirmar)
  - homologação: `homolog.dados.ime.usp.br` (a confirmar)
  - produção: `dados.ime.usp.br`
- **Scheme**: `http`
- **Forward Hostname / IP**: `dados-<APP_ENV>-web`
- **Forward Port**: `8080`
- **Block Common Exploits**: habilitado
- **Websockets Support**: habilitar se a aplicação usar WebSocket
- **SSL**: Let's Encrypt ou certificado da infra; forçar HTTPS
- **HSTS**: habilitado em homologação/produção
- **Advanced** (sugestão):
  ```nginx
  client_max_body_size 20m;
  proxy_read_timeout 300s;
  proxy_send_timeout 300s;
  proxy_connect_timeout 10s;
  proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
  proxy_set_header X-Forwarded-Proto $scheme;
  proxy_set_header X-Forwarded-Host $host;
  proxy_set_header X-Forwarded-Port $server_port;
  ```
- O NPM **não** expõe banco.
- Não apontar o Proxy Host para nome de container instável; use o alias
  `dados-<APP_ENV>-web`.
- O Laravel confia nos headers de proxy (`TrustProxies`).

## 7. Banco externo

### 7.1 Como solicitar banco/usuário à infraestrutura

Abra uma solicitação informando:

1. Projeto: `dados`.
2. Ambiente: `dev`, `homolog` ou `prod`.
3. Nome do banco desejado (sugestão: `dados`).
4. Usuário e permissões necessários no banco do projeto (DDL/DML no schema).
5. Domínio DNS do banco por ambiente.
6. Se o banco é MySQL/MariaDB ou PostgreSQL.
7. Backup central e retenção do ambiente.
8. Janela para criação/migração, se necessário.

A infraestrutura devolve host, porta, banco, usuário e senha. O projeto
configura somente esses valores no Portainer.

### 7.2 Validar a resolução do domínio dentro do container

```bash
docker compose exec -T app sh -c 'getent hosts "$DB_HOST"'
# ou
docker compose exec -T app php -r 'var_dump(gethostbyname(getenv("DB_HOST")));'
```

Se não resolver, a infraestrutura precisa fornecer DNS interno ou endereço
acessível. Não use `extra_hosts` em produção e não use o nome de um serviço
Compose.

### 7.3 Migrar do MySQL embutido (legado)

O compose antigo tinha um serviço `mysql` e o volume `mysql-data`. Antes de
desligá-lo:

1. Faça backup do banco antigo (não use `down -v`).
2. Solicite o banco central do ambiente à infraestrutura.
3. Importe o dump no banco central.
4. Valide dados e migrations.
5. Ajuste `DB_HOST`/credenciais no Portainer.
6. Faça o cutover descrito na seção 12.

O snapshot do compose antigo está em
`docs/deploy/_legacy/docker-compose.yml.in-stack-db.bak`.

## 8. Boot, migrations, seeders e cache

O entrypoint único (`docker/entrypoint.sh`) executa:

| Papel | Banco | Migrations | Seeders | Cache | Processo |
| --- | --- | --- | --- | --- | --- |
| `app` | espera | `RUN_MIGRATIONS=true` | `RUN_SEEDERS=true` e `APP_ENV=dev` | `WARM_CACHE=true` | `php-fpm` |
| `web` | não espera | não | não | não | `nginx` |
| `worker` | espera | não | não | não | `queue:work` |
| `scheduler` | espera | não | não | não | `schedule:work` |

- Migrations rodam somente no `app`; nunca no `worker` nem em todas as réplicas.
- `WARM_CACHE=true` executa `php artisan view:cache`; **não** usamos
  `config:cache` porque o pacote `uspdev/replicado` lê `getenv()` diretamente.
- O entrypoint falha com mensagem clara se o banco não responder no timeout.
- Logs da aplicação vão para `stderr`; nginx/php-fpm também logam em
  stdout/stderr.

## 9. Healthcheck

- nginx: `GET http://127.0.0.1:8080/health`
- app: conexão TCP em `127.0.0.1:9000` (php-fpm)
- Endpoint público: `/health` (JSON `{"status":"ok"}`)

Comandos:

```bash
make health
docker compose ps
docker compose exec -T web curl -fsS http://127.0.0.1:8080/health
```

## 10. Backup e restore

### 10.1 Backup do projeto

```bash
make backup-db
```

O script `scripts/backup-db.sh`:

- lê `DB_*` ou `DATABASE_URL`;
- valida a conexão antes de iniciar;
- gera `dados-<env>-<db>-YYYYmmdd-HHMMSS.sql.gz`;
- gera `.sha256`;
- aplica `BACKUP_RETENTION_DAYS`;
- usa `MYSQL_PWD`/`PGPASSWORD` (senha nunca em argumento);
- não imprime credenciais.

O arquivo fica no volume `backups` em `/var/www/backups`. Para copiar ao host:

```bash
docker compose cp app:/var/www/backups/arquivo.sql.gz .
docker compose cp app:/var/www/backups/arquivo.sql.gz.sha256 .
```

Também é possível rodar o script no host, desde que `mysqldump`/`mysql` ou
`pg_dump`/`psql` estejam instalados:

```bash
BACKUP_DIR=backups APP_ENV=dev DB_HOST=db-dev.exemplo DB_DATABASE=dados DB_USERNAME=dados DB_PASSWORD=... scripts/backup-db.sh
```

### 10.2 Restore

```bash
# copie o arquivo para o volume backups do container app
docker compose cp arquivo.sql.gz app:/var/www/backups/
make restore-db FILE=/var/www/backups/arquivo.sql.gz
```

Em produção (a stack já tem `APP_ENV=prod`; a flag é obrigatória):

```bash
make restore-db FILE=/var/www/backups/arquivo.sql.gz RESTORE_ARGS=--confirm-prod
```

O restore:

- valida existência, extensão e checksum;
- avisa que a operação é destrutiva;
- exige confirmação digitando `RESTORE`;
- em `APP_ENV=prod`, exige também `--confirm-prod`;
- não apaga o backup após o restore.

### 10.3 Política, RPO e RTO

- O backup do projeto **complementa** o backup central da infraestrutura; não
  substitui.
- Retenção local padrão: 7 dias (`BACKUP_RETENTION_DAYS`).
- RPO esperado do projeto: até 24 horas (backup diário) **desde que** o
  agendamento externo exista; o backup central da infraestrutura é a referência
  para RPO/RTO oficiais.
- RTO esperado: 1 a 2 horas para restore + validação, dependendo do tamanho do
  banco e da janela da infraestrutura.
- Teste de restore: pelo menos uma vez por semestre, em ambiente de homologação
  ou banco descartável, restaurando o dump mais recente e validando migrations,
  login e smoke test.

## 11. Segredos e rotação

- Segredos ficam no Portainer (por enquanto).
- Não versionar `.env`, dumps, tokens ou connection strings completas.
- Para rotacionar: gerar novo valor, atualizar a variável na stack, reiniciar
  os serviços e revogar o valor antigo na origem.
- A estrutura de nomes permite migrar para um secret manager no futuro sem
  renomear variáveis.

## 12. Branches, produção temporária e cutover

- Branch alvo: `main` (branch atual).
- A produção atual observada neste host ainda usa o stack antigo com MySQL
  embutido. Ela **não foi alterada** por esta padronização.
- Cutover planejado (quando autorizado):
  1. Backup do MySQL antigo e validação do dump.
  2. Solicitação/criação do banco central e DNS do ambiente.
  3. Importação do dump no banco central.
  4. Deploy da nova stack no Portainer com `DB_HOST` do banco central, usando
     um nome temporário (ex.: `dados-novo`) para não sobrescrever o stack
     antigo.
  5. Validação de healthcheck, migrations e smoke test.
  6. Ajuste do Proxy Host no NPM para `dados-prod-web:8080`.
  7. Manter o stack antigo parado (não removido) para rollback.
  8. Após a janela de estabilidade, desativar o stack antigo e o volume antigo
     com backup preservado.
- Rollback: reativar o stack/NPM antigos e restaurar o dump se necessário.
- Enquanto o cutover não ocorrer, a produção antiga é tratada como
  **temporária**, não como produção canônica.

## 13. Stack de testes

```bash
make test
# equivalente a:
docker compose -p dados-test -f docker-compose.test.yml run --rm --build app
```

- Projeto Compose separado (`dados-test`).
- MySQL efêmero (`mysql-test`), sem volume.
- Sem rede `web`, sem portas publicadas.
- Não toca no banco central.
- É a única exceção ao princípio de banco externo.

## 14. Troubleshooting

| Sintoma | Causa provável | Ação |
| --- | --- | --- |
| `APP_KEY não definida` | variável ausente no Portainer | configurar `APP_KEY` |
| `timeout aguardando ...` | DNS/firewall/credenciais | validar `getent hosts`, firewall e credenciais |
| `DB_HOST inválido` | host é serviço Compose | usar o domínio do banco externo |
| `502 Bad Gateway` no NPM | alias/rede ou `app` unhealthy | validar `dados-<env>-web`, rede `web` e healthcheck |
| migrations falham | banco central sem schema/permissão | solicitar permissões à infra |
| `Permission denied` em storage | volume/permissões | recriar volume ou ajustar ownership para `www-data` |
| `/health` 404/500 | nginx/app ou rota | validar `curl` interno e logs |
| backup falha | cliente do banco ausente | usar a imagem da aplicação ou instalar cliente no host |
| NPM não encontra container | alias errado | conferir `docker network inspect web` |
| `make test` falha ao criar rede | pools de rede do Docker esgotados | liberar redes não usadas ou usar um override local com sub-rede explícita |
| seeders falham em dev | `REPLICADO_*` ausente | configurar o Replicado ou usar `RUN_SEEDERS=false` |
| `make up` falha por `DB_HOST=mysql` ou `LARAVEL_ENV` ausente | `.env` local legado | regenerar o `.env` a partir de `.env.example`, apontando para o banco externo |

## 15. Validação do contrato

```bash
make config ENV_FILE=.env.example
make config-test
make prod-check
docker compose -f docker-compose.yml config
docker compose -f docker-compose.test.yml config
```

`make prod-check` requer `docker compose` e `jq`, e verifica:

- ausência de serviço de banco, rede `db`, `ports`, bind mount de código e
  `env_file`;
- `DB_HOST` como domínio, fora da lista proibida;
- `web` externa, alias `dados-<env>-web`, mesma imagem para os serviços;
- `restart`, `stop_grace_period` e healthchecks;
- `APP_ENV`/`APP_DEBUG`/`RUN_SEEDERS` coerentes.

## 16. O que é manual

- Criação/gestão das stacks no Portainer.
- Proxy Hosts, TLS, HSTS e WebSocket no NPM.
- DNS público e DNS interno do banco.
- Criação de banco, usuário, permissões e backup central na infraestrutura.
- Segredos no Portainer.
- Monitoramento e alertas.
- Janela e execução do cutover da produção temporária.

## 17. Não identificado

Não foi possível determinar com segurança, a partir do repositório:

- os domínios DNS reais dos bancos de dev, homologação e produção;
- os Proxy Hosts/DNS públicos definitivos de dev e homologação;
- se a produção atual está na branch `main` ou em uma branch/infra
  temporária (o stack em execução neste host ainda usa o compose antigo com
  MySQL embutido);
- a política oficial de RPO/RTO e retenção do backup central da
  infraestrutura.

Esses itens devem ser confirmados com a infraestrutura antes do primeiro
deploy/cutover. Os valores neste documento são placeholders ou suposições
seguras, não configuração pronta.
