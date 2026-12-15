# WEFT

<p align="center">
  <strong>English</strong> | <a href="./README-ja.md">日本語</a>
</p>

WEFT is a self-hosted Discord bot for managing threads, collaboratively editing bot messages, and scheduling one-time and recurring posts.

## Features

### Thread management

Close threads manually or configure automatic closing after a period of inactivity. Schedule threads to close after a delay, or filter candidates by thread name, creator, and other criteria, then close the selected threads together.

### Shared editing of bot messages

Multiple authorized administrators can collaboratively edit messages posted by the bot.

### Scheduled and recurring messages

Schedule messages for a specific date and time or after a delay. Daily and weekly recurring posts are also available, with options to change message content or timing and cancel schedules.

### Message link previews

Preview messages linked from within the same server. Content confirmed to be publicly readable is displayed automatically; other content is shown only to users whose access has been verified.

### Permission checks and audit logs

WEFT checks user and bot permissions for administrative operations and records operation outcomes and configuration changes. Audit events can also be sent to a designated Discord channel.

## Documentation

For feature guides, commands, configuration, updates, backup, and recovery, see the [official Wiki](https://github.com/cludewn/WEFT/wiki/Home).

## Getting started

Use one WEFT instance on a Linux host with Docker Engine 28.0.0 or newer, Docker Compose 2.24.4 or newer, and Bash 4.4 or newer.

The supplied Compose file binds PostgreSQL to `127.0.0.1`. On older Docker Engine versions, other hosts on the same L2 network may be able to reach the published port. If you use an older Engine, arrange and verify network isolation from untrusted hosts before deployment. See [Docker's port publishing documentation](https://docs.docker.com/engine/network/port-publishing/#publishing-ports).

Published images currently target `linux/amd64`. On ARM64 or another architecture, see [building from source](docs/development.md#source-builds-with-compose).

1. [Create and install the Discord application](https://github.com/cludewn/WEFT/wiki/Installation-and-Setup#create-and-install-the-discord-application).
2. In a dedicated deployment directory, download `compose.yaml`, `.env.example`, and `deploy.sh` for the same release. The commands below select v0.1.0. Wait for the release files and its matching public GHCR image to be available.
3. Create a private `.env`, set the PostgreSQL password, Discord bot token and Application ID, and review the database name and role.

```sh
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/compose.yaml
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/.env.example
curl -fLO https://raw.githubusercontent.com/cludewn/WEFT/v0.1.0/deploy.sh
(umask 077; cp -n .env.example .env)
chmod 600 .env
```

Use a private editor for `.env`. The copy command preserves an existing file. Then run:

```sh
bash deploy.sh setup
docker compose ps
```

Setup registers Global commands by default. Resolve a temporary failure and rerun the same command. When it reports readiness, try `/config show` as an authorized administrator. For routine maintenance, use `docker compose stop -t 45 app` and `docker compose start app` while PostgreSQL stays running.

For an update, keep your existing directory, `.env`, and generated `compose.override.yaml`. Obtain the target release's three files and review its notes. To use the new image default, remove any stale `WEFT_IMAGE` entry from the private settings and run `unset WEFT_IMAGE` in the deployment shell. To select an image explicitly, set `WEFT_IMAGE` to the intended tag or digest and check that a shell override does not take precedence. If you use Global commands, run `bash deploy.sh update --global`. See the [Operations guide](https://github.com/cludewn/WEFT/wiki/Operations#upgrade-in-order) for Guild scope, source-build migration, and failure recovery.

## Security

Follow [SECURITY.md](SECURITY.md) to report vulnerabilities privately. Do not include vulnerability details in public Issues.

## License

WEFT is distributed under the [MIT License](LICENSE). [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) supplements the dependency license material included in distribution artifacts.
