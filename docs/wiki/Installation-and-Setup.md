# Installation and setup

[Home](Home) · [Command reference](Command-Reference) · [Troubleshooting](Troubleshooting) · [日本語](Installation-and-Setup-ja)

This guide takes you from a Discord application to a running WEFT instance. Self-hosting requires maintaining the host, private configuration, PostgreSQL data and backups.

Published images currently target `linux/amd64`. On ARM64 or another architecture, see [building from source](https://github.com/cludewn/WEFT/blob/main/docs/development.md#source-builds-with-compose).

<a id="prerequisites"></a>

## Prepare the host and deployment

Use Linux with Bash 4.4 or newer, Docker Compose 2.24.4 or newer, and Docker Engine 28.3.3 or newer. Use an Engine release with the security fixes applicable to your environment. The script uses util-linux `flock`, GNU coreutils (`cat`, `chmod`, `date`, `dirname`, `mkdir`, `mktemp`, `mv`, `rm`, `sha256sum`, `sleep`), `grep` and `sed`. The download example uses `curl`. Use the Docker context for the intended local Linux host.

One active WEFT instance can serve multiple Discord servers. It stores settings separately for each server.

<a id="verify-network-isolation"></a>

### Verify network isolation on an Engine below the minimum

The supplied Compose file binds PostgreSQL to `127.0.0.1`. On Docker Engine versions older than 28.0.0, hosts on the same L2 network may be able to reach a port published to localhost. [Docker port publishing](https://docs.docker.com/engine/network/port-publishing/#publishing-ports)

A separate vulnerability affects 28.2.0 through 28.3.2. After `firewalld` reloads, a remote host with a route to the Docker bridge may reach a loopback-published port. Version 28.3.3 fixes this vulnerability. [Moby security advisory](https://github.com/moby/moby/security/advisories/GHSA-x4rx-4gw3-53p4)

If you use an Engine below the minimum, isolate the deployment from untrusted networks. Before deploying, verify that isolation in a disposable test environment:

1. Match the deployment's Docker network, routing and firewall conditions. Start a temporary TCP listener that returns a test response on container port `5432`, using the same loopback bind and host port as the deployment. Use only test data, with no real PostgreSQL instance or credentials.
2. From the Docker host, connect to `127.0.0.1` on the published host port and confirm that the listener returns the test response. Keep the listener running for the remote checks.
3. From hosts on representative untrusted networks, including the same L2 segment where applicable, check each destination separately:
   - The Docker host's address on that network and the published host port.
   - The test container's IP address and container port `5432` over each applicable direct route to the Docker bridge.

   Confirm that the test setup covers every applicable path and that routing on the test hosts matches the deployment topology. Each applicable remote connection attempt must fail. A stopped listener, a missing test path or incorrect routing on a test host makes the result inconclusive.

   On Docker Engine versions older than 28.0.0, separately verify from the deployment's network configuration that the Docker host shares no L2 segment with untrusted hosts. If you cannot confirm L2 separation, upgrade to a security-patched Docker Engine release that meets the [host prerequisites](#prerequisites) before deploying.

4. After relevant firewall reloads, including `firewalld` where used, confirm the local test response again and repeat the isolation check on each applicable remote path. If you cannot confirm isolation, upgrade to a security-patched Docker Engine release that meets the [host prerequisites](#prerequisites) before deploying.
5. Remove the listener, test container and any temporary network resources after testing. Results apply to the conditions tested. Recheck isolation when the Engine, network or firewall configuration changes.

## Create and install the Discord application

1. Create an application in the [Discord Developer Portal](https://discord.com/developers/applications).
   Record the Application ID, and obtain the bot token through the Bot settings. Store it privately.
2. Configure **Guild Install** only. User Install and direct messages are unsupported. Use the
   Discord Provided Link with `bot` and `applications.commands` scopes.
3. For WEFT’s features, select **View Channels**, **Manage Threads**, **Send Messages**,
   **Send Messages in Threads**, **Read Message History**, and **Embed Links**. Do not grant Administrator.
4. Enable **Message Content Intent** under Bot → Privileged Gateway Intents for message-link
   detection. Server Members and Presence intents are unnecessary. Turning preview mode off does
   not dynamically remove this configured runtime intent.
5. Install into the intended server. Review channel overwrites: installation permissions alone do not determine effective access; current roles and channel overwrites also matter. Private threads need actual access; WEFT does not
   automatically join them to make a message send possible.

| Command family                  | Required actor permission |
| ------------------------------- | ------------------------- |
| `/config`                       | Manage Server             |
| `/thread`                       | Manage Threads            |
| `/message`, including schedules | Manage Messages           |

Command visibility is not authorization. WEFT’s own permissions are checked separately; give it the required channel permissions without Administrator.

<a id="prepare-the-checkout-and-configuration"></a>

## Download the release files and prepare private settings

Create a dedicated directory and run these commands from it. They select the v0.1.0 release. Wait until both the tag's files and `ghcr.io/cludewn/weft:v0.1.0` are available. If the image is unavailable, setup stops at the pull. See [Development](https://github.com/cludewn/WEFT/blob/main/docs/development.md#source-builds-with-compose) for an explicit source build.

```sh
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/compose.yaml
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/.env.example
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/deploy.sh
(umask 077; cp -n .env.example .env)
chmod 600 .env
```

Preserve an existing `.env`. Set a strong `DATABASE_PASSWORD`, the private `DISCORD_TOKEN`, and the Discord `DISCORD_APPLICATION_ID`. Review `DATABASE_NAME` and `DATABASE_USER`; the template supplies defaults. See the [settings reference](#configuration-reference).

<a id="build-migrate-deploy-commands-and-start"></a>
<a id="build-and-migrate"></a>
<a id="start-application"></a>

## Run setup

```sh
bash deploy.sh setup
docker compose ps
```

Setup explicitly pulls the image, waits for PostgreSQL, runs migrations, registers commands, starts the app, and waits for readiness. If setup fails temporarily, fix the cause and rerun the same setup command. An existing Compose project or volume with no matching pending setup requires [update or recovery](Operations#upgrade-in-order).

<a id="register-commands"></a>

## Select the command registration scope

Setup defaults to Global, so no Guild ID is required. To register only in specific servers, pass each server ID explicitly:

```sh
bash deploy.sh setup --guild 123456789012345678
```

Repeat `--guild ID` for additional servers. Add `--global` if you also intend to register globally. Each registration replaces the definitions in only its selected scope. Review both scopes if duplicate names appear. Registration scope controls the commands available to users. The bot can operate in any server where it is installed and has permissions.

For individual registration outside setup, run `docker compose run --rm --no-deps app node dist/deploy-commands.js --global` against the verified, selected image. For a Guild, set `DISCORD_GUILD_ID` in the private configuration and omit `--global`. Runtime startup leaves command definitions alone.

## Verify the first run

Run the container-local readiness check:

```sh
docker compose exec -T app node -e "fetch('http://127.0.0.1:' + process.env.HEALTH_PORT + '/health/ready').then(r => process.exit(r.status === 200 ? 0 : 1)).catch(() => process.exit(1))"
```

Exit 0 means readiness returned HTTP 200 at that observation. Use the [application-log command](Operations#inspect-operation-logs) to look for
`application_ready`; do not publish raw logs containing private identifiers or content. As an
administrator, run [`/config audit-log show`](Commands-Config#config-audit-log-show), then
[`/config show`](Commands-Config#config-show). A missing audit destination initially shows disabled.
Follow [Configuration](Configuration) before enabling policies. Confirm ephemeral responses (shown only to the person who ran the command) and
channel permissions using threads or posts created for this check. Readiness is a point-in-time
health check; it does not guarantee future API success or recovery consistency. For failures, see [Troubleshooting](Troubleshooting).

| Check                               | Expected result                                                      |
| ----------------------------------- | -------------------------------------------------------------------- |
| Container readiness                 | Check exits 0 (HTTP 200 at that observation).                        |
| Startup log                         | `application_ready`                                                  |
| Discord command registration/access | `/config show` responds ephemerally for an authorized administrator. |
| Initial audit destination           | `/config audit-log show` displays disabled unless configured.        |

Continue to [Configuration](Configuration), then try [closing a verification thread](Thread-Lifecycle) or [sending a managed message](Managed-Messages). Readiness alone does not establish those operations succeeded.

<a id="configuration-reference"></a>

## Host and container configuration reference

Docker Compose reads the checkout’s `.env` for variable substitution and passes the variables listed
in `compose.yaml` into each container. Variables already exported in the host shell take precedence
over `.env` during substitution, so check for conflicting settings without printing secrets.
Host-side Node.js and pnpm commands do **not** automatically read `.env`; use an environment manager
or Node's explicit `--env-file` option when running developer tools.
Use literal values in settings shared by Compose and Node.js: Node.js does not expand Compose-style
`${...}` references. Quote values containing special characters according to the
[Compose file syntax](https://docs.docker.com/compose/how-tos/environment-variables/variable-interpolation/#env-file-syntax)
and [Node.js file syntax](https://nodejs.org/download/release/v24.11.0/docs/api/cli.html#--env-filefile).

| Setting                                                                       | Requirement                                                                                  |
| ----------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------- |
| WEFT_IMAGE                                                                    | Optional overrides accept a version tag or SHA-256 repository digest.                        |
| DATABASE_HOST, DATABASE_PORT, DATABASE_NAME, DATABASE_USER, DATABASE_PASSWORD | Required. For host connections, use the intended PostgreSQL address and a port from 1–65535. |
| DATABASE_SSL                                                                  | Optional; the default is false. Setting true requires certificate-verified TLS.              |
| DISCORD_TOKEN, DISCORD_APPLICATION_ID                                         | Required for runtime. Use the Application ID, not Bot User ID, for the latter.               |
| DISCORD_GUILD_ID                                                              | Used by manual Guild registration. With deploy.sh, pass each server ID via `--guild ID`.     |
| LOG_LEVEL                                                                     | Optional; the default is info.                                                               |
| HEALTH_PORT                                                                   | Optional; the default is 3000. This sets the container-local health listener port.           |

Leave `DATABASE_SSL`, `LOG_LEVEL`, and `HEALTH_PORT` commented out in `.env` to use these defaults.
`TEST_DATABASE_*` settings are unnecessary for normal operation. PostgreSQL integration tests require
all six settings explicitly: `TEST_DATABASE_HOST`, `TEST_DATABASE_PORT`, `TEST_DATABASE_NAME`,
`TEST_DATABASE_USER`, `TEST_DATABASE_PASSWORD`, and `TEST_DATABASE_SSL`. None has a default, including
`TEST_DATABASE_SSL`. Use a dedicated test database, never a production database.

Compose sets the app container’s `DATABASE_HOST` to `postgres` and `DATABASE_PORT` to `5432`,
regardless of those two values in `.env`. For commands connecting from the host, use `127.0.0.1`
and the host port selected by `DATABASE_PORT` (5432 by default). If you run WEFT directly on the host,
supply all required runtime variables from the table; the Compose overrides do not apply.
Compose binds PostgreSQL's published port to `127.0.0.1` on the host. See the [network isolation checks](#verify-network-isolation)
for Docker Engine versions below the minimum. Data is stored in the named `postgres-data`
volume. The app health port is not published. The database role also needs permission to create the scheduler’s internal schema in that database.
