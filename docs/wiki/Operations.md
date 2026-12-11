# Operations

[Home](Home) · [Command reference](Command-Reference) · [Troubleshooting](Troubleshooting) · [日本語](Operations-ja)

This page is for the host operator maintaining an installed WEFT. Keep one active application instance. Keep PostgreSQL running during graceful application stops and migrations.

Use the checks below for daily operation, [verify a stop](#stop-and-verify) before maintenance, or follow the [upgrade sequence](#upgrade-in-order). After starting again, [inspect delayed work](#restart-and-delayed-work) as well as readiness.

<a id="observe-health-and-logs"></a>

## Check normal operation

1. From the intended Compose checkout, run `docker compose ps` and check container state.
2. Run the [container-local readiness check](Installation-and-Setup#verify-the-first-run).
3. Follow [application-log checks](#inspect-operation-logs) to inspect startup, execution-result and shutdown events in private logs.
4. If the app has restarted or been updated, follow [the delayed-work checks](#restart-and-delayed-work) before replacing work that appears missing.

| Endpoint / response state | HTTP status / response          | What it confirms                                                                                     |
| ------------------------- | ------------------------------- | ---------------------------------------------------------------------------------------------------- |
| `GET /health/live`        | 200, `{"status":"alive"}`       | The local listener responds; no dependency checks.                                                   |
| `GET /health/ready`       | 200, `{"status":"ready"}`       | Startup reached `READY`, Discord is currently ready and a read-only DB query succeeded.              |
| Readiness unavailable     | 503, `{"status":"unavailable"}` | At least one readiness condition was not established; use the application logs below to investigate. |

Readiness does not confirm that a reservation ran or that Discord matches saved state. If unavailable, use [startup and readiness troubleshooting](Troubleshooting#startup-migration-or-readiness-failure). Keep logs private: never publish configuration, tokens, connection strings, message content or raw error dumps. [Health-check limits](#health-check-limits) explain the observation and probe timing.

<a id="inspect-operation-logs"></a>

## Investigate an operation in application logs

The host operator can read the app container's structured JSON logs. From the intended Compose project, start with this read-only command and adjust `30m` to include the original operation and any restart:

```sh
docker compose logs --since 30m --no-color app
```

Use your deployment's explicit project/settings/file selections here too. Read the `event` field, then compare the operation time and any recorded `guildId`, `threadId`, `scheduledActionId` or `occurrenceId` with the response you kept. Not every event contains all IDs. These logs describe WEFT's processing; they are separate from [database audit history](Audit-and-Privacy#audit-storage-reference) and Discord notices.

- **Startup or shutdown:** `application_ready` marks completed startup; `startup_step_failed` names the failed `startupStep`. `shutdown_completed` or `shutdown_timed_out` helps assess a stop.

- **A close/open result that remains unclear:** `thread_lifecycle_failed` or `thread_lifecycle_outcome_unknown` identifies the thread, operation and `failureCode`. Events beginning `thread_lifecycle_reconciliation_` describe WEFT reading Discord again to confirm a result; warnings can report an unavailable resource, rejected read or scheduled retry. They do not by themselves prove the original change was rejected.

- **Automatic close:** `automatic_close_candidate_execution_failed` identifies a target, `outcome` and `failureCode`; `automatic_close_sweep_scan_failed` means a candidate-page read failed. `automatic_close_sweep_completed` is an aggregate and is omitted when there are no candidates.

- **Scheduled close execution:** `scheduled_thread_close_execution_finished` includes `scheduledActionId`, `outcome`, and `reason` or `failureCode` when applicable. Compare it with the actual thread and reservation.

- **Repair of saved close reservations:** `scheduled_thread_close_startup_recovery_completed` and `scheduled_thread_close_runtime_reconciliation_completed` summarize startup/periodic checks that restore execution requests for saved reservations. Their `_failed` counterparts identify failed checks. A completed sweep is not proof that a particular thread closed.

- **Scheduled/recurring posts:** `scheduled_message_execution_finished` identifies the schedule and outcome; `recurring_execution_finished` identifies an occurrence and outcome. `recurring_execution_unconfirmed` means its result could not be established. Compare with list/status and the actual destination before replacing a post.

- **Missing audit notice:** `audit_notification_delivery` records a notification that was not delivered; read `source`, `auditId` and `outcome`, plus destination/guild IDs when present. It does not report failure of the original administrative operation.

The default `LOG_LEVEL=info` omits debug-only detail, including `thread_lifecycle_pending` and individual processing steps. Higher configured thresholds omit more events; old container logs may also be unavailable. A missing line is not proof of success, failure or no work in progress. Do not restart or change log settings merely to reproduce an uncertain mutation. If response, current Discord state and available logs do not resolve it, preserve those observations and have a database-capable operator investigate the relevant saved records. There is no slash command for complete lifecycle progress or audit-history search.

Keep logs private. Share only the relevant, safely redacted event fields; never publish credentials, payloads or complete configuration.

<a id="stop-and-verify"></a>

## Stop the app and confirm graceful completion

From the intended Compose project:

```sh
stop_started_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
docker compose stop -t 45 app
docker compose ps -a app
docker compose ps postgres
docker compose logs --since "$stop_started_at" --no-color app
```

Require the app to be stopped with exit 0 and a matching `shutdown_completed` for this stop, while
PostgreSQL remains running. `docker compose stop` success alone does not confirm a graceful drain.
WEFT has one shared 30-second shutdown deadline; the container allows 45 seconds. Deadline expiry
or cleanup failure exits nonzero; it does not establish whether in-flight work succeeded. Investigate an
uncertain or failed shutdown before backup, restore or update.

## Upgrade in order

Review the target release notes and choose all Discord scopes already in use. Keep the original deployment directory, private settings, Compose project name and PostgreSQL volume. Replace the three release files in that directory with the target release's `compose.yaml`, `.env.example` and `deploy.sh`, using the [release download procedure](Installation-and-Setup#prepare-the-checkout-and-configuration) with the target tag. Keep your existing `.env`. If you use a custom project name or settings file, pass the same `--project-name NAME` and `--env-file FILE` values on each invocation.

Before updating, reconcile `WEFT_IMAGE` in your shell and private settings file. To use the new release default, remove its old assignment from that file and run `unset WEFT_IMAGE` in the same shell you will use for deployment. To select an image explicitly, use the intended tag or digest. An exported shell value takes precedence over the file, so unset it if the file should select the image. Keep the other private settings and the generated `compose.override.yaml`.

```sh
bash deploy.sh update --global
```

Use `--guild ID` for each Guild scope in use, and add `--global` if you also use Global. Both scopes are independent; the script cannot infer which definitions are in use. Choose `--skip-registration` only after confirming the target needs no command changes in any active scope.

The script prepares and pins the image before stopping the old app. It compares the Compose project, working directory, PostgreSQL 18 cluster/database identity, role, volume, configured Discord Application ID and applied WEFT migration history. It verifies status 0 and a fresh `shutdown_completed` for the old container while PostgreSQL stays healthy. With the app stopped it writes a full custom-format archive, TOC and source/target context under the private `weft-backups/` directory. It checks the required schemas and decodes the archive before promoting the backup. Copy this verified backup to protected storage and practice [restoring in isolation](Backup-and-Recovery#private-storage-and-restore-drills).

The selected image runs the migration and each requested registration before the app starts. Afterwards, [check readiness and delayed work](#restart-and-delayed-work). Normal startup continues to leave WEFT migrations and command registration to the one-shot commands. PostgreSQL's pg-boss schema is owned by the scheduler.

Use `docker compose stop -t 45 app` and `docker compose start app` for routine maintenance with PostgreSQL running. `start` reuses the prepared container. Use the same project/settings flags for Compose. Keep the generated `compose.override.yaml` when replacing release files. Compose discovers it by default. If specifying files explicitly, use `-f compose.yaml -f compose.override.yaml`. With unchanged settings and the override loaded, `docker compose up -d` retains the pinned image and the same containers. Avoid `up`, `pull`, and app recreation as substitutes for an update. A stopped app stays stopped across the normal daemon restart with `unless-stopped`. Unexpected process exits can restart a prepared app. Docker does not wait for PostgreSQL's Compose health condition during daemon-driven restarts. WEFT validates its own dependencies; early failures may still require investigation and a manual start. Health changes alone do not trigger a Docker restart.

<a id="migrate-an-existing-source-build"></a>

## Move an existing source-build deployment to the release image

Work in the **original Compose project directory**. Verify the live app and PostgreSQL, their Compose project and volume, and the source image and revision in your deployment records. Keep the PostgreSQL settings and private file. Put the target release files in that same directory. Use your original project name explicitly if it differs from the default. If the original project or directory identity cannot be established, stop and reconcile it before proceeding. A renamed checkout can select an empty project.

For the development release v0.9.0 (revision `4fb0391b34318c1a43a8a3344c9245de6828b6c5`), use the **full running source image ID** from the original project. Compare it with the recorded deployment and verify the source was built from the stated revision. With the original project/file flags if applicable, obtain the ID from the original app:

```sh
docker inspect --format '{{.Image}}' "$(docker compose ps -q app)"
bash deploy.sh update --global --from-v0.9.0 'sha256:REPLACE_WITH_RECORDED_ID'
```

Replace the example ID and choose the scopes actually in use. The exception applies only to this v0.9.0 → v0.1.0 transition. It requires matching compiled runtime files, package dependency declarations and migration files in both images, and matching applied migration history. The source revision was checked against the v0.1.0 implementation base, including the dependency lockfile. The script cannot prove that an unlabelled image came from your recorded checkout. Custom or unverified builds with different artifacts need a separate compatibility review. Other downgrades remain unsupported.

<a id="recover-a-failed-deployment"></a>

## Recover a failed setup or update

Resolve a temporary failure and rerun the same `setup` or `update` command in the same directory, with the same release, target and registration scopes. Keep the private `.weft-deploy.pending` file, generated `compose.override.yaml`, and backups. A retry uses the recorded image even if a tag moved. You can repair connection or authentication settings. The database and configured Discord Application ID must still match.

Compose auto-discovers `compose.override.yml`, `docker-compose.override.yml`, and `docker-compose.override.yaml`. Deployment rejects these alternate names before pulling or stopping services. Review and move your files yourself before deploying. Keep the generated `compose.override.yaml`.

- An update retry verifies the source shutdown, backup provenance and checksums, database identity, and applied migration history. It reuses the pre-update archive and skips migrations when the complete target history is already applied. If registration was interrupted, it reapplies the intended definitions to each explicitly selected scope.
- If stop evidence is missing, the confirmed backup is unavailable or damaged, identities changed, migration history is unknown, or an app is running and its state is unverified, the script stops. Check `docker compose ps -a` and the reported stage. Keep the app stopped and use [Backup and recovery](Backup-and-Recovery) to determine database state and review external Discord effects. Treat `.partial.` directories as incomplete. Preserve the pre-update archive and only restore a matching verified database and app release when recovery requires it.
- Retrying uses the same startup gate. The container is created before start and automatic restart stays disabled until readiness. If an interrupted attempt left the target running, inspect the app and its database before choosing a recovery action.

### When shutdown evidence is unavailable

The running old container needs `LOG_LEVEL=info`, `debug`, or `trace` and a logging driver readable through `docker logs`. Editing settings does not change a running container. Record its old image ID and schedule maintenance before updating. Use the normal stop and available operational evidence to verify termination. Investigate any unverified stop first. If `.weft-deploy.pending` exists, keep the original container and record. Recreating the old app changes the container ID and cannot complete the pending update. Follow [the pending-operation recovery steps](#return-to-routine-operations).

If no operation is pending, such as after a check rejected the update before stopping the app, keep the existing database and use the **same old image** and the gated startup below to recreate the app with working logging. After verifying readiness, start a new update.

### When manual creation is necessary

Proceed only after verifying the database, image, migration and command registration. Remove the verified stopped app container by ID with `docker rm ID`. Keep PostgreSQL running and create the app with `docker compose up --no-start --no-recreate --no-build --pull never app` using files that select the verified image. To select a recorded old image, use `WEFT_IMAGE=sha256:... docker compose -f compose.yaml ...` with the original project and settings flags. Use `docker compose ps -aq app` and `docker inspect` to confirm the created container ID, expected image and unstarted state. Run `docker update --restart=no ID` and `docker start ID`. Enable `docker update --restart=unless-stopped ID` only after [readiness](Installation-and-Setup#verify-the-first-run) succeeds. If a readiness or policy step fails, run `docker update --restart=no ID` and `docker stop -t 45 ID`, then verify the stopped state.

The deployment directory is locked with `flock`. A stopped `<project>-weft-deploy-lock` container provides exclusivity on the selected Engine and project. Manual Compose commands and external DB writers do not participate. After an interrupt or forced termination, confirm the previous script, one-shot containers and migrations have finished before removing that specific stopped lock with `docker rm <project>-weft-deploy-lock`. Keep the volumes and deployment records, then rerun the same command.

### When the PostgreSQL create response was lost

Rerun setup if the script can match the unstarted PostgreSQL container and volume with the setup's record. Initial startup checks Compose health and polls TCP on `postgres:5432` up to 120 times. Authentication, database identity and migration history are checked separately.

If ownership cannot be proved, record `docker compose ps -a`, the PostgreSQL mounts and volume labels on the original Engine and project. Preserve those resources. Do not edit the record or relabel a volume to force adoption. For a clean installation, use a separate directory, unused project name and available host database port. If the existing database may contain data, verify its source and use [Backup and recovery](Backup-and-Recovery) to test a trusted archive in a separate restore target before deciding on a cutover. Preserve the original database.

### Return to routine operations

1. While deployment is pending, avoid ordinary `docker compose start` and `up`. The existing container or the previous override can start the old release. Verify the original project, database, role, volume, target image and pre-update archive.
2. If you already started a target app manually, disable its restart policy, identify it by container ID and stop it with the normal 45-second grace period. The original `setup` or `update` command requires exit code 0 and a readable `shutdown_completed` log from that container's latest execution. If the evidence is missing, keep the app stopped and retain its logs, the backup and the pending record. Do not restart the app to produce a replacement log. An unstarted target can be retried. After a failed launch, the script can also retry the exact execution it recorded stopping with restart disabled. If the script is forcibly terminated after readiness and before completion, that record may be absent. If the app's log level suppresses `shutdown_completed`, a later clean exit can still leave too little evidence to resume. Follow step 4 in that case.
3. After the migration checkpoint, rerun the original `setup` or `update`. The script checks the stopped target image and complete migration history, verifies the original archive for updates, and reapplies the original registration scopes. It checks readiness, enables restart, updates the pin and clears the pending record.
4. If those checks block resumption, preserve the private record and archive. Recover the original evidence or use a separately identified restore target. If retiring the original project, wait for the prior operation and one-off containers to finish and verify the replacement before archiving the old record, configuration and backups privately under the original project name. Do not erase a pending record to bypass the checks.

For a manual restore with no pending operation, verify the restored project, database, volume and matching image, then confirm migration, registration and protected backup storage. Follow [gated startup](#when-manual-creation-is-necessary). After readiness, set `docker update --restart=unless-stopped POSTGRES_CONTAINER_ID` for the verified PostgreSQL container and confirm both restart policies with `docker inspect`. If the pin needs to change, compare the running app's `.Image` with the recorded target image ID, then atomically write the following private `compose.override.yaml` in the deployment directory. Run this with the deployment idle. If an override conflicts, review and move it yourself before retrying.

```bash
# Record the verified image ID from docker inspect --format '{{.Image}}' APP_CONTAINER_ID.
image_id='sha256:REPLACE_WITH_VERIFIED_ID'
(
  set -e
  [[ $image_id =~ ^sha256:[0-9a-f]{64}$ ]]
  refuse() { printf '%s\n' "$*" >&2; exit 1; }
  exec 9< .
  flock -n 9 || refuse 'Wait for the active deployment operation to finish.'
  [[ ! -e .weft-deploy.pending && ! -L .weft-deploy.pending ]] ||
    refuse 'A pending deployment record exists. Follow the pending-operation recovery procedure.'

  override=compose.override.yaml
  header='# Generated by WEFT deploy.sh. Keep this file with the deployment.'
  for alternate in compose.override.yml docker-compose.override.yml docker-compose.override.yaml; do
    [[ ! -e $alternate && ! -L $alternate ]] || refuse "Compose can auto-select $alternate. Review or move it before retrying."
  done
  [[ ! -L $override ]] || refuse "$override must not be a symbolic link."
  if [[ -e $override ]]; then
    [[ -f $override ]] || refuse "$override is not a regular file."
    mapfile -t pinned < "$override"
    [[ ${#pinned[@]} == 4 && ${pinned[0]} == "$header" && ${pinned[1]} == services: &&
      ${pinned[2]} == '  app:' && ${pinned[3]} =~ ^'    image: 'sha256:[0-9a-f]{64}$ ]] ||
      refuse "A custom $override exists. Review or move it before retrying."
  fi

  umask 077
  file=$(mktemp .weft-deploy.tmp.XXXXXX)
  trap 'rm -f -- "$file"' EXIT
  printf '%s\nservices:\n  app:\n    image: %s\n' "$header" "$image_id" > "$file"
  mv -T -- "$file" "$override"
)
```

Handle any retained lock from a finished operation as described above. Before routine operations, use the original project and settings flags with `docker compose ps` and `docker compose config --images` to confirm the project and the pin. Use the ordinary `deploy.sh update` for the next update.

<a id="restart-and-delayed-work"></a>

## Check delayed work after restart

1. Confirm readiness and inspect startup/recovery logs using [the normal-operation checks](#observe-health-and-logs).
2. In each original posting channel, run [`/message schedule list`](Commands-Message#message-schedule-list) with no options. For a reservation you need to investigate, run [`/message schedule status`](Commands-Message#message-schedule-status) with its saved schedule ID in `id`. Completed or cancelled reservations are absent from the list; use a retained ID to inspect them. Check the actual destination and any result message link before creating replacement work.
3. Inside a thread with a reserved close, run [`/thread status`](Commands-Thread#thread-status) with no options. Check its current reservation, then inspect the actual archive state. Status does not list every pending lifecycle operation.

These Discord checks require the commands' current actor permissions. Consult [scheduled messages](Scheduled-Messages#read-the-status-and-verify-delivery) and [scheduled thread close](Scheduled-Thread-Close) for the result-specific next action. Restart does not guarantee that every overdue action runs:

- Startup checks saved reservations and repairs their execution requests before accepting commands; the first periodic sweep need not finish before readiness.
- Automatic-close baseline repair is best effort.
- Unfinished thread operations are tracked in the running app while Discord requests and result confirmation settle. A process exit loses that tracking; stopping cannot guarantee all effects finish. Check the original response, current thread and available logs after restart before another change.
- [Scheduled closes](Scheduled-Thread-Close#execution-and-downtime) and [messages](Scheduled-Messages#late-work-restart-and-retries) follow different recovery policies.
- Bulk-selection and list controls are invalidated. Inspect unconfirmed sends before scheduling replacements.

If checks fail, follow [Troubleshooting](Troubleshooting#startup-migration-or-readiness-failure). For data recovery, use [Backup and recovery](Backup-and-Recovery).

<a id="health-check-limits"></a>

## Details: health checks and logs

The DB observation waits at most 2 seconds. Readiness does not inspect queued work, repair anything, prove Discord consistency or guarantee the next operation.

Compose probes container-local readiness every 30 seconds, allows 5 seconds per probe, marks unhealthy after 3 failures and allows a 60-second startup period. The health port is not published. An unhealthy result calls for investigating the failed condition; it does not establish whether an earlier Discord operation succeeded.

An `unhealthy` container is never restarted solely because of its health status. Engine-driven restarts do not wait for Compose dependency health. [Investigate and resolve the cause](Troubleshooting#startup-migration-or-readiness-failure), then follow [deployment recovery](#recover-a-failed-deployment) if a deployment is pending.
