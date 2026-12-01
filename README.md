# forge

A self-hosted [Forgejo](https://forgejo.org/) git forge with Forgejo Actions continuous integration (CI), running locally with Docker Compose. It's for testing tooling against a real forge (pushing branches, reading CI results, branch protection) instead of against documentation. It can also hold real work, with backups.

> **For local testing only.** Docker-in-Docker (DinD) runs privileged with TLS off on the compose network, and ports are bound to 127.0.0.1. Don't run this on a shared or internet-facing host.

## What's inside

| Service | Image | Role |
|---|---|---|
| `db` | `postgres:17.12` | Forgejo's database |
| `forgejo` | `codeberg.org/forgejo/forgejo:17.0.2` | Web UI, API, git over HTTP and SSH |
| `setup` | same as `forgejo` | One-shot job: creates the admin user if it's missing and registers the runner. It re-runs on every `up`. |
| `dind` | `docker:29.10.1-dind` | Docker daemon that CI jobs run in. Nothing is published to the host. |
| `runner` | `data.forgejo.org/forgejo/runner:13.3.0` | Forgejo Actions runner, registered offline with a shared secret |

CI jobs run in `node:22.23.5-bookworm`. Every image is pinned to an exact version.

## Requirements

- Docker with Compose v2 (built and tested on Docker Engine 29.10.1 and Compose v5.8.1, on macOS)
- `make` and `openssl`, both included with macOS

## Quick start

```sh
make up        # creates .env with random secrets on first run, then starts and waits for the forge
```

- Web UI and API: http://localhost:3000/ (the API is under `/api/v1/`)
- Log in as `operator`. The password is `FORGEJO_ADMIN_PASSWORD` in `.env`.

To choose the admin username, create `.env` first with `make .env ADMIN_USER=<name>`. To write `.env` by hand instead, copy `.env.example`. Compose refuses to start if a required variable is missing.

## Make targets

Run `make` on its own to list them.

| Target | What it does |
|---|---|
| `make up` | Start the forge and wait until it's ready |
| `make down` | Stop the forge and keep its data |
| `make ps` | Show service status |
| `make logs` / `make logs S=runner` | Follow logs for all services, or one |
| `make config` | Validate `compose.yml` and `.env` |
| `make .env` | Create `.env` with generated secrets. It never overwrites an existing one. |
| `make backup` | Back up all forge data (see [Backups](#backups)) |
| `make restore B=forge-<timestamp>` | Replace all forge data with a backup |
| `make reset` | Back up, then delete all forge data. It asks you to type `reset`. |

## Pushing over SSH

SSH listens on `127.0.0.1:2222`. Clone URLs have the form `ssh://git@localhost:2222/<owner>/<repo>.git`.

The short form `git@localhost:<owner>/<repo>.git` doesn't work because it always uses port 22. Use a host alias instead:

1. Create a key for the forge: `ssh-keygen -t ed25519 -f ~/.ssh/forge_local -C forge-local`
2. Add `~/.ssh/forge_local.pub` at http://localhost:3000/user/settings/keys.
3. Add this to `~/.ssh/config`:

   ```
   Host forge
     HostName 127.0.0.1
     Port 2222
     User git
     IdentityFile ~/.ssh/forge_local
     IdentitiesOnly yes
     UserKnownHostsFile /dev/null
     StrictHostKeyChecking no
     LogLevel ERROR
   ```

   The host-key lines are there because a `make reset` creates a new SSH host key, which would otherwise cause a "REMOTE HOST IDENTIFICATION HAS CHANGED" error. That's acceptable only because the port is local. Don't copy those lines into an entry for a real host.

4. Use it: `ssh -T forge` should greet you by username. Then:

   ```sh
   git remote add forge forge:<owner>/<repo>.git
   git push forge <branch>
   ```

The repository has to exist on the forge before you push. Create it in the UI or through the API.

This alias was tested with `ssh -F` and a different key file. The `ssh-keygen` line wasn't run with this exact path.

## CI (Forgejo Actions)

Put workflows in `.forgejo/workflows/*.yml` and use `runs-on: docker`:

```yaml
on: [push]
jobs:
  test:
    runs-on: docker
    steps:
      - uses: actions/checkout@v4
      - run: echo "CI on $GITHUB_REF"
```

A push to any branch runs CI; no pull request is needed. To read results through the API:

- `GET /api/v1/repos/{owner}/{repo}/commits/{sha}/status` gives the combined state (`pending`, then `success` or `failure`).
- `GET /api/v1/repos/{owner}/{repo}/actions/runs?ref=refs/heads/{branch}` lists the runs. Use the full `refs/heads/` form: a bare branch name returns an empty list.

The first job after a reset takes longer, because DinD has to pull the job image again.

## Backups

`make backup` writes `forge-<UTC timestamp>/` into `BACKUP_DIR` (default: `backups/`, which is git-ignored). Each backup holds:

- **`db.dump`**: a `pg_dump` of the database in custom format. It can also be restored into a newer Postgres.
- **`forgejo-data.tar.gz`**: the whole Forgejo data volume. That's the git repos, `app.ini`, and the SSH host keys. `app.ini` holds secrets Forgejo uses to decrypt parts of the database (Actions secrets, for example), so the dump is only fully usable together with it.
- **`dotenv`**: a copy of `.env`.
- **`MANIFEST`**: the image versions and a sha256 checksum for each file.

Forgejo and the runner stop for a few seconds during a backup, so the database and repos are captured at the same moment. After each `make backup`, only the newest `KEEP` backups (default 3) are kept. The safety backups that `reset` and `restore` take are never pruned.

```sh
make backup                                     # into backups/
make backup BACKUP_DIR=/Volumes/ext/forge KEEP=5
make restore B=forge-20261201T183605Z           # name in BACKUP_DIR, or a path
```

`restore` checks the backup's checksums, backs up the current state, deletes all forge data, then restores the database and the data volume. The restored admin password is the one in that backup's `dotenv`. If it differs from the current `.env`, restore prints a note.

For scripted use, `CONFIRM=reset` and `CONFIRM=restore` skip the typed prompt. Without a terminal and without `CONFIRM`, both commands refuse to run.

**`backups/` is on this machine's disk.** For a copy that survives losing this disk, set `BACKUP_DIR` to an external drive or a synced folder. Nothing is scheduled; backups run only when you call `make backup` or `make reset`.

## Resetting

- `make reset` backs up, asks for confirmation, then runs `docker compose down -v`.
- `docker compose down -v` deletes everything right away, with no backup and no prompt.

## Files

| Path | Purpose |
|---|---|
| `compose.yml` | Defines all the services |
| `.env.example` | Template for `.env`, which is git-ignored and holds the secrets |
| `Makefile` | The targets above |
| `scripts/forge.sh` | Backup, restore and reset logic |
| `INTENT.md` | Requirements, constraints and acceptance criteria |

## Gotchas this setup already handles

- **Runner UUID.** The runner registers offline with a shared secret. Its UUID is the first 16 characters of the secret, hex-encoded and formatted 8-4-4-4-12; the runner computes it at startup.
- **Runner labels.** `setup` registers the runner with `--keep-labels`. Without that flag, re-running setup wipes the labels the live runner declared, and `runs-on: docker` jobs wait forever.
- **Network access from jobs.** Jobs run with `container.network: host` inside DinD, so they reach the forge as `http://forgejo:3000/`. `ROOT_URL` stays `http://localhost:3000/` for browser links.
- **`ssh-keyscan` and `localhost`.** Against `localhost` it failed here with `Broken pipe`. Use `127.0.0.1`.
