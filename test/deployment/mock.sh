#!/usr/bin/env bash
set -euo pipefail
root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp "$root/deploy.sh" "$root/compose.yaml" "$tmp"
touch "$tmp/test.conf"
export MOCK_STATE=$tmp/state
export PATH=$tmp:$PATH
export MOCK_FAILURE MOCK_OLD_VERSION

cat > "$tmp/docker" <<'MOCK'
#!/usr/bin/env bash
set -eu
app=$(printf 'a%.0s' {1..64}) pg=$(printf 'b%.0s' {1..64}) lock=$(printf 'c%.0s' {1..64})
replacement=$(printf 'f%.0s' {1..64})
old=sha256:$(printf 'd%.0s' {1..64}) new=sha256:$(printf 'e%.0s' {1..64}) digest=sha256:$(printf 'f%.0s' {1..64})
initial_history=1:${old#sha256:}
history=$initial_history$'\n'2:${new#sha256:}
if [[ $MOCK_OLD_VERSION == 0.9.0 ]]; then history=$initial_history; fi
identity='["test", "test", "123", 45, 18]'
state=$MOCK_STATE
event() { printf '%s\n' "$*" >> "$state/events"; }
reject() {
  if [[ $MOCK_FAILURE == "$1" ]]; then echo do-not-print-test-secret >&2; exit 1; fi
}
probe() { printf '123456789012345678\n%s\n' "$identity"; }

case $1 in
  compose)
    shift
    if [[ $1 == version ]]; then echo 2.24.4; exit; fi
    while [[ $1 == --* || $1 == -f ]]; do shift 2; done
    case $1 in
      config)
        case ${2:-} in
          --quiet) reject config ;;
          --format) printf '{\n  "name": "weft-test",\n  "services": {\n    "app": {\n      "image": "ghcr.io/cludewn/weft:v0.1.0"\n    }\n  }\n}\n' ;;
          --hash) printf 'app app-hash\npostgres pg-hash\n' ;;
          '') printf 'name: weft-test\nservices:\n  app:\n    image: ghcr.io/cludewn/weft:v0.1.0\n  postgres:\n    image: postgres:18-bookworm\n' ;;
        esac ;;
      ps)
        if [[ ${*: -1} == postgres && -f $state/pg ]]; then echo "$pg"; fi
        if [[ ${*: -1} == app && -f $state/app ]]; then
          if [[ -f $state/replacement ]]; then echo "$replacement"; else echo "$app"; fi
        fi ;;
      up)
        if [[ ${*: -1} == app ]]; then
          [[ $WEFT_IMAGE == "$new" && " $* " == *' --pull never '* ]]
          event create-app; reject create; echo created > "$state/app"; touch "$state/replacement"
          rm -f -- "$state/app-start" "$state/app-exit" "$state/app-finish" "$state/app-policy"
        else
          event postgres-up; reject postgres; echo created > "$state/pg"; reject postgres-response-lost
        fi ;;
      run)
        [[ $WEFT_IMAGE == "$new" && " $* " == *' --no-deps '* ]] || exit 98
        case " $* " in
          *' dist/migrate.js ')
            event migrate; reject migration
            if [[ $MOCK_FAILURE == pause-migrate ]]; then
              for ((attempt = 0; attempt < 150; attempt++)); do
                [[ -f $state/release-gate ]] && break
                sleep 0.1
              done
              test -f "$state/release-gate"
            fi
            touch "$state/migrated" ;;
          *' dist/deploy-commands.js --global ') event register-global; reject global ;;
          *' dist/deploy-commands.js ')
            for arg in "$@"; do
              if [[ $arg == DISCORD_GUILD_ID=* ]]; then event "register-guild ${arg#*=}"; fi
            done
            reject guild ;;
          *) event target-db-probe; reject database; probe ;;
        esac ;;
      *) exit 97 ;;
    esac ;;
  ps)
    if [[ $* == *volume=* && $MOCK_FAILURE == foreign-attachment ]]; then echo "$app"
    elif [[ $* != *oneoff* && -f $state/pg ]]; then echo "$pg"; fi ;;
  volume)
    case $2 in
      inspect)
        if [[ $* == *io.github.cludewn.weft.setup* ]]; then cat "$state/volume"
        else reject volume; echo 'weft-test postgres-data local'; fi ;;
      create)
        event volume-create
        for arg in "$@"; do
          if [[ $arg == io.github.cludewn.weft.setup=* ]]; then printf '%s\n' "${arg#*=}" > "$state/volume"; fi
        done ;;
      ls) if [[ -f $state/volume || $MOCK_FAILURE == orphan-volume ]]; then echo weft-test_postgres-data; fi ;;
    esac ;;
  network) : ;;
  pull) event pull; reject pull; echo "Digest: $digest" ;;
  image) [[ ${*: -1} == *@"$digest" || ${*: -1} == ghcr.io/cludewn/weft:v0.1.0 ]]; echo "$new" ;;
  create) event lock; reject lock; mkdir "$state/held-lock"; echo "$lock" ;;
  rm)
    if [[ $2 == "$lock" ]]; then rmdir "$state/held-lock"; event unlock
    else [[ $2 == "$app" || $2 == "$replacement" ]]; rm "$state/app"; fi ;;
  run)
    if [[ $* == *'readFileSync(0,'* ]]; then cat >/dev/null; event config-probe; reject config-probe; echo 123456789012345678
    elif [[ " $* " == *" $old "* ]]; then printf '%s\nruntime\n%s\n' "$MOCK_OLD_VERSION" "$initial_history"
    else printf '0.1.0\nruntime\n%s\n' "$history"; fi ;;
  inspect)
    id=${*: -1}
    case $5 in
      *working_dir*) printf '%s\n' "$PWD" ;;
      *config-hash*) if [[ $MOCK_FAILURE == pg-config ]]; then echo other; else echo pg-hash; fi ;;
      *Mounts*) echo 'volume weft-test_postgres-data true' ;;
      *Config.Env*) if [[ $MOCK_FAILURE == log-level ]]; then echo warn; else echo info; fi ;;
      '{{.Image}}') if [[ $id == "$replacement" ]]; then echo "$new"; else echo "$old"; fi ;;
      '{{.Image}} {{.State.Status}}') printf '%s %s\n' "$new" "$(< "$state/app")" ;;
      '{{.State.Status}}') if [[ $id == "$pg" ]]; then cat "$state/pg"; else cat "$state/app"; fi ;;
      '{{.State.Status}} {{.State.Health.Status}}')
        if [[ $id == "$replacement" && $MOCK_FAILURE == readiness ]]; then echo 'running unhealthy'; else echo 'running healthy'; fi ;;
      '{{.State.Status}} {{.State.Health.Status}} {{.State.StartedAt}}') echo 'running healthy 2026-12-10T00:00:00Z' ;;
      '{{.State.StartedAt}}')
        if [[ $id == "$replacement" ]]; then cat "$state/app-start"; else echo '2026-12-10T00:00:00Z'; fi ;;
      '{{.State.Status}} {{.State.StartedAt}}')
        if [[ $id == "$pg" && $(cat "$state/pg") == created ]]; then echo 'created 0001-01-01T00:00:00Z'
        elif [[ $id == "$pg" ]]; then echo 'running 2026-12-10T00:00:00Z'
        else printf '%s 2026-12-10T00:00:00Z\n' "$(cat "$state/app")"; fi ;;
      *State.ExitCode*State.FinishedAt*)
        code=0 started=2026-12-10T00:00:00Z finished=2026-12-10T00:00:03Z policy=unless-stopped
        if [[ $id == "$replacement" ]]; then
          started=0001-01-01T00:00:00Z policy=no
          if [[ -f $state/app-start ]]; then started=$(< "$state/app-start"); fi
          if [[ -f $state/app-exit ]]; then code=$(< "$state/app-exit"); fi
          if [[ -f $state/app-finish ]]; then finished=$(< "$state/app-finish"); fi
          if [[ -f $state/app-policy ]]; then policy=$(< "$state/app-policy"); fi
        elif [[ $MOCK_FAILURE == exit-code ]]; then code=137; fi
        printf '%s %s %s %s %s\n' "$(< "$state/app")" "$code" "$started" "$finished" "$policy" ;;
      *) exit 96 ;;
    esac ;;
  stop)
    event stop-app; reject stop; echo exited > "$state/app"
    if [[ $MOCK_FAILURE == readiness && ${*: -1} == "$replacement" ]]; then
      echo 1 > "$state/app-exit"
      echo '2026-12-10T00:00:06Z' > "$state/app-finish"
    fi ;;
  info) echo '2026-12-10T00:00:01Z' ;;
  logs)
    if [[ $2 == --tail ]]; then reject log-driver
    elif [[ ${*: -1} == "$replacement" ]]; then
      printf '%s %s\n' "$4" "$6" >> "$state/log-range"
      reject manual-log-driver
      if [[ $MOCK_FAILURE != no-target-log ]]; then
        stamp=2026-12-10T00:00:05Z
        if [[ $MOCK_FAILURE == stale-target-log ]]; then stamp=2026-12-10T00:00:02Z; fi
        if [[ ! $stamp < "$4" && ! $stamp > "$6" ]]; then printf '%s {"event":"shutdown_completed"}\n' "$stamp"; fi
      fi
    elif [[ $MOCK_FAILURE != shutdown ]]; then printf '2026-12-10T00:00:02Z {"event":"shutdown_completed"}\n'; fi ;;
  exec)
    case " $* " in
      *' pg_isready -q -t 1 -h postgres -p 5432 '*)
        event pg-tcp
        reject tcp-timeout
        if [[ $MOCK_FAILURE == tcp-delayed && ! -e $state/tcp-probed ]]; then touch "$state/tcp-probed"; exit 1; fi ;;
      *' psql '*)
        read -r sql
        case $sql in
          *pg_control_system*) echo "$identity" ;;
          *to_regclass*) reject history; if [[ -f $state/migrated || -f $state/source ]]; then echo t; else echo f; fi ;;
          *__drizzle_migrations*) if [[ -f $state/migrated ]]; then echo "$history"; else echo "$initial_history"; fi ;;
          *to_regnamespace*) echo t ;;
        esac ;;
      *' pg_dump '*) event dump; reject dump; echo archive ;;
      *' pg_restore --list '*)
        event list; reject archive
        printf '%s\n' '1; TABLE public test role' '2; TABLE drizzle __drizzle_migrations role' '3; SCHEMA - pgboss role' ;;
      *' pg_restore --file=/dev/null '*) event decode; reject decode ;;
      *' node '*) reject old-identity; probe ;;
      *) exit 95 ;;
    esac ;;
  update)
    event "policy $2"
    if [[ $2 == --restart=unless-stopped ]]; then reject promote; else reject policy; fi
    printf '%s\n' "${2#*=}" > "$state/app-policy" ;;
  start)
    if [[ $2 == "$pg" ]]; then event start-postgres; echo running > "$state/pg"
    else
      event start-app; reject start; echo running > "$state/app"
      echo '2026-12-10T00:00:04Z' > "$state/app-start"
    fi ;;
  *) exit 94 ;;
esac
MOCK
chmod +x "$tmp/docker"

MOCK_REAL_SLEEP=$(type -P sleep)
export MOCK_REAL_SLEEP
cat > "$tmp/sleep" <<'MOCK'
#!/usr/bin/env bash
if [[ ${MOCK_FAILURE:-} != tcp-timeout ]]; then exec "$MOCK_REAL_SLEEP" "$@"; fi
MOCK
chmod +x "$tmp/sleep"

prepare() {
  rm -rf -- "$MOCK_STATE" "$tmp/weft-backups"
  rm -f -- "$tmp/.weft-deploy.pending" "$tmp/compose.override.yaml"
  mkdir "$MOCK_STATE"
  touch "$MOCK_STATE/events"
  MOCK_FAILURE=$2 MOCK_OLD_VERSION=${3:-0.1.0}
  if [[ $1 == update ]]; then
    echo running > "$MOCK_STATE/pg"
    touch "$MOCK_STATE/source"
    echo running > "$MOCK_STATE/app"
  fi
}

deploy() { bash "$tmp/deploy.sh" "$@" --env-file test.conf > "$tmp/output" 2>&1; }
events() { cat "$MOCK_STATE/events"; }
rejects() {
  local forbidden=$1; shift
  if deploy "$@"; then echo "Unexpected success: $* ($MOCK_FAILURE)" >&2; exit 1; fi
  ! grep -q 'do-not-print-test-secret' "$tmp/output" || exit 1
  ! grep -q "$forbidden" "$MOCK_STATE/events" || { events >&2; exit 1; }
}

prepare setup none
deploy setup || { cat "$tmp/output" >&2; exit 1; }
[[ $(events) == $'pull\nlock\nconfig-probe\nvolume-create\npostgres-up\nstart-postgres\npg-tcp\ntarget-db-probe\nmigrate\nregister-global\ncreate-app\npolicy --restart=no\nstart-app\npolicy --restart=unless-stopped\nunlock' ]]

for alternate in compose.override.yml docker-compose.override.yml docker-compose.override.yaml; do
  prepare update none
  printf 'unchanged\n' > "$tmp/$alternate"
  rejects 'pull\|stop-app' update --global
  grep -Fq "auto-select $alternate" "$tmp/output"
  [[ $(< "$tmp/$alternate") == unchanged && -z $(events) ]]
  rm -- "$tmp/$alternate"
done
prepare setup none
ln -s missing "$tmp/compose.override.yml"
rejects pull setup
[[ -L $tmp/compose.override.yml && -z $(events) ]]
rm -- "$tmp/compose.override.yml"

prepare setup postgres-response-lost
rejects start-postgres setup
test -s "$tmp/.weft-deploy.pending"
[[ $(< "$MOCK_STATE/pg") == created ]]
origin=$(< "$MOCK_STATE/volume")
printf 'different\n' > "$MOCK_STATE/volume"
MOCK_FAILURE=none
rejects start-postgres setup
grep -Fq 'Cannot prove this setup owns' "$tmp/output"
printf '%s\n' "$origin" > "$MOCK_STATE/volume"
for failure in foreign-attachment pg-config; do
  MOCK_FAILURE=$failure rejects start-postgres setup
done
printf 'running\n' > "$MOCK_STATE/pg"
rejects 'target-db-probe\|migrate' setup
printf 'created\n' > "$MOCK_STATE/pg"
MOCK_FAILURE=tcp-delayed
deploy setup || { cat "$tmp/output" >&2; exit 1; }
[[ $(grep -cx postgres-up "$MOCK_STATE/events") == 1 && $(grep -cx pg-tcp "$MOCK_STATE/events") == 2 ]]
[[ ! -e $tmp/.weft-deploy.pending && -f $tmp/compose.override.yaml ]]

prepare setup tcp-timeout
rejects 'target-db-probe\|migrate' setup
grep -Fq 'startup limit (120 checks)' "$tmp/output"
[[ $(grep -cx pg-tcp "$MOCK_STATE/events") == 120 ]]

prepare update migration
rejects 'start-app' update --global
touch "$MOCK_STATE/replacement"
echo created > "$MOCK_STATE/app"
MOCK_FAILURE=none
rejects 'register-global\|start-app' update --global
grep -Fq 'complete target migration history' "$tmp/output"

prepare update none
deploy update --global --guild 234567890123456789 --guild 345678901234567890 || { cat "$tmp/output" >&2; exit 1; }
[[ $(events) == $'pull\nlock\nconfig-probe\ntarget-db-probe\nstop-app\ndump\nlist\ndecode\nmigrate\nregister-global\nregister-guild 234567890123456789\nregister-guild 345678901234567890\ncreate-app\npolicy --restart=no\nstart-app\npolicy --restart=unless-stopped\nunlock' ]]
test -s "$tmp"/weft-backups/*/context.txt
test -s "$tmp"/weft-backups/*/database.dump

for failure in config orphan-volume pull lock config-probe postgres database migration global; do
  prepare setup "$failure"
  rejects 'start-app' setup
done
for failure in volume pull lock history old-identity database log-level log-driver; do
  prepare update "$failure"
  rejects 'stop-app' update --global
done
for failure in stop exit-code shutdown dump archive decode; do
  prepare update "$failure"
  rejects 'migrate' update --global
done
for failure in migration global guild create; do
  prepare update "$failure"
  rejects 'start-app' update --global --guild 234567890123456789
done
prepare update readiness
rejects 'policy --restart=unless-stopped' update --skip-registration
[[ $(tail -3 "$MOCK_STATE/events") == $'policy --restart=no\nstop-app\nunlock' ]]

# A failed launch can be retried using the recorded execution even when it exited nonzero.
: > "$MOCK_STATE/events"
MOCK_FAILURE=no-target-log
echo '2026-12-10T00:00:07Z' > "$MOCK_STATE/app-start"
echo '2026-12-10T00:00:09Z' > "$MOCK_STATE/app-finish"
rejects 'register-global\|start-app' update --skip-registration
grep -Fq 'Cannot verify a graceful stop for the target app' "$tmp/output"
echo '2026-12-10T00:00:04Z' > "$MOCK_STATE/app-start"
echo '2026-12-10T00:00:06Z' > "$MOCK_STATE/app-finish"
[[ ! -e $MOCK_STATE/log-range ]]
deploy update --skip-registration || { cat "$tmp/output" >&2; exit 1; }
[[ ! -e $MOCK_STATE/log-range && ! -e $tmp/.weft-deploy.pending ]]

prepare update global
rejects start-app update --global
touch "$MOCK_STATE/replacement"
printf 'exited\n' > "$MOCK_STATE/app"
printf '2026-12-10T00:00:04Z\n' > "$MOCK_STATE/app-start"
printf '2026-12-10T00:00:06Z\n' > "$MOCK_STATE/app-finish"
printf '# Generated by WEFT deploy.sh. Keep this file with the deployment.\nservices:\n  app:\n    image: sha256:%s\n' \
  "$(printf 'd%.0s' {1..64})" > "$tmp/compose.override.yaml"
protected=("$tmp/.weft-deploy.pending" "$tmp/compose.override.yaml" "$tmp"/weft-backups/*/*
  "$MOCK_STATE/pg" "$MOCK_STATE/migrated" "$MOCK_STATE/app" "$MOCK_STATE/app-start" "$MOCK_STATE/app-finish")
for failure in manual-exit-code no-target-log stale-target-log manual-log-driver; do
  MOCK_FAILURE=$failure
  if [[ $failure == manual-exit-code ]]; then echo 137; else echo 0; fi > "$MOCK_STATE/app-exit"
  snapshot=$(sha256sum "${protected[@]}" "$MOCK_STATE/app-exit")
  : > "$MOCK_STATE/events"
  rejects 'register-global\|start-app' update --global
  grep -Fq 'Cannot verify a graceful stop for the target app' "$tmp/output"
  [[ $(events) == $'lock\nunlock' && $(sha256sum "${protected[@]}" "$MOCK_STATE/app-exit") == "$snapshot" ]]
done
grep -xq '2026-12-10T00:00:04Z 2026-12-10T00:00:06Z' "$MOCK_STATE/log-range"
MOCK_FAILURE=none
deploy update --global || { cat "$tmp/output" >&2; exit 1; }
[[ ! -e $tmp/.weft-deploy.pending ]]
grep -Fq "image: sha256:$(printf 'e%.0s' {1..64})" "$tmp/compose.override.yaml"

prepare update global
rejects start-app update --global
touch "$MOCK_STATE/replacement"
echo created > "$MOCK_STATE/app"
MOCK_FAILURE=manual-log-driver
deploy update --global || { cat "$tmp/output" >&2; exit 1; }
[[ ! -e $MOCK_STATE/log-range && ! -e $tmp/.weft-deploy.pending ]]

prepare setup promote
rejects '^never-triggered$' setup
[[ $(tail -3 "$MOCK_STATE/events") == $'policy --restart=no\nstop-app\nunlock' ]]
[[ -f $tmp/.weft-deploy.pending && ! -f $tmp/compose.override.yaml ]]

prepare update global
rejects 'start-app' update --global
[[ -f $tmp/.weft-deploy.pending ]]
original_backup=$(sha256sum "$tmp"/weft-backups/*/database.dump)
: > "$MOCK_STATE/events"
MOCK_FAILURE=none
rejects 'migrate\|start-app' update --skip-registration
printf '\n# Changed release file\n' >> "$tmp/compose.yaml"
rejects 'migrate\|start-app' update --global
cp "$root/compose.yaml" "$tmp/compose.yaml"
deploy update --global || { cat "$tmp/output" >&2; exit 1; }
[[ $(sha256sum "$tmp"/weft-backups/*/database.dump) == "$original_backup" ]]
! grep -Eq '^(pull|migrate|dump)$' "$MOCK_STATE/events" || exit 1

prepare update none
rejects 'pull' update
prepare update none 0.2.0
rejects 'stop-app' update --skip-registration
prepare update none 0.9.0
rejects 'stop-app' update --global
prepare update none 0.9.0
deploy update --skip-registration --from-v0.9.0 "sha256:$(printf 'd%.0s' {1..64})"
prepare setup none
exec 8< "$tmp"
flock -n 8
rejects 'pull' setup
exec 8<&-

for signal in TERM KILL; do
  prepare setup pause-migrate
  bash "$tmp/deploy.sh" setup --env-file test.conf > "$tmp/output" 2>&1 &
  pid=$!
  for ((attempt = 0; attempt < 150; attempt++)); do
    grep -qx migrate "$MOCK_STATE/events" && break
    sleep 0.1
  done
  grep -qx migrate "$MOCK_STATE/events"
  kill -s "$signal" "$pid"
  touch "$MOCK_STATE/release-gate"
  status=0
  wait "$pid" 2>/dev/null || status=$?
  if [[ $signal == TERM ]]; then [[ $status == 143 ]]; else [[ $status == 137 ]]; fi
  for ((attempt = 0; attempt < 150; attempt++)); do
    [[ -f $MOCK_STATE/migrated ]] && break
    sleep 0.1
  done
  [[ -f $MOCK_STATE/migrated && -d $MOCK_STATE/held-lock && -f $tmp/.weft-deploy.pending ]]
  ! grep -Eq '^(unlock|start-app|register-global)$' "$MOCK_STATE/events" || exit 1
  MOCK_FAILURE=none
  rejects 'start-app' setup
  # Simulate operator removal after the interrupted one-shot has completed.
  rmdir "$MOCK_STATE/held-lock"
  deploy setup || { cat "$tmp/output" >&2; exit 1; }
  [[ $(grep -cx migrate "$MOCK_STATE/events") == 1 ]]
done
printf 'Deployment control flow and failure cases passed (mock Docker).\n'
