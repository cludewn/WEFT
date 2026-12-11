#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077
export LC_ALL=C

if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4) )); then
  printf 'WEFT deployment requires Bash 4.4 or newer.\n' >&2
  exit 1
fi

usage() {
  cat <<'EOF'
Usage: bash deploy.sh setup [--global] [--guild ID ...] [--project-name NAME] [--env-file FILE] [--local-image]
       bash deploy.sh update (--global | --guild ID | --skip-registration) ... [--project-name NAME] [--env-file FILE] [--local-image] [--from-v0.9.0 IMAGE_ID]

Setup defaults to Global. Global and one or more explicit Guild IDs can be combined.
Use --skip-registration only when the target release requires no command changes.
EOF
}

fail() { printf '%s\n' "$*" >&2; exit 1; }
docker_quiet() { docker "$@" 2>/dev/null; }
compose() { docker_quiet compose "${compose_flags[@]}" "$@"; }
valid_id() { [[ $1 =~ ^sha256:[0-9a-f]{64}$ ]]; }

operation=${1:-}
case $operation in
  setup|update) shift ;;
  -h|--help) usage; exit 0 ;;
  *) usage >&2; exit 2 ;;
esac

project=''
env_file=.env
legacy_image=''
global=false
skip=false
local_image=false
guilds=()
while (($#)); do
  case $1 in
    --global) global=true ;;
    --skip-registration) skip=true ;;
    --local-image) local_image=true ;;
    --guild)
      [[ ${2:-} =~ ^[0-9]{17,20}$ ]] || fail 'Supply a Discord server ID after --guild.'
      guilds+=("$2"); shift ;;
    --project-name|--env-file|--from-v0.9.0)
      [[ -n ${2:-} && $2 != --* ]] || fail 'A deployment option is missing its value.'
      case $1 in
        --project-name) project=$2 ;;
        --env-file) env_file=$2 ;;
        --from-v0.9.0) legacy_image=$2 ;;
      esac
      shift ;;
    *) fail 'Unknown deployment option. See bash deploy.sh --help.' ;;
  esac
  shift
done
if [[ $operation == setup ]]; then
  [[ $skip == false && -z $legacy_image ]] || fail 'Use update for update-only options.'
  ((${#guilds[@]})) || global=true
elif $skip; then
  [[ $global == false && ${#guilds[@]} == 0 ]] || fail 'Choose registration scopes or --skip-registration.'
elif ! $global && ((${#guilds[@]} == 0)); then
  fail 'Choose every existing registration scope with --global and/or --guild ID, or explicitly use --skip-registration.'
fi
[[ -z $legacy_image ]] || valid_id "$legacy_image" || fail 'Supply the full running image ID after --from-v0.9.0.'

for host_command in docker cat dirname flock sed grep date mkdir chmod mktemp mv rm sha256sum sleep; do
  command -v "$host_command" >/dev/null || fail "Required host command is missing: $host_command"
done
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")"
directory=$PWD
[[ -f $env_file ]] || fail 'Prepare a private Compose environment file first.'
[[ -r compose.yaml ]] || fail 'Place compose.yaml beside deploy.sh.'
exec 9< "$directory"
flock -n 9 || fail 'Could not lock the deployment directory. Check for another operation and install util-linux flock.'
# Compose chooses the first existing override from its auto-discovery list.
for alternate in compose.override.yml docker-compose.override.yml docker-compose.override.yaml; do
  if [[ -e $alternate || -L $alternate ]]; then
    fail "Compose can auto-select $alternate. Review or move it yourself before deploying with compose.override.yaml."
  fi
done
unset COMPOSE_REMOVE_ORPHANS
if [[ -n $project ]]; then
  [[ $project =~ ^[a-z0-9][a-z0-9_-]*$ ]] || fail 'Invalid Compose project name.'
  project_flag=(--project-name "$project")
else
  project_flag=()
fi
compose_flags=(--env-file "$env_file" --project-directory "$directory" -f compose.yaml "${project_flag[@]}")

stage='checking Docker Compose (2.24.4 or newer required) and the private configuration'
lock_id=''
starting_id=''
starting_at=''
selected_image=''
finish() {
  local status=$?
  trap - EXIT
  if (( status != 0 )); then
    printf 'Deployment stopped while %s. See the recovery procedure in the Operations guide.\n' "$stage" >&2
    if [[ -f .weft-deploy.pending ]]; then
      printf 'After resolving the failure, rerun the same command with the same release and scopes. Keep the app stopped and retain the backup and deployment files.\n' >&2
    fi
    if [[ -n $selected_image ]]; then printf 'Selected image ID: %s\n' "$selected_image" >&2; fi
    if [[ -n $starting_id ]]; then
      local cleanup_failed=false
      docker_quiet update --restart=no "$starting_id" >/dev/null || cleanup_failed=true
      docker_quiet stop -t 45 "$starting_id" >/dev/null || cleanup_failed=true
      if $cleanup_failed; then
        printf 'App stop or restart policy could not be confirmed. The lock is retained. Inspect its state before recovery.\n' >&2
        exit 1
      fi
      local execution app_status started_at policy
      execution=$(app_execution "$starting_id") || execution=''
      read -r app_status _ started_at _ policy <<< "$execution"
      if [[ -n $starting_at && $app_status == exited && $started_at == "$starting_at" && $policy == no ]]; then
        failed_attempt="$starting_id $execution"
        save_state
      fi
    fi
  fi
  if [[ -n $lock_id ]]; then
    if (( status == 130 || status == 143 )) || ! docker_quiet rm "$lock_id" >/dev/null; then
      printf 'The deployment lock was retained. Check the Operations guide before removing it.\n' >&2
      (( status != 0 )) || status=1
    fi
  fi
  exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

version=$(docker_quiet compose version --short)
[[ $version =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+) ]]
major=${BASH_REMATCH[1]} minor=${BASH_REMATCH[2]} patch=${BASH_REMATCH[3]}
(( major > 2 || (major == 2 && (minor > 24 || (minor == 24 && patch >= 4))) ))
compose config --quiet
# Extract only the normalized project name. Compose versions serialize JSON differently.
project=$(compose config | sed -nE 's/^name: "?([a-z0-9][a-z0-9_-]*)"?$/\1/p')
[[ $project =~ ^[a-z0-9][a-z0-9_-]*$ ]]
compose_flags+=(--project-name "$project")
volume=${project}_postgres-data
project_label=com.docker.compose.project=$project

inspect_container() { docker_quiet inspect --type container --format "$2" "$1"; }
app_execution() {
  inspect_container "$1" '{{.State.Status}} {{.State.ExitCode}} {{.State.StartedAt}} {{.State.FinishedAt}} {{.HostConfig.RestartPolicy.Name}}'
}
check_shutdown() {
  local id=$1 since=$2 expected_start=$3 execution=$4 status code actual_start stopped output
  read -r status code actual_start stopped _ <<< "$execution"
  [[ $status == exited && $code == 0 && $actual_start == "$expected_start" &&
     $actual_start != 0001-* && $since == ????-??-??T* &&
     $stopped == ????-??-??T* && $stopped != 0001-* ]] || return 1
  output=$(docker logs --timestamps --since "$since" --until "$stopped" "$id" 2>&1) || return 1
  grep -E '^[^ ]+ \{.*"event":"shutdown_completed"[,}]' <<< "$output" >/dev/null &&
    [[ $(app_execution "$id") == "$execution" ]]
}
container_label() { inspect_container "$1" "{{index .Config.Labels \"com.docker.compose.$2\"}}"; }
container_id() {
  local id
  id=$(compose ps --all --quiet "$1") || return 1
  [[ -z $id || $id =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s\n' "$id"
}

check_new_project() {
  local containers directory_containers volumes networks
  containers=$(docker_quiet ps -aq --filter "label=$project_label")
  directory_containers=$(docker_quiet ps -aq --filter "label=com.docker.compose.project.working_dir=$directory")
  volumes=$(docker_quiet volume ls -q --filter "label=$project_label")
  networks=$(docker_quiet network ls -q --filter "label=$project_label")
  [[ -z $containers && -z $directory_containers && -z $volumes && -z $networks ]] || fail 'This project or directory already has deployment resources. Use update or the recovery procedure.'
  volumes=$(docker_quiet volume ls -q --filter "name=$volume")
  [[ $'\n'$volumes$'\n' != *$'\n'"$volume"$'\n'* ]] || fail 'The expected PostgreSQL volume already exists. Verify its ownership before continuing.'
}

check_postgres() {
  [[ $(container_id postgres) == "$postgres_id" ]] &&
    [[ $(inspect_container "$postgres_id" '{{.State.Status}} {{.State.Health.Status}} {{.State.StartedAt}}') == "running healthy $postgres_started" ]] &&
    check_postgres_binding
}

check_postgres_binding() {
  [[ $(container_label "$postgres_id" project.working_dir) == "$directory" ]] &&
    [[ $(inspect_container "$postgres_id" '{{range .Mounts}}{{if or (eq .Destination "/var/lib/postgresql") (eq .Destination "/var/lib/postgresql/")}}{{.Type}} {{.Name}} {{.RW}}{{end}}{{end}}') == "volume $volume true" ]] &&
    [[ $(docker_quiet volume inspect --format '{{index .Labels "com.docker.compose.project"}} {{index .Labels "com.docker.compose.volume"}} {{.Driver}}' "$volume") == "$project postgres-data local" ]]
}

wait_healthy() {
  local id=$1 service=${2:-app} state attempt
  for ((attempt = 0; attempt < 120; attempt++)); do
    state=$(inspect_container "$id" '{{.State.Status}} {{.State.Health.Status}}') || return 1
    case $state in
      'running healthy')
        if [[ $service == app ]] || docker_quiet exec "$id" pg_isready -q -t 1 -h postgres -p 5432; then return 0; fi ;;
      'running starting') ;;
      'running unhealthy') [[ $service == postgres ]] || return 1 ;;
      *) return 1 ;;
    esac
    sleep 1
  done
  return 1
}

state_file=.weft-deploy.pending
override=compose.override.yaml
override_header='# Generated by WEFT deploy.sh. Keep this file with the deployment.'
[[ ! -L $state_file && ! -L $override ]] || fail 'Deployment files must not be symbolic links.'
if [[ -e $override ]]; then
  [[ -f $override ]] || fail 'compose.override.yaml is not a regular file.'
  mapfile -t pinned < "$override"
  [[ ${#pinned[@]} == 4 && ${pinned[0]} == "$override_header" && ${pinned[1]} == services: &&
    ${pinned[2]} == '  app:' && ${pinned[3]} =~ ^'    image: 'sha256:[0-9a-f]{64}$ ]] ||
    fail 'A custom compose.override.yaml already exists. Review and move it before deploying.'
fi

stage='preparing the selected application image'
# Compose 2.24 also includes dependency images in `config --images app`.
ref=$(compose config | sed -nE '/^  app:$/,/^  [^ ]/s/^    image: "?([^" ]+)"?$/\1/p')
if [[ $ref =~ ^[a-z0-9][a-z0-9./:_-]*@sha256:[0-9a-f]{64}$ ]]; then
  repo=${ref%@*}
elif [[ $ref =~ ^[a-z0-9][a-z0-9./:_-]*:[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ && $ref != *:latest ]]; then
  repo=${ref%:*}
else
  fail 'Select an explicit version tag or repository digest for WEFT_IMAGE.'
fi
# Retrying uses the recorded image, even if the requested tag now points elsewhere.
release_config=$(sha256sum compose.yaml)
request="$operation $project $ref $local_image $legacy_image $global $skip $directory"$'\n'"${guilds[*]}"$'\n'"$release_config"
phase=prepare
postgres_id=''
identity=''
application=''
app_id=''
source_image=''
started=''
stop_requested=''
backup_name=''
setup_origin=''
failed_attempt=''
resuming=false
if [[ -e $state_file ]]; then
  [[ -f $state_file ]]
  mapfile -d '' -t record < "$state_file"
  (( ${#record[@]} >= 11 && ${#record[@]} <= 13 )) && [[ ${record[0]} == "$request" ]] ||
    fail 'Pending deployment differs from this request. Use the original command, release and scopes.'
  selected_image=${record[1]} phase=${record[2]} postgres_id=${record[3]} identity=${record[4]}
  application=${record[5]} app_id=${record[6]} source_image=${record[7]} started=${record[8]}
  stop_requested=${record[9]} backup_name=${record[10]}
  setup_origin=${record[11]:-} failed_attempt=${record[12]:-}
  case $phase in prepare|migrate|launch) ;; *) fail 'Unknown pending deployment state.' ;; esac
  resuming=true
else
  if $local_image; then
    ref_to_inspect=$ref
  else
    pull_output=$(docker_quiet pull "$ref")
    digest=$(sed -n 's/^Digest: \(sha256:[0-9a-f]\{64\}\)$/\1/p' <<< "$pull_output")
    valid_id "$digest"
    [[ $ref != *@* || $ref == "$repo@$digest" ]]
    ref_to_inspect=$repo@$digest
  fi
  selected_image=$(docker_quiet image inspect --format '{{.Id}}' "$ref_to_inspect")
fi
valid_id "$selected_image"
export WEFT_IMAGE=$selected_image

save_state() {
  local temporary
  temporary=$(mktemp .weft-deploy.tmp.XXXXXX)
  printf '%s\0' "$request" "$selected_image" "$phase" "$postgres_id" "$identity" "$application" \
    "$app_id" "$source_image" "$started" "$stop_requested" "$backup_name" "$setup_origin" "$failed_attempt" > "$temporary"
  mv -T -- "$temporary" "$state_file"
}

stage='acquiring the Docker project deployment lock'
lock_id=$(docker_quiet create --name "${project}-weft-deploy-lock" --network none --pull never --entrypoint /bin/false "$selected_image")
[[ $lock_id =~ ^[0-9a-f]{64}$ ]]

stage='identifying project resources under the deployment lock'
oneoffs=$(docker_quiet ps -q --filter "label=$project_label" --filter 'label=com.docker.compose.oneoff=True')
[[ -z $oneoffs ]] || fail 'A one-off container is still running in the Compose project.'
current_app=$(container_id app)
if ! $resuming; then
  if [[ $operation == setup ]]; then
    [[ ! -e $override ]] || fail 'This directory already has a completed deployment record. Verify the project before proceeding.'
    check_new_project
  else
    app_id=$current_app
    [[ -n $app_id ]]
    postgres_id=$(container_id postgres)
    [[ -n $postgres_id ]]
    [[ $(container_label "$app_id" project.working_dir) == "$directory" ]]
    [[ $(inspect_container "$app_id" '{{.State.Status}}') == running ]] ||
      fail 'Start an intentionally stopped app only if its last deployment completed. See the Operations guide for recovery.'
    source_image=$(inspect_container "$app_id" '{{.Image}}')
    valid_id "$source_image"
    started=$(inspect_container "$app_id" '{{.State.StartedAt}}')
    backup_name=weft-$(date -u +%Y%m%dT%H%M%SZ)-${lock_id:0:12}
  fi
fi
current_execution=''
if [[ $current_app != "$app_id" ]]; then
  [[ $phase == migrate || $phase == launch ]] || fail 'The recorded app container has changed before the migration checkpoint.'
  if [[ -n $current_app ]]; then
    [[ $(container_label "$current_app" project.working_dir) == "$directory" ]]
    [[ $(inspect_container "$current_app" '{{.Image}}') == "$selected_image" ]] ||
      fail 'The current app does not match the recorded target. Verify it before recovery.'
    current_execution=$(app_execution "$current_app")
    read -r current_status _ current_started _ <<< "$current_execution"
    case "$current_status $current_started" in
      'created 0001-01-01T00:00:00Z') ;;
      'exited '*)
        # Only the exact stopped execution recorded by our launch cleanup can bypass the graceful-stop check.
        if [[ $failed_attempt != "$current_app $current_execution" ]] &&
          ! check_shutdown "$current_app" "$current_started" "$current_started" "$current_execution"; then
          fail 'Cannot verify a graceful stop for the target app. Keep it stopped and preserve its logs, backup and deployment files. See the Operations guide.'
        fi ;;
      *) fail 'The current app is running or has an unverified state. Verify it before recovery.' ;;
    esac
  fi
fi
check_current_app() {
  [[ $(container_id app) == "$current_app" ]] &&
    [[ -z $current_execution || $(app_execution "$current_app") == "$current_execution" ]]
}
printf 'Deployment project: %s\n' "$project"

config_hash=$(compose config --hash '*')
[[ -n $config_hash ]]
check_config() { [[ $(compose config --hash '*') == "$config_hash" ]]; }

# Inspect trusted WEFT images without starting their default runtime or connecting to a network.
image_metadata() {
  # shellcheck disable=SC2016 # JavaScript template literals expand inside the container.
  docker_quiet run --rm --pull never --network none --entrypoint node "$1" -e '
    const fs = require("node:fs");
    const { createHash } = require("node:crypto");
    const pkg = require("./package.json");
    if (pkg.name !== "weft") process.exit(1);
    const runtime = createHash("sha256");
    for (const file of fs.readdirSync("dist", { recursive: true }).sort()) {
      const path = `dist/${file}`;
      if (fs.statSync(path).isFile()) {
        const hash = createHash("sha256").update(fs.readFileSync(path)).digest("hex");
        runtime.update(`${path}\0${hash}\n`);
      }
    }
    runtime.update(JSON.stringify(pkg.dependencies));
    console.log(pkg.version);
    console.log(runtime.digest("hex"));
    for (const { tag, when } of require("./drizzle/meta/_journal.json").entries) {
      const hash = createHash("sha256").update(fs.readFileSync(`drizzle/${tag}.sql`)).digest("hex");
      console.log(`${when}:${hash}`);
    }'
}

stage='checking selected release compatibility and migration history'
target=$(image_metadata "$selected_image")
mapfile -t target_metadata <<< "$target"
target_version=${target_metadata[0]}
target_history=${target#*$'\n'}
target_history=${target_history#*$'\n'}
stable='^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$'
[[ $target_version =~ $stable && $target_version != 0.9.0 && ${#target_metadata[@]} -gt 2 ]]
if [[ $ref == ghcr.io/cludewn/weft:* ]]; then
  [[ $ref == "ghcr.io/cludewn/weft:v$target_version" ]]
fi
printf 'Target WEFT v%s (%s)\n' "$target_version" "$selected_image"

app_command() { compose run --rm --no-deps --interactive=false -T "$@"; }
pg_query() {
  # shellcheck disable=SC2016 # Read the container's PostgreSQL settings.
  docker_quiet exec -i "$postgres_id" sh -c 'exec psql -XAt --no-password -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"' <<< "$1"
}
identity_sql="select json_build_array(current_database(), current_user, system_identifier::text, oid, current_setting('server_version_num')::int / 10000)::text from pg_control_system(), pg_database where datname = current_database()"
history_sql="select created_at || ':' || hash from drizzle.__drizzle_migrations order by created_at, id"

source_history=''
if [[ $operation == update ]]; then
  source=$(image_metadata "$source_image")
  mapfile -t source_metadata <<< "$source"
  source_version=${source_metadata[0]}
  source_history=${source#*$'\n'}
  source_history=${source_history#*$'\n'}
  [[ $source_version =~ $stable && ${#source_metadata[@]} -gt 2 ]]
  if [[ $source_version == 0.9.0 || -n $legacy_image ]]; then
    [[ $source_version == 0.9.0 && $target_version == 0.1.0 && $legacy_image == "$source_image" && $source_history == "$target_history" && ${source_metadata[1]} == "${target_metadata[1]}" ]] ||
      fail 'Legacy migration requires the recorded v0.9.0 image ID and equivalent v0.1.0 runtime and migrations.'
  else
    IFS=. read -r old_major old_minor old_patch <<< "$source_version"
    IFS=. read -r new_major new_minor new_patch <<< "$target_version"
    old_order=$(printf '%09d%09d%09d' "$old_major" "$old_minor" "$old_patch")
    new_order=$(printf '%09d%09d%09d' "$new_major" "$new_minor" "$new_patch")
    [[ $new_order > $old_order || $new_order == "$old_order" ]] || fail 'WEFT downgrades are unsupported.'
  fi
  [[ $target_history == "$source_history" || $target_history == "$source_history"$'\n'* ]]
fi

stage='validating application configuration without starting WEFT'
check_config
config_check='import { loadConfig } from "./dist/config.js";
  import { readFileSync } from "node:fs";
  const { database, discord } = loadConfig(JSON.parse(readFileSync(0, "utf8")).services.app.environment);
  if (!/^\d{17,20}$/.test(discord.applicationId) ||
      discord.token === "replace-with-a-development-bot-token" ||
      database.password === "replace-with-a-local-development-password") process.exit(1);
  console.log(discord.applicationId);'
configured_application=$(compose config --format json | docker_quiet run --rm -i --pull never --network none --entrypoint node "$selected_image" --input-type=module -e "$config_check")
[[ $configured_application =~ ^[0-9]{17,20}$ ]]
[[ -z $application || $application == "$configured_application" ]] ||
  fail 'The configured Discord Application ID differs from the pending deployment.'
application=$configured_application

claim_setup_postgres() {
  local label=io.github.cludewn.weft.setup listed attached expected_hash
  if [[ -z $setup_origin ]]; then
    if $resuming; then check_new_project; fi
    setup_origin=$lock_id
    save_state
  fi
  [[ $setup_origin =~ ^[0-9a-f]{64}$ ]]
  check_config
  postgres_id=$(container_id postgres)
  listed=$(docker_quiet volume ls -q --filter "name=$volume")
  if [[ -z $postgres_id && $'\n'$listed$'\n' != *$'\n'"$volume"$'\n'* ]]; then
    check_new_project
    docker_quiet volume create --driver local --label "$project_label" \
      --label com.docker.compose.volume=postgres-data --label "$label=$setup_origin" "$volume" >/dev/null
  fi
  [[ $(docker_quiet volume inspect --format "{{index .Labels \"$label\"}}" "$volume") == "$setup_origin" ]] ||
    fail 'Cannot prove this setup owns the PostgreSQL volume. Keep it and follow the Operations guide.'
  attached=$(docker_quiet ps -aq --no-trunc --filter "volume=$volume")
  listed=$(docker_quiet ps -aq --no-trunc --filter "label=$project_label")
  [[ $attached == "$postgres_id" && $listed == "$postgres_id" ]] ||
    fail 'Unexpected containers use this project or volume. Keep them and review setup recovery.'
  if [[ -z $postgres_id ]]; then
    compose up --no-start --no-deps --no-build postgres >/dev/null
    postgres_id=$(container_id postgres)
  fi
  expected_hash=$(sed -n 's/^postgres //p' <<< "$config_hash")
  if [[ -z $postgres_id || -z $expected_hash ]] || ! check_postgres_binding ||
    [[ $(container_label "$postgres_id" config-hash) != "$expected_hash" ||
       $(inspect_container "$postgres_id" '{{.State.Status}} {{.State.StartedAt}}') != 'created 0001-01-01T00:00:00Z' ]]; then
    fail 'Cannot prove the PostgreSQL container is the unstarted result of this setup. Follow the Operations guide.'
  fi
  save_state
}

if [[ $operation == setup ]]; then
  stage='claiming the PostgreSQL container for setup'
  if [[ -z $postgres_id ]]; then
    claim_setup_postgres
  fi
  stage='starting PostgreSQL and waiting for TCP on postgres:5432'
  [[ $(container_id postgres) == "$postgres_id" ]]
  [[ $(container_label "$postgres_id" project.working_dir) == "$directory" ]]
  case $(inspect_container "$postgres_id" '{{.State.Status}}') in
    created|exited) docker_quiet start "$postgres_id" >/dev/null ;;
    running) ;;
    *) fail 'The recorded PostgreSQL container is not available.' ;;
  esac
  wait_healthy "$postgres_id" postgres ||
    fail 'PostgreSQL stopped or did not become healthy and accept TCP within the startup limit (120 checks).'
fi

stage='verifying PostgreSQL 18 and the configured Discord Application ID'
postgres_started=$(inspect_container "$postgres_id" '{{.State.StartedAt}}')
check_postgres
observed_identity=$(pg_query "$identity_sql")
[[ $observed_identity == '['*', 18]' && ( -z $identity || $identity == "$observed_identity" ) ]] ||
  fail 'The database identity does not match the recorded deployment.'
identity=$observed_identity
if [[ $operation == setup && $phase == prepare ]]; then save_state; fi
check_config
db_probe='
  import { loadConfig } from "./dist/config.js";
  import pg from "pg";
  let client;
  try {
    const { database, discord } = loadConfig();
    if (discord.token === "replace-with-a-development-bot-token" ||
        database.password === "replace-with-a-local-development-password") process.exit(1);
    client = new pg.Client({ ...database, database: database.name,
      ssl: database.ssl ? { rejectUnauthorized: true } : false,
      connectionTimeoutMillis: 5000, query_timeout: 5000 });
    await client.connect();
    const result = await client.query("select (" + process.argv[1] + ") as identity");
    console.log(discord.applicationId);
    console.log(result.rows[0].identity);
  } catch { process.exitCode = 1; }
  finally { await client?.end(); }'
app_target=$(app_command app node --input-type=module -e "$db_probe" "$identity_sql")
[[ $app_target == "$application"$'\n'"$identity" ]]

read_history() {
  local exists
  exists=$(pg_query "select to_regclass('drizzle.__drizzle_migrations') is not null") || return 1
  case $exists in
    t) pg_query "$history_sql" ;;
    f) [[ $operation == setup ]] ;;
    *) return 1 ;;
  esac
}
history=$(read_history)
if [[ $current_app != "$app_id" && $history != "$target_history" ]]; then
  fail 'The app container changed before the complete target migration history could be verified.'
fi
if [[ $phase == prepare ]]; then
  [[ $history == "$source_history" ]] || fail 'The database has changed before the migration checkpoint.'
else
  [[ $history == "$source_history" || $history == "$target_history" ]] ||
    fail 'The applied migrations match neither the source nor the complete target history.'
fi

backup_context() {
  printf 'project=%s\nvolume=%s\npostgres_identity=%s\nsource_container=%s\nsource_started=%s\nstop_requested=%s\nsource_weft=v%s\nsource_image=%s\ntarget_weft=v%s\ntarget_image=%s\n' \
    "$project" "$volume" "$identity" "$app_id" "$started" "$stop_requested" "$source_version" "$source_image" "$target_version" "$selected_image"
}

create_backup() {
  local partial archive has_boss
  partial=$(mktemp -d "$backup.partial.XXXXXX")
  archive=$partial/database.dump
  printf 'utc=%s\n' "$(date -u +%Y%m%dT%H%M%SZ)" > "$partial/context.txt"
  # shellcheck disable=SC2016 # Read the container's PostgreSQL settings.
  docker_quiet exec "$postgres_id" sh -c 'exec pg_dump --no-password -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom' > "$archive"
  [[ -s $archive ]]
  docker_quiet exec -i "$postgres_id" pg_restore --list < "$archive" > "$partial/archive-toc.txt"
  grep -E ' TABLE public ' "$partial/archive-toc.txt" >/dev/null
  grep -E ' TABLE drizzle __drizzle_migrations ' "$partial/archive-toc.txt" >/dev/null
  has_boss=$(pg_query "select to_regnamespace('pgboss') is not null")
  case $has_boss in
    t) grep -E ' SCHEMA - pgboss ' "$partial/archive-toc.txt" >/dev/null ;;
    f) ;;
    *) fail 'Could not confirm pg-boss schema presence.' ;;
  esac
  docker_quiet exec -i "$postgres_id" pg_restore --file=/dev/null < "$archive" >/dev/null
  backup_context >> "$partial/context.txt"
  (cd -- "$partial" && sha256sum database.dump archive-toc.txt context.txt > checksums.sha256)
  mv -T -- "$partial" "$backup"
}

if [[ $operation == update ]]; then
  backup_root=$directory/weft-backups
  [[ $backup_name =~ ^weft-[0-9]{8}T[0-9]{6}Z-[0-9a-f]{12}$ && ! -L $backup_root ]]
  mkdir -p -- "$backup_root"
  chmod 700 -- "$backup_root"
  backup=$backup_root/$backup_name

  if [[ $current_app == "$app_id" ]]; then
    stage='verifying the old app shutdown'
    [[ $(container_label "$app_id" project.working_dir) == "$directory" ]]
    [[ $(inspect_container "$app_id" '{{.State.StartedAt}}') == "$started" ]]
    if [[ $(inspect_container "$app_id" '{{.State.Status}}') == running ]]; then
      [[ $phase == prepare && ! -e $backup ]] || fail 'The old app was started after the update checkpoint.'
      [[ $(docker_quiet exec "$app_id" node --input-type=module -e "$db_probe" "$identity_sql") == "$app_target" ]]
      old_level=$(inspect_container "$app_id" '{{range .Config.Env}}{{if eq (index (split . "=") 0) "LOG_LEVEL"}}{{index (split . "=") 1}}{{end}}{{end}}')
      case $old_level in
        ''|info|debug|trace) ;;
        *) fail 'The running app does not emit info shutdown logs. See the Operations guide before changing its logging.' ;;
      esac
      docker_quiet logs --tail 0 "$app_id" >/dev/null ||
        fail 'The running app logs cannot be read. See the Operations guide before changing its log driver.'
      check_postgres
      check_config
      stop_requested=$(docker_quiet info --format '{{.SystemTime}}')
      [[ $stop_requested == ????-??-??T* ]]
      save_state
      docker_quiet stop -t 45 "$app_id" >/dev/null
    fi
    check_shutdown "$app_id" "$stop_requested" "$started" "$(app_execution "$app_id")" || fail 'The exact old-app graceful stop could not be confirmed. Keep it stopped and review recovery.'
  fi

  stage='creating or validating the pre-update backup'
  check_postgres
  [[ $(pg_query "$identity_sql") == "$identity" ]]
  if [[ ! -e $backup && ! -L $backup ]]; then
    [[ $phase == prepare && $current_app == "$app_id" && $(read_history) == "$source_history" ]] ||
      fail 'The recorded pre-update backup is missing. Preserve the database and investigate.'
    create_backup
  fi
  [[ -d $backup && ! -L $backup ]]
  { read -r backup_date; backup_source=$(cat); } < "$backup/context.txt"
  [[ $backup_date =~ ^utc=[0-9]{8}T[0-9]{6}Z$ && $backup_source == "$(backup_context)" ]]
  (cd -- "$backup" && [[ $(sha256sum database.dump archive-toc.txt context.txt) == "$(< checksums.sha256)" ]]) ||
    fail 'The pre-update backup does not match its recorded contents.'
  printf 'Verified backup: %s\n' "$backup"
fi

stage='applying and verifying WEFT database migrations'
check_config
check_postgres
[[ $(pg_query "$identity_sql") == "$identity" ]]
check_current_app
if [[ -n $app_id && $current_app == "$app_id" ]]; then
  [[ $(inspect_container "$app_id" '{{.State.Status}} {{.State.StartedAt}}') == "exited $started" ]]
fi
if [[ $phase == prepare ]]; then
  phase=migrate
  save_state
fi
if [[ $history != "$target_history" ]]; then
  [[ $phase == migrate && $(read_history) == "$source_history" ]]
  app_command app node dist/migrate.js >/dev/null
fi
[[ $(read_history) == "$target_history" ]]

stage='registering Discord commands for the selected scopes'
if $global; then
  check_config
  app_command app node dist/deploy-commands.js --global >/dev/null
fi
for guild in "${guilds[@]}"; do
  check_config
  app_command -e "DISCORD_GUILD_ID=$guild" app node dist/deploy-commands.js >/dev/null
done

stage='creating the prepared app without starting it'
check_config
check_postgres
[[ $(pg_query "$identity_sql") == "$identity" ]]
check_current_app
if [[ -n $current_app ]]; then
  case $(inspect_container "$current_app" '{{.State.Status}}') in
    created|exited) ;;
    *) fail 'An app is already running. Keep it stopped and review recovery.' ;;
  esac
fi
phase=launch
save_state
if [[ -n $current_app ]]; then docker_quiet rm "$current_app" >/dev/null; fi
# Include the dependency in the app's Compose hash without replacing PostgreSQL.
compose up --no-start --no-recreate --pull never --no-build app >/dev/null
check_postgres
created_id=$(container_id app)
[[ $(inspect_container "$created_id" '{{.Image}} {{.State.Status}}') == "$selected_image created" ]]
docker_quiet update --restart=no "$created_id" >/dev/null

stage='starting the selected app and waiting for readiness'
starting_id=$created_id
docker_quiet start "$created_id" >/dev/null
starting_at=$(inspect_container "$created_id" '{{.State.StartedAt}}')
[[ $starting_at == ????-??-??T* && $starting_at != 0001-* ]]
wait_healthy "$created_id" || fail 'The selected app did not reach readiness.'

stage='enabling restart and recording the verified Compose image'
check_postgres
docker_quiet update --restart=unless-stopped "$postgres_id" "$created_id" >/dev/null
[[ $(inspect_container "$created_id" '{{.State.Status}} {{.State.Health.Status}}') == 'running healthy' ]]
temporary=$(mktemp .weft-deploy.tmp.XXXXXX)
printf '%s\nservices:\n  app:\n    image: %s\n' "$override_header" "$selected_image" > "$temporary"
mv -T -- "$temporary" "$override"
rm -- "$state_file"
starting_id=''
printf 'WEFT is ready. Inspect the deployment with docker compose ps.\n'
