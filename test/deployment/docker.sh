#!/usr/bin/env bash
set -euo pipefail
umask 077

# Run on a disposable Docker Engine/CI runner. This never reads the repository's .env.
production_image=${1:?Supply a locally built production WEFT image}
# Use the fixture settings for interpolation and project selection in Compose and deploy.sh.
unset WEFT_IMAGE DATABASE_NAME DATABASE_USER DATABASE_PASSWORD DATABASE_PORT DATABASE_SSL \
  DISCORD_TOKEN DISCORD_APPLICATION_ID DISCORD_GUILD_ID HEALTH_PORT LOG_LEVEL
unset COMPOSE_FILE COMPOSE_PROJECT_NAME COMPOSE_ENV_FILES COMPOSE_PROFILES \
  COMPOSE_REMOVE_ORPHANS COMPOSE_IGNORE_ORPHANS COMPOSE_COMPATIBILITY
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
project=weft-deploy-test-${tmp##*.}
project=${project,,}
first=$project:initial
next=$project:next
legacy_source=$project:legacy-v090
legacy_target=$project:legacy-v010
registry=''
registry_network=$project-registry
remote_tag=''
remote_digest=''
cd -- "$tmp"

compose() { docker compose --env-file "$tmp/test.conf" -p "$project" "$@"; }
finish() {
  local status=$?
  if (( status != 0 )); then
    cat "$tmp/deployment.log" 2>/dev/null || true
    compose ps -a || true
  fi
  compose down -v --timeout 5 >/dev/null 2>&1 || true
  for image in "$first" "$next" "$legacy_source" "$legacy_target" "$remote_tag" "$remote_digest"; do
    if [[ -n $image ]]; then docker image rm "$image" >/dev/null 2>&1 || true; fi
  done
  if [[ -n $registry ]]; then docker rm -fv "$registry" >/dev/null 2>&1 || true; fi
  docker network rm "$registry_network" >/dev/null 2>&1 || true
  rm -rf -- "$tmp"
  exit "$status"
}
trap finish EXIT

cp "$root/deploy.sh" "$root/compose.yaml" "$root/compose.build.yaml" .
cat > test.conf <<'EOF'
DATABASE_NAME=weft_deploy_test
DATABASE_USER=weft_deploy_role
DATABASE_PASSWORD='disposable-$test-password'
DISCORD_TOKEN=fixture-ok
DISCORD_APPLICATION_ID=123456789012345678
EOF

# Verify normalized models with fabricated settings only. Never print the model.
for mode in default tag digest source; do
  case $mode in
    default) expected=ghcr.io/cludewn/weft:v$(node -p 'require(process.argv[1]).version' "$root/package.json") ;;
    tag) expected=example.invalid/weft:v0.1.2; export WEFT_IMAGE=$expected ;;
    digest) expected=example.invalid/weft@sha256:$(printf 'a%.0s' {1..64}); export WEFT_IMAGE=$expected ;;
    source) export WEFT_IMAGE=example.invalid/unavailable:v0.1.2 ;;
  esac
  if [[ $mode == source ]]; then files=(-f compose.yaml -f compose.build.yaml); else files=(-f compose.yaml); fi
  # shellcheck disable=SC2016 # The fragment is JavaScript.
  compose "${files[@]}" config --format json | node --input-type=module -e '
    import assert from "node:assert/strict";
    import { readFileSync } from "node:fs";
    const { services, volumes } = JSON.parse(readFileSync(0, "utf8"));
    const { app, postgres } = services;
    if (process.argv[1] === "source") {
      assert(app.build.context);
      assert(!app.image);
      assert.equal(app.pull_policy, "never");
    } else {
      assert.equal(app.image, process.argv[2]);
      assert(!app.build);
      assert.equal(app.pull_policy, "never");
    }
    assert.equal(app.restart, "unless-stopped");
    assert(!postgres.restart);
    assert.equal(app.stop_grace_period, "45s");
    assert.equal(app.depends_on.postgres.condition, "service_healthy");
    assert.equal(app.environment.DATABASE_HOST, "postgres");
    assert.match(app.environment.DATABASE_PASSWORD, /^disposable-\${1,2}test-password$/);
    assert.equal(postgres.ports[0].host_ip, "127.0.0.1");
    assert.equal(postgres.volumes[0].source, "postgres-data");
    assert.match(postgres.volumes[0].target, /^\/var\/lib\/postgresql\/?$/);
    assert.equal(volumes["postgres-data"].name, `${process.argv[3]}_postgres-data`);
    assert.deepEqual(app.cap_drop, ["ALL"]);
    assert.deepEqual(app.security_opt, ["no-new-privileges:true"]);
    assert(!app.ports);
  ' "$mode" "$expected" "$project"
done

# Keep original migrations/configuration/CLI argument parsing. Replace Discord I/O and the app
# lifecycle with fixtures before running either entrypoint. Only the temporary DB is reachable.
cat > Dockerfile <<'EOF'
ARG PRODUCTION
FROM ${PRODUCTION}
COPY --chown=node:node index.js deploy-commands.js ./dist/
COPY --chown=node:node fixture.sql fixture-migration.cjs /tmp/
ARG TEST_VERSION
ARG TEST_MIGRATION
RUN if [ -n "$TEST_VERSION" ]; then node -e 'const fs = require("node:fs"); const pkg = require("./package.json"); pkg.version = process.argv[1]; fs.writeFileSync("package.json", JSON.stringify(pkg))' "$TEST_VERSION"; fi
RUN if [ "$TEST_MIGRATION" = yes ]; then node /tmp/fixture-migration.cjs; fi
EOF
cat > fixture.sql <<'EOF'
CREATE TABLE public.review_migration_fixture (id integer PRIMARY KEY);
INSERT INTO public.review_migration_fixture VALUES (167);
EOF
cat > fixture-migration.cjs <<'EOF'
const fs = require("node:fs");
const path = "drizzle/meta/_journal.json";
const journal = JSON.parse(fs.readFileSync(path, "utf8"));
const previous = journal.entries.at(-1);
const tag = "9999_review_fixture";
journal.entries.push({ ...previous, idx: previous.idx + 1, when: previous.when + 1, tag });
fs.copyFileSync("/tmp/fixture.sql", "drizzle/" + tag + ".sql");
fs.writeFileSync(path, JSON.stringify(journal));
EOF
cat > index.js <<'EOF'
import { createServer } from "node:http";
import { Client } from "pg";
import { loadConfig } from "./config.js";
const { database, discord, healthPort } = loadConfig();
if (discord.token === "fixture-readiness-failure") process.exit(1);
const client = new Client({ ...database, database: database.name });
await client.connect();
await client.query("select count(*) from drizzle.__drizzle_migrations");
await client.end();
const server = createServer((_, response) => response.end("ready"));
server.listen(healthPort, "127.0.0.1");
process.on("SIGTERM", () => server.close(() => {
  console.log(JSON.stringify({ event: "shutdown_completed" }));
}));
process.on("SIGUSR2", () => process.exit(17));
process.on("SIGHUP", () => process.exit(0));
EOF
cat > deploy-commands.js <<'EOF'
import { Client } from "pg";
import { selectDeploymentTarget } from "./command-registration.js";
import { loadConfig } from "./config.js";
const { database, discord } = loadConfig();
const target = selectDeploymentTarget(process.argv.slice(2), discord.guildId);
if (discord.token === "fixture-registration-failure" ||
    (discord.token === "fixture-guild-failure" && target.scope === "guild")) process.exit(1);
const client = new Client({ ...database, database: database.name });
await client.connect();
await client.query("create table if not exists public.registration_fixture (scope text not null)");
await client.query("insert into public.registration_fixture values ($1)",
  [target.scope === "guild" ? target.guildId : target.scope]);
await client.end();
EOF
version=$(node -p 'require(process.argv[1]).version' "$root/package.json")
IFS=. read -r major minor patch <<< "$version"
docker build --network none --build-arg "PRODUCTION=$production_image" --build-arg "TEST_VERSION=$version" -t "$first" . >/dev/null
docker build --network none --build-arg "PRODUCTION=$production_image" --build-arg "TEST_VERSION=$major.$minor.$((patch + 1))" --build-arg TEST_MIGRATION=yes -t "$next" . >/dev/null

# Accelerate container health observations. Avoid an exposed host port and all external egress.
sed -i -e '/    ports:/,+1d' -e 's/interval: 5s/interval: 1s/' \
  -e 's/interval: 30s/interval: 1s/' -e 's/start_period: 60s/start_period: 1s/' compose.yaml
printf '\nnetworks:\n  default:\n    internal: true\n' >> compose.yaml
sed -i '/- postgres-data:/a\      - ./delay-initdb.sh:/docker-entrypoint-initdb.d/01-fixture-delay.sh:ro' compose.yaml
cat > delay-initdb.sh <<'EOF'
#!/bin/sh
set -eu
pg_isready -q -h /var/run/postgresql
if pg_isready -q -h 127.0.0.1 -p 5432; then exit 1; fi
echo 'Fixture observed temporary PostgreSQL socket before TCP'
sleep 12
EOF
chmod 755 delay-initdb.sh

deploy() {
  local operation=$1; shift
  bash deploy.sh "$operation" --env-file test.conf --project-name "$project" "$@" > deployment.log 2>&1
}
query() { compose exec -T postgres psql -XAt -v ON_ERROR_STOP=1 -U weft_deploy_role -d weft_deploy_test -c "$1"; }
app_id() { compose ps --all --quiet app; }
app_status() { docker inspect --format '{{.State.Status}}' "$(app_id)"; }
snapshot() {
  docker inspect --format '{{.Id}} {{.Image}} {{index .Config.Labels "com.docker.compose.config-hash"}} {{range .Mounts}}{{if eq .Type "volume"}}{{.Name}}{{end}}{{end}}' \
    "$(app_id)" "$(compose ps -q postgres)"
}
assert_normal_compose() {
  local before
  before=$(snapshot)
  compose stop -t 45 app >/dev/null
  compose start app >/dev/null
  compose up -d --no-build --pull never >/dev/null
  [[ $(snapshot) == "$before" ]]
}
failed() {
  local reason=$1; shift
  if deploy "$@"; then echo "Deployment unexpectedly succeeded: $*" >&2; exit 1; fi
  grep -Fq "$reason" deployment.log
}

# Exercise auto-discovery precedence with the actual Compose CLI and fabricated settings.
overrides=(compose.override.yml compose.override.yaml docker-compose.override.yml docker-compose.override.yaml)
for override in "${overrides[@]}"; do printf 'services:\n  app:\n    image: example.invalid/weft:%s\n' "$override" > "$override"; done
for override in "${overrides[@]}"; do
  selected=$(compose config --format json 2>/dev/null | node -e 'console.log(JSON.parse(require("node:fs").readFileSync(0)).services.app.image)')
  [[ $selected == "example.invalid/weft:$override" ]]
  rm -- "$override"
done
export WEFT_IMAGE=example.invalid/weft:unavailable
printf 'services:\n  app:\n    image: example.invalid/weft:override\n' > compose.override.yml
override_checksum=$(sha256sum compose.override.yml)
failed 'Compose can auto-select compose.override.yml' setup
[[ $(sha256sum compose.override.yml) == "$override_checksum" && -z $(compose ps -aq) ]]
rm -- compose.override.yml

# Lose the Compose response only after the real container is created. Observe TCP probes as well.
WEFT_FIXTURE_DOCKER=$(type -P docker)
export WEFT_FIXTURE_DOCKER WEFT_FIXTURE_DIR=$tmp
mkdir fixture-bin
cat > fixture-bin/docker <<'EOF'
#!/usr/bin/env bash
set -eu
if [[ -f $WEFT_FIXTURE_DIR/lose-postgres-create && $* == *' up --no-start --no-deps --no-build postgres' ]]; then
  "$WEFT_FIXTURE_DOCKER" "$@"
  rm -- "$WEFT_FIXTURE_DIR/lose-postgres-create"
  exit 1
fi
if [[ $* == 'exec '* && $* == *' pg_isready -q -t 1 -h postgres -p 5432' ]]; then
  if "$WEFT_FIXTURE_DOCKER" "$@"; then exit 0; fi
  touch "$WEFT_FIXTURE_DIR/tcp-waited"
  exit 1
fi
exec "$WEFT_FIXTURE_DOCKER" "$@"
EOF
chmod +x fixture-bin/docker
export PATH="$tmp/fixture-bin:$PATH"

# A real versioned registry pull followed by local retagging of the input.
docker network create "$registry_network" >/dev/null
registry=$(docker run -d --network "$registry_network" -p 127.0.0.1::5000 registry:2)
registry_address=$(docker port "$registry" 5000/tcp)
remote_tag=$registry_address/weft/review:v$version
docker tag "$first" "$remote_tag"
for ((attempt = 0; attempt < 15; attempt++)); do
  if push=$(docker push "$remote_tag" 2>&1); then break; fi
  sleep 1
done
digest=$(sed -nE 's/.*digest: (sha256:[0-9a-f]{64}).*/\1/p' <<< "$push")
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]
remote_digest=${remote_tag%:*}@$digest
docker image rm "$remote_tag" >/dev/null

export WEFT_IMAGE=$remote_tag
sed -i 's/fixture-ok/fixture-readiness-failure/' test.conf
touch lose-postgres-create
failed 'claiming the PostgreSQL container' setup
pg_id=$(compose ps -aq postgres)
[[ $(docker inspect --format '{{.State.Status}}' "$pg_id") == created && ! -e lose-postgres-create ]]
volume_snapshot=$(docker volume inspect --format '{{.Name}} {{.CreatedAt}} {{index .Labels "io.github.cludewn.weft.setup"}}' "${project}_postgres-data")
failed 'waiting for readiness' setup
[[ $(compose ps -q postgres) == "$pg_id" && -f tcp-waited ]]
[[ $(docker volume inspect --format '{{.Name}} {{.CreatedAt}} {{index .Labels "io.github.cludewn.weft.setup"}}' "${project}_postgres-data") == "$volume_snapshot" ]]
[[ $(docker inspect --format '{{.State.Status}} {{.HostConfig.RestartPolicy.Name}}' "$(app_id)") == 'exited no' ]]
[[ -f .weft-deploy.pending && ! -e compose.override.yaml ]]
WEFT_IMAGE=$remote_digest failed 'Pending deployment differs' setup
# The same selection and scopes resume with a repaired setting and the original image.
sed -i 's/fixture-readiness-failure/fixture-ok/' test.conf
docker tag "$next" "$remote_tag"
deploy setup
[[ $(compose ps -q postgres) == "$pg_id" && ! -e .weft-deploy.pending ]]
[[ $(docker inspect --format '{{.Image}} {{.HostConfig.RestartPolicy.Name}}' "$(app_id)") == "$(docker image inspect --format '{{.Id}}' "$first") unless-stopped" ]]
[[ $(docker inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$pg_id") == unless-stopped ]]
docker exec "$pg_id" sh -c 'test "$POSTGRES_PASSWORD" = "$1"' sh 'disposable-$test-password'
assert_normal_compose
printf 'Setup resumed after lost creation response and readiness failure; TCP wait and Compose identity verified.\n'

query 'create table public.deployment_fixture (id integer primary key); insert into public.deployment_fixture values (167)' >/dev/null
query 'create schema pgboss; create table pgboss.deployment_fixture (id integer primary key); insert into pgboss.deployment_fixture values (167)' >/dev/null
migration_count=$(query 'select count(*) from drizzle.__drizzle_migrations')
(( migration_count > 0 ))

# Let Docker monitor the verified app, then induce an abnormal process exit.
sleep 11
docker exec "$(app_id)" sh -c 'kill -USR2 1' || true
for ((attempt = 0; attempt < 40; attempt++)); do
  restart=$(docker inspect --format '{{.RestartCount}} {{.State.Health.Status}}' "$(app_id)")
  [[ $restart == '1 healthy' ]] && break
  sleep 1
done
[[ $restart == '1 healthy' ]]

# Republish only to the disposable registry, then use a real digest pull for the target.
docker tag "$next" "$remote_tag"
push=$(docker push "$remote_tag")
digest=$(sed -nE 's/.*digest: (sha256:[0-9a-f]{64}).*/\1/p' <<< "$push")
[[ $digest =~ ^sha256:[0-9a-f]{64}$ ]]
remote_digest=${remote_tag%:*}@$digest
docker image rm "$remote_tag" >/dev/null
export WEFT_IMAGE=$remote_digest

old_app=$(app_id)
postgres_snapshot=$(snapshot | tail -1)
guild=234567890123456789
sed -i 's/fixture-ok/fixture-guild-failure/' test.conf
failed 'registering Discord commands' update --global --guild "$guild"
[[ $(app_id) == "$old_app" && $(app_status) == exited ]]
[[ $(query 'select count(*) from drizzle.__drizzle_migrations') == "$((migration_count + 1))" ]]
[[ $(query 'select id from review_migration_fixture') == 167 ]]
[[ $(query "select count(*) from registration_fixture where scope = 'global'") == 3 ]]
archive=$(printf '%s' weft-backups/*/database.dump)
test -s "$archive"
[[ $(stat -c %a "$archive") == 600 ]]
backup_checksum=$(sha256sum "$archive")
compose exec -T postgres pg_restore --list < "$archive" > archive-list.txt
grep -q 'TABLE public deployment_fixture' archive-list.txt
! grep -q review_migration_fixture archive-list.txt || exit 1
WEFT_IMAGE=$first failed 'Pending deployment differs' update --global --guild "$guild"
failed 'Pending deployment differs' update --global
[[ $(app_status) == exited ]]
# An altered or missing backup must prevent resuming after the new migration committed.
mv "$archive" "$archive.saved"
failed 'pre-update backup' update --global --guild "$guild"
mv "$archive.saved" "$archive"
sed -i 's/fixture-guild-failure/fixture-ok/' test.conf

# Simulate manual replacement after migration, before the script completed registration.
# A running replacement is not sufficient evidence. Once stopped, replay the original command.
next_id=$(docker image inspect --format '{{.Id}}' "$next")
previous_pin=$(sha256sum compose.override.yaml)
docker rm "$old_app" >/dev/null
WEFT_IMAGE=$next_id compose -f compose.yaml up --no-start --no-recreate --no-build --pull never app >/dev/null
manual_app=$(app_id)
start_manual_app() {
  local attempt
  docker start "$manual_app" >/dev/null
  for ((attempt = 0; attempt < 30; attempt++)); do
    if [[ $(docker inspect --format '{{.State.Health.Status}}' "$manual_app") == healthy ]]; then return 0; fi
    sleep 1
  done
  return 1
}
docker update --restart=no "$manual_app" >/dev/null
start_manual_app
failed 'current app is running' update --global --guild "$guild"
[[ -f .weft-deploy.pending && $(sha256sum compose.override.yaml) == "$previous_pin" ]]
pending_checksum=$(sha256sum .weft-deploy.pending)
compose stop -t 45 app >/dev/null
# The previous run logged a graceful shutdown. This run exits 0 without that event.
start_manual_app
docker kill --signal=SIGHUP "$manual_app" >/dev/null
[[ $(docker wait "$manual_app") == 0 ]]
docker logs "$manual_app" 2>&1 | grep -F 'shutdown_completed' >/dev/null
failed 'Cannot verify a graceful stop for the target app' update --global --guild "$guild"
[[ $(app_id) == "$manual_app" && $(sha256sum .weft-deploy.pending) == "$pending_checksum" &&
  $(sha256sum compose.override.yaml) == "$previous_pin" && $(sha256sum "$archive") == "$backup_checksum" ]]
[[ $(query "select count(*) from registration_fixture where scope = 'global'") == 3 ]]
[[ $(query 'select id from review_migration_fixture') == 167 ]]

# This fixture has a verified database. Replace the rejected app with a fresh, stopped candidate.
docker rm "$manual_app" >/dev/null
WEFT_IMAGE=$next_id compose -f compose.yaml up --no-start --no-recreate --no-build --pull never app >/dev/null
manual_app=$(app_id)
docker update --restart=no "$manual_app" >/dev/null
start_manual_app
compose stop -t 45 app >/dev/null
deploy update --global --guild "$guild"
[[ ! -e .weft-deploy.pending && $(app_id) != "$manual_app" ]]
[[ $(app_id) != "$old_app" && $(snapshot | tail -1) == "$postgres_snapshot" ]]
[[ $(query 'select id from deployment_fixture') == 167 ]]
[[ $(query 'select id from pgboss.deployment_fixture') == 167 ]]
[[ $(query 'select count(*) from drizzle.__drizzle_migrations') == "$((migration_count + 1))" ]]
[[ $(query 'select count(*) from review_migration_fixture') == 1 ]]
[[ $(query 'select scope from registration_fixture order by ctid') == $'global\nglobal\nglobal\nglobal\n234567890123456789' ]]
[[ $(sha256sum weft-backups/*/database.dump) == "$backup_checksum" ]]
[[ $(docker inspect --format '{{.Image}}' "$(app_id)") == "$(docker image inspect --format '{{.Id}}' "$next")" ]]
assert_normal_compose
deploy update --skip-registration
[[ $(snapshot | tail -1) == "$postgres_snapshot" && $(sha256sum "$archive") == "$backup_checksum" ]]
printf 'Digest update completed manual recovery, replayed registration and supported the next update.\n'

# Run a confirmed old source image with a legacy PostgreSQL config hash and no restart policy.
compose down -v --timeout 5 >/dev/null
rm -- compose.override.yaml
sed -i '\|/docker-entrypoint-initdb.d/01-fixture-delay.sh|d' compose.yaml
docker build --network none --build-arg "PRODUCTION=$production_image" --build-arg TEST_VERSION=0.9.0 -t "$legacy_source" . >/dev/null
docker build --network none --build-arg "PRODUCTION=$production_image" --build-arg TEST_VERSION=0.1.0 -t "$legacy_target" . >/dev/null
export WEFT_IMAGE=$legacy_source
compose up -d --wait --wait-timeout 90 postgres >/dev/null
compose run --rm --no-deps -T app node dist/migrate.js >/dev/null
LOG_LEVEL=warn compose up -d --wait --wait-timeout 45 --no-deps app >/dev/null
legacy_container=$(app_id)
legacy_id=$(docker inspect --format '{{.Image}}' "$legacy_container")
postgres_snapshot=$(snapshot | tail -1)
[[ $(docker inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$(compose ps -q postgres)") == no ]]
query 'create table public.deployment_fixture (id integer primary key); insert into public.deployment_fixture values (167)' >/dev/null
export WEFT_IMAGE=$legacy_target
failed 'does not emit info shutdown logs' update --local-image --skip-registration --from-v0.9.0 "$legacy_id"
[[ $(app_id) == "$legacy_container" && $(app_status) == running ]]
WEFT_IMAGE=$legacy_source compose up -d --wait --wait-timeout 45 --no-deps --force-recreate app >/dev/null
failed 'Legacy migration requires' update --local-image --skip-registration
deploy update --local-image --skip-registration --from-v0.9.0 "$legacy_id"
[[ $(query 'select id from deployment_fixture') == 167 ]]
[[ $(snapshot | tail -1) == "$postgres_snapshot" ]]
[[ $(docker inspect --format '{{.HostConfig.RestartPolicy.Name}}' "$(compose ps -q postgres)") == unless-stopped ]]
assert_normal_compose
printf 'Isolated Docker/PostgreSQL deployment checks passed (Discord fixtures).\n'
