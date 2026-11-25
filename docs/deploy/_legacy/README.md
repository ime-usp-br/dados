# Legado - stack com MySQL embutido

`docker-compose.yml.in-stack-db.bak` é o snapshot do compose antigo, mantido
apenas para referência histórica e rollback. Ele NÃO faz parte do contrato de
deploy e NÃO deve ser usado pelo Portainer.

## O que mudou

O contrato atual proíbe banco dentro da stack da aplicação. O MySQL que existia
nesse compose (`mysql`, volume `mysql-data`, rede interna `dados`) foi removido
do `docker-compose.yml` canônico. O banco passa a ser externo, acessado por
domínio (`DB_HOST`) e gerenciado pela infraestrutura central do ambiente.

## Dados

Nenhum dado foi apagado por esta padronização. Se o stack antigo ainda estiver
em execução:

- NÃO execute `docker compose down -v` nem remova o volume `mysql-data`;
- faça backup antes de qualquer migração;
- importe o dump no banco central do ambiente;
- só depois desligue o stack antigo.

O procedimento de cutover está em `docs/deploy/README.md`.
