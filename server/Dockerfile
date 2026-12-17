# syntax=docker/dockerfile:1
FROM node:24-alpine
WORKDIR /app
RUN apk add --no-cache imagemagick imagemagick-jpeg imagemagick-webp
RUN mkdir -p /app/data && chown node:node /app/data
COPY package.json package-lock.json ./
RUN --mount=type=cache,target=/root/.npm \
    npm ci --omit=dev --ignore-scripts --no-audit --no-fund
COPY --chown=node:node server.mjs oauth.mjs catalog.mjs images.mjs invitations.mjs image-admin.mjs delete-account.html delete-account.js privacy.mjs privacy.html review-account.mjs .
USER node
EXPOSE 8080
ENV MATBOD_DATABASE=/app/data/matbod.sqlite
CMD ["node", "server.mjs"]
