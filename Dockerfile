# syntax=docker/dockerfile:1

# =============================================================================
# Dados - imagem de runtime (Laravel 10 + PHP 8.2-fpm + nginx)
# =============================================================================
# A mesma imagem atende app, web (nginx), worker e scheduler. O papel de cada
# container é definido por CONTAINER_ROLE no docker-compose.yml.
#
# Estágios:
#   vendor  -> dependências PHP de produção (sem dev)
#   assets  -> build do Vite
#   runtime -> imagem final, sem Node, sem dependências de dev
#   test    -> runtime + dependências de desenvolvimento (somente testes)
# =============================================================================

# -----------------------------------------------------------------------------
# Dependências PHP de produção
# -----------------------------------------------------------------------------
FROM composer:2.6.6 AS vendor

WORKDIR /app

COPY composer.json composer.lock ./

RUN composer install \
        --no-dev \
        --no-interaction \
        --no-progress \
        --prefer-dist \
        --no-scripts \
        --no-autoloader \
        --ignore-platform-req=ext-pdo_dblib

# -----------------------------------------------------------------------------
# Dependências de desenvolvimento (usadas apenas pelo alvo de testes)
# -----------------------------------------------------------------------------
FROM composer:2.6.6 AS vendor-dev

WORKDIR /app

COPY composer.json composer.lock ./

RUN composer install \
        --no-interaction \
        --no-progress \
        --prefer-dist \
        --no-scripts \
        --no-autoloader \
        --ignore-platform-req=ext-pdo_dblib

# -----------------------------------------------------------------------------
# Assets (Vite)
# -----------------------------------------------------------------------------
FROM node:18-alpine AS assets

WORKDIR /app

COPY package.json package-lock.json ./

RUN npm ci

COPY vite.config.js ./
COPY resources ./resources
COPY public ./public

RUN npm run build

# -----------------------------------------------------------------------------
# Runtime
# -----------------------------------------------------------------------------
FROM php:8.2-fpm AS runtime

ARG DEBIAN_FRONTEND=noninteractive

ENV TZ=America/Sao_Paulo \
    COMPOSER_ALLOW_SUPERUSER=1

# Bibliotecas de runtime, cliente de banco para backup/restore, nginx e curl
# para healthcheck. Os pacotes -dev são removidos no mesmo layer após compilar
# as extensões.
RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        nginx \
        tzdata \
        zip \
        unzip \
        libpng-dev \
        libonig-dev \
        libxml2-dev \
        libsqlite3-dev \
        libzip-dev \
        libfreetype6-dev \
        libjpeg62-turbo-dev \
        freetds-dev \
        freetds-common \
        libsybdb5 \
        libpq-dev \
        libpq5 \
        default-mysql-client \
        postgresql-client \
    && docker-php-ext-configure gd --with-freetype --with-jpeg \
    && docker-php-ext-install -j"$(nproc)" \
        gd \
        pdo_mysql \
        pdo_pgsql \
        pdo_sqlite \
        mbstring \
        exif \
        pcntl \
        bcmath \
        zip \
    && ln -s /usr/lib/x86_64-linux-gnu/libsybdb.so /usr/lib/libsybdb.so \
    && SYBASE=/usr docker-php-ext-install pdo_dblib \
    && apt-get purge -y \
        libpng-dev \
        libonig-dev \
        libxml2-dev \
        libsqlite3-dev \
        libzip-dev \
        libfreetype6-dev \
        libjpeg62-turbo-dev \
        freetds-dev \
        libpq-dev \
        unzip \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# Composer é necessário apenas no build (dump-autoload). Não fica como
# dependência de runtime da aplicação.
COPY --from=composer:2.6.6 /usr/bin/composer /usr/bin/composer

WORKDIR /var/www

# Código da aplicação, dependências de produção e assets compilados.
COPY . /var/www
COPY --from=vendor /app/vendor /var/www/vendor
COPY --from=assets /app/public/build /var/www/public/build

# Configuracoes de runtime (nginx e php-fpm) embutidas na imagem.
COPY docker/nginx/nginx.conf /etc/nginx/nginx.conf
COPY docker/nginx/default.conf /etc/nginx/conf.d/default.conf
COPY docker/php/www.conf /usr/local/etc/php-fpm.d/www.conf
COPY docker/php/local.ini /usr/local/etc/php/conf.d/local.ini

# APP_KEY temporária apenas para os scripts de pós-instalação do Composer
# (package:discover / vendor:publish). Não é persistida na imagem.
RUN mkdir -p \
        storage/app/public \
        storage/framework/cache/data \
        storage/framework/sessions \
        storage/framework/testing \
        storage/framework/views \
        storage/logs \
        bootstrap/cache \
        backups \
    && APP_KEY=base64:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA= \
        composer dump-autoload --no-dev --optimize --classmap-authoritative \
    && ln -sfn /var/www/storage/app/public /var/www/public/storage \
    && chmod +x docker/*.sh scripts/*.sh \
    && chown -R www-data:www-data storage bootstrap/cache backups \
    && rm -f /usr/bin/composer

# nginx roda como usuário não-root em porta alta. Estes diretórios precisam
# ser graváveis pelo www-data porque o master não é root.
RUN mkdir -p /var/cache/nginx /var/lib/nginx /var/log/nginx \
    && chown -R www-data:www-data /var/cache/nginx /var/lib/nginx /var/log/nginx

EXPOSE 8080 9000

USER www-data

ENTRYPOINT ["/var/www/docker/entrypoint.sh"]
CMD []

# -----------------------------------------------------------------------------
# Alvo de testes: runtime + dependências de desenvolvimento.
# Usado somente por docker-compose.test.yml; nunca pelo deploy.
# -----------------------------------------------------------------------------
FROM runtime AS test

USER root

COPY --from=composer:2.6.6 /usr/bin/composer /usr/bin/composer
COPY --from=vendor-dev /app/vendor /var/www/vendor

RUN composer dump-autoload --optimize \
    && chown -R www-data:www-data /var/www/vendor \
    && rm -f /usr/bin/composer

USER www-data

ENTRYPOINT ["/var/www/docker/entrypoint.sh"]
CMD []
