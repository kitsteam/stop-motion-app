ARG NODE_VERSION=24.24.0
ARG ALPINE_VERSION=3.24
ARG PNPM_VERSION=12.25.1
ARG NGINX_IMAGE=nginx/nginx-unprivileged:1.31.10-alpine3.24-slim

FROM node:${NODE_VERSION}-alpine${ALPINE_VERSION} AS base

ENV APP_PATH=/home/node/app
WORKDIR $APP_PATH

RUN corepack enable \
 && chown node:node $APP_PATH

USER node

ARG PNPM_VERSION
RUN corepack prepare pnpm@${PNPM_VERSION} --activate


FROM base AS builder

COPY --chown=node:node package.json pnpm-lock.yaml pnpm-workspace.yaml ./
RUN pnpm install --frozen-lockfile

COPY --chown=node:node src ./src
COPY --chown=node:node public ./public
COPY --chown=node:node scripts/generate-notices.mjs ./scripts/generate-notices.mjs
COPY --chown=node:node NOTICES.txt ./
COPY --chown=node:node index.html eslint.config.js tsconfig.json tsconfig.app.json tsconfig.node.json vite.config.ts vitest.config.ts ./
RUN pnpm run build \
 && (pnpm run generate:notices \
       || echo "WARNING: NOTICES regeneration failed; shipping committed backup")

# The frontend is deployed as a bundle, so the image contains no package.json
# of its packages and the SBOM scanner misses them. pnpm writes the app and its
# runtime dependencies to a CycloneDX file, which the scanner reads from the
# image.
# pnpm 12 writes each author with the email address, such as
# "Jane Doe <jane@example.com>". The jq filter removes the addresses from every
# string except links and package IDs, and exits with an error when one
# remains, so the build fails instead of shipping an address. jq exists in this
# stage only.
USER root
RUN apk add --no-cache jq
USER node
COPY --chown=node:node .github/scripts/sbom/strip-emails.jq /home/node/strip-emails.jq
RUN pnpm sbom --prod --sbom-format cyclonedx --sbom-type application \
  --out /home/node/stop-motion-app.raw.cdx.json \
 && jq -f /home/node/strip-emails.jq /home/node/stop-motion-app.raw.cdx.json \
  > /home/node/stop-motion-app.cdx.json \
 && rm /home/node/stop-motion-app.raw.cdx.json


FROM base AS development

COPY --chown=node:node package.json pnpm-lock.yaml pnpm-workspace.yaml ./
RUN pnpm install --frozen-lockfile


FROM ${NGINX_IMAGE} AS production

# zlib, OpenSSL and BusyBox are upgraded because the base image can contain
# the releases before their security fixes.
# The base image runs as the nginx user, and apk needs root.
# USER takes the numeric UID 101 of nginx: with runAsNonRoot, Kubernetes
# refuses to start an image whose user is a name, because it cannot check
# that the name maps to a UID other than 0.
USER root
RUN apk upgrade --no-cache zlib libssl3 libcrypto3 busybox busybox-binsh ssl_client
USER 101

COPY config/nginx/default.conf /etc/nginx/conf.d/default.conf
COPY --from=builder --chown=nginx:nginx /home/node/app/dist /usr/share/nginx/html
COPY --from=builder /home/node/stop-motion-app.cdx.json /usr/share/stopclip/
COPY --chown=nginx:nginx LICENSE /usr/share/nginx/html/
COPY --from=builder --chown=nginx:nginx /home/node/app/NOTICES.txt /usr/share/nginx/html/

CMD ["nginx", "-g", "daemon off;"]
