# syntax=docker/dockerfile:1

# ---- Stage 1: build the web interface -------------------------------------
FROM node:24-alpine AS build
WORKDIR /app

# The fax dialplan test writes its post script, runs it under bash and lets it
# post to a local listener with curl. The script itself runs on the switch
# (`System(/etc/asterisk/fax-post.sh ...)`), not in this image, so these two
# packages belong to the build stage only. Without them the test skips itself and
# the build would vouch for 91 of 92 tests instead of all of them.
RUN apk add --no-cache bash curl

COPY package.json ./
RUN npm install --no-audit --no-fund

# The suite runs here, in the build, and not only in CI. Coolify builds whatever
# reaches main and this instance's panel is reachable only from the LAN, so the
# Tests workflow cannot gate the build from GitHub's side; a red suite has to
# fail the build itself. A failing test stops this stage, no image is produced and
# the previous container keeps serving. The test stage is discarded, so neither
# test/ nor the dev dependencies end up in the runtime image.
#
# The suite runs with an empty environment, not the build's. Coolify passes the
# application's variables into the build, so a deployment setting is visible to
# `npm test` here and can change a test's outcome: TRUST_PROXY=1 from the live app
# once turned the startup line the lockout test asserts into "1 hop" and failed a
# build the code itself did not break. The same would happen to any future
# build-time variable.
# `env -i` with a fixed PATH keeps the toolchain (node and npm live in
# /usr/local/bin) and nothing else, so the tests see the defaults they assert
# rather than whatever this deployment happens to set.
COPY server ./server
COPY test ./test
RUN env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    HOME=/root TMPDIR=/tmp \
    npm test

COPY web ./web
RUN npm run build

# ---- Stage 2: runtime ----------------------------------------------------
FROM node:24-alpine AS runtime
WORKDIR /app
ENV NODE_ENV=production \
    PORT=8080 \
    HOST=0.0.0.0 \
    DATA_DIR=/data

# ffmpeg converts uploaded hold music from any format to the 8 kHz mono WAV
# Asterisk plays. The runtime user only needs to execute it.
RUN apk add --no-cache ffmpeg

COPY package.json ./
RUN npm install --omit=dev --no-audit --no-fund && npm cache clean --force

COPY server ./server
COPY --from=build /app/web/dist ./web/dist

# Unprivileged runtime, persistent volume for the database. The stock Asterisk
# music-on-hold path is owned by the runtime user so a volume can be mounted
# there and receive the generated audio.
RUN mkdir -p /data /var/lib/asterisk/moh && chown -R node:node /app /data /var/lib/asterisk
USER node
VOLUME ["/data"]

EXPOSE 8080

# The commit this image was built from, so a release can name the build without
# being told (`docker image inspect --format '{{index .Config.Labels
# "org.opencontainers.image.revision"}}'`). It is declarative: it records what the
# build was told, which is why the build passes the real sha.
#   docker build --build-arg SOURCE_COMMIT=$(git rev-parse HEAD) -t …
# Declared after the COPY/RUN layers so a new commit only re-labels the image
# instead of rebuilding the dependency install and the web bundle.
ARG SOURCE_COMMIT=
LABEL org.opencontainers.image.revision=$SOURCE_COMMIT

HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:8080/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "server/index.js"]
