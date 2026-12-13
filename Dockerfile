FROM node:24.24.0-bookworm-slim@sha256:115c0283a4266dd3efe6c0cd3841738842d8fd66fb8b4fd2eebbaee2ff7d27b8 AS node-base

FROM node-base AS build

WORKDIR /app

RUN corepack enable

COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
RUN pnpm install --frozen-lockfile

COPY tsconfig.json tsconfig.build.json ./
COPY src ./src
RUN pnpm build
RUN pnpm prune --prod

FROM node-base AS runtime

# Bookworm security updates not yet present in the pinned base.
RUN apt-get update \
    && apt-get install -y --no-install-recommends --no-remove --only-upgrade \
        bsdutils libblkid1 libc-bin libc6 libmount1 libpam-modules libpam-modules-bin \
        libpam-runtime libpam0g libsmartcols1 libuuid1 libzstd1 mount util-linux \
        util-linux-extra zlib1g \
    && rm -rf /var/lib/apt/lists/*

# Preserve the base image's license material when removing unused package managers.
RUN mkdir -p /usr/local/share/licenses \
    && cp /usr/local/lib/node_modules/npm/LICENSE /usr/local/share/licenses/npm-LICENSE \
    && cp /usr/local/lib/node_modules/corepack/LICENSE.md /usr/local/share/licenses/corepack-LICENSE.md \
    && cp "/opt/yarn-v${YARN_VERSION}/LICENSE" /usr/local/share/licenses/yarn-LICENSE \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/corepack \
        "/opt/yarn-v${YARN_VERSION}" \
    && rm -f /usr/local/bin/npm /usr/local/bin/npx /usr/local/bin/corepack \
        /usr/local/bin/yarn /usr/local/bin/yarnpkg

ENV NODE_ENV=production

WORKDIR /app

COPY --from=build --chown=node:node /app/package.json ./package.json
COPY --from=build --chown=node:node /app/node_modules ./node_modules
COPY --from=build --chown=node:node /app/dist ./dist
COPY --chown=node:node drizzle ./drizzle
COPY --chown=node:node LICENSE THIRD_PARTY_LICENSES.md ./

USER node

CMD ["node", "dist/index.js"]
