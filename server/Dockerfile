FROM node:24-alpine
WORKDIR /app
RUN mkdir -p /app/data && chown node:node /app/data
COPY --chown=node:node server.mjs oauth.mjs catalog.mjs delete-account.html delete-account.js privacy.mjs privacy.html review-account.mjs .
USER node
EXPOSE 8080
ENV MATBOD_DATABASE=/app/data/matbod.sqlite
CMD ["node", "server.mjs"]
