# Imagen de producción — multi-stage. Dokploy ejecuta desde la raíz del repo:
#   docker build -f Dockerfile .
#
# Builder: misma base que Dockerfile.dev (Elixir 1.20.4 / OTP 29 / Trixie).
# Runtime: debian slim con solo las librerías nativas que el release necesita
# (bcrypt_elixir → libstdc++; TLS contra SES → openssl + ca-certificates, ver
# la nota de runtime.exs sobre cacerts_get() en imágenes minimalistas).

# ------------------------------------------------------------------------------
# Stage 1: build
# ------------------------------------------------------------------------------
FROM hexpm/elixir:1.20.4-erlang-29.0.6-debian-trixie-20260824 AS builder

RUN apt-get update -y \
    && apt-get install -y --no-install-recommends build-essential ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app

ENV MIX_ENV=prod \
    LANG=C.UTF-8

RUN mix local.hex --force && mix local.rebar --force

# deps con caché de capas: solo se re-descargan si cambia mix.exs/mix.lock
COPY mix.exs mix.lock ./
RUN mix deps.get --only prod

# config compile-time antes de compilar deps (runtime.exs va después: no
# forma parte de la compilación)
RUN mkdir config
COPY config/config.exs config/prod.exs config/
RUN mix deps.compile

COPY priv priv
COPY lib lib
RUN mix compile

# assets: assets.setup descarga los binarios esbuild/tailwind (necesita curl)
# y assets.deploy compila+minifica y genera cache_manifest con phx.digest
COPY assets assets
RUN mix assets.setup && mix assets.deploy

# cambios en runtime.exs no requieren recompilar el proyecto
COPY config/runtime.exs config/

RUN mix release

# ------------------------------------------------------------------------------
# Stage 2: runtime
# ------------------------------------------------------------------------------
FROM debian:trixie-slim AS runtime

RUN apt-get update -y \
    && apt-get install -y --no-install-recommends \
      libstdc++6 \
      openssl \
      libncurses6 \
      ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --home /app app

WORKDIR /app

# El contenedor siempre es un servidor: runtime.exs solo activa
# `server: true` cuando PHX_SERVER está presente.
ENV PHX_SERVER=true
# UTF-8 obligatorio: sin locale, la VM arranca en latin1 y rompe acentos.
ENV LANG=C.UTF-8 LC_ALL=C.UTF-8

COPY --from=builder --chown=app:app /app/_build/prod/rel/quien_es_mi_amigo_invisible ./

USER app

EXPOSE 4000

# Migraciones antes de arrancar: Dokploy no tiene hook post-deploy para mix,
# así que el contenedor migra y luego levanta el endpoint (idempotente).
CMD ["sh", "-c", "bin/quien_es_mi_amigo_invisible eval \"QuienEsMiAmigoInvisible.Release.migrate()\" && exec bin/quien_es_mi_amigo_invisible start"]
