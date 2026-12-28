FROM node:24-bookworm-slim AS node
WORKDIR /app
COPY package*.json ./
COPY sdk/ ./sdk/
RUN npm ci --ignore-scripts --no-fund --no-audit && npm run build && npm prune --omit=dev --ignore-scripts --no-fund --no-audit

FROM python:3.12-slim-bookworm
WORKDIR /app
COPY max-platforms.lock .
RUN python -m pip install --no-cache-dir --require-hashes --only-binary=:all: -r max-platforms.lock
COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /app /app
COPY vendor/ vendor/
COPY tricore/ tricore/
COPY runtime/ runtime/
COPY gateway/ gateway/
COPY mcp/ mcp/
ENV GLOM_CONTAINER=1 GLOM_HOME=/data GLOM_PYTHON=/usr/local/bin/python PYTHONDONTWRITEBYTECODE=1
RUN useradd --uid 10001 --create-home glom && mkdir /data && chown glom /data && chmod 700 /data
USER glom
RUN node vendor/verify.cjs && node --test tricore/test/*.test.cjs gateway/*.test.mjs runtime/*.test.mjs mcp/*.test.mjs && python -m unittest discover -s tricore/test
CMD ["node", "gateway/host.mjs"]
