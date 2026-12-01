
# Intent: local Forgejo test forge with Actions CI

## Goal

A standalone project that brings up a fully working, self-hosted **Forgejo** git forge on a developer machine with one command (`docker compose up -d`). It includes **PostgreSQL** as the database and a **Forgejo Actions runner**, so pushed branches run CI. It exists to test tooling that talks to a forge (pushing branches, reading CI results, branch protection) against a real instance rather than documentation.

## Requirements

1. **One compose file** at the project root (`compose.yml`) defines everything. There are no manual setup steps beyond creating `.env`.
2. **Services:**
   - **PostgreSQL**: Forgejo's database, with a health check.
   - **Forgejo**: web UI and git over HTTP and SSH. It starts only after the database is healthy and has its own health check.
   - **Setup (one-shot)**: runs after Forgejo is healthy. It creates an admin user if one doesn't exist, and registers the runner with Forgejo. It must be safe to re-run on every `up`.
   - **Docker-in-Docker**: the Docker daemon the runner starts job containers in. It must not be reachable from outside the compose network.
   - **Runner**: starts only after setup has completed successfully, and connects to Forgejo with no clicks in the UI.
3. **No install wizard.** Forgejo comes up already configured.
4. **Secrets live in `.env`**, which is git-ignored, with a committed `.env.example` template. The compose file refuses to start if a required variable is missing, using `${VAR:?message}`. Required variables: database password, admin username, admin password, and the runner's shared secret (40 hex characters, for example from `openssl rand -hex 20`).
5. **Every image is pinned to an exact version.** No `latest`, and no major-only tags. Before pinning, check the current stable releases (forgejo.org/releases, the Forgejo runner releases on code.forgejo.org) and pull each tag to prove it exists.
6. **Ports are bound to 127.0.0.1 only**: web on 3000, SSH on 2222.
7. **Data persists in named volumes**, so `docker compose down -v` resets the forge cleanly.
8. **A header comment** in `compose.yml` gives setup, start, URLs, the SSH clone form, and the reset command.
9. **Backups of real work.** The forge may hold work worth keeping.
   - `make backup` writes `forge-<UTC timestamp>/` under `BACKUP_DIR` (default `backups/`, git-ignored): a `pg_dump -Fc` of the database, a tar of the whole Forgejo data volume (repos, `app.ini` with the secrets that decrypt parts of the database, SSH host keys), a copy of `.env`, and a `MANIFEST` with sha256 sums. Forgejo and the runner are stopped during the backup so the database and repos match.
   - It keeps only the newest `KEEP` backups (default 3).
   - `make restore B=<backup>` verifies checksums, takes a safety backup of the current state, then replaces all forge data with the backup.
   - `make reset` takes a backup before `down -v`. Both `reset` and `restore` require typing the action name (or `CONFIRM=<action>`). Safety backups never prune.
   - Off-machine copies are the user's responsibility: point `BACKUP_DIR` at an external drive or a synced folder.

## Constraints

- **This is for testing only.** Docker-in-Docker runs privileged with TLS off on an internal network. Don't adapt this for a shared or internet-facing host.
- **Use the runner's current registration method.** `forgejo-runner create-runner-file` and `forgejo-runner register` are marked deprecated in runner 13.x's `--help`. Use offline registration with a shared secret: `forgejo forgejo-cli actions register --secret <secret>` on the Forgejo side, and a runner `config.yml` with a `server.connections.<name>` entry (`url`, `uuid`, `token`) on the runner side.

## Things the reference build had to get right

These are the non-obvious parts. Each one was a real problem or a verified fact, not a guess.

- **The runner UUID comes from the secret.** For offline registration it's the first 16 characters of the secret, hex-encoded and formatted as 8-4-4-4-12. For example, `7c31591e8b67225a…` becomes `37633331-3539-3165-3862-363732323561`. The Forgejo docs (Actions → Registration) show this pair. The runner container can compute it at startup with `cut`, `od` and `sed`. Those exist in the runner image; `bash` was not checked.
- **`forgejo-cli` and `forgejo admin` must run as the `git` user** with `-c /data/gitea/conf/app.ini`, against the same data volume as the Forgejo service.
- **Creating the admin user isn't idempotent on its own.** Check `forgejo admin user list --admin` first, and create the user only if it's missing. `actions register` is idempotent according to its own help text.
- **Set these through `FORGEJO__<section>__<KEY>` environment variables:** the database settings, `server.ROOT_URL=http://localhost:3000/`, `server.SSH_PORT=2222`, `security.INSTALL_LOCK=true`, and `actions.ENABLED=true`.
- **Run job containers with `container.network: host`** in the runner config, so jobs share the Docker-in-Docker container's network namespace and can resolve the Forgejo service by its compose name.
- **`ROOT_URL` can stay `http://localhost:3000/`.** Jobs check out code from the runner's connection URL (`http://forgejo:3000/`), not from `ROOT_URL`; the runner log shows `task 1 repo is operator/smoke https://data.forgejo.org http://forgejo:3000/`. So browser links and CI both work.
- **Escape shell variables as `$$`** inside compose `command:` blocks. Use a single `$` only for variables compose should fill in from `.env`.
- **Give the runner a label**, for example `docker:docker://node:22-bookworm`, so workflows can use `runs-on: docker` and JavaScript actions like `actions/checkout` have Node available.

## Acceptance criteria

The build is done when all of these have been run and observed, not assumed:

1. `docker compose config --quiet` succeeds.
2. `docker compose up -d` brings up the database, Forgejo, Docker-in-Docker and the runner, and the setup service exits 0.
3. The runner log shows the runner declared successfully, with its label.
4. Running `docker compose up -d` again (setup re-runs) still exits 0.
5. **End-to-end CI on a branch with no pull request:**
   - Create a repo through the API as the admin.
   - Push a workflow (`.forgejo/workflows/ci.yml`, `on: [push]`, `runs-on: docker`, using `actions/checkout@v4`) to a **non-default branch**.
   - Check `GET /api/v1/repos/{owner}/{repo}/commits/{sha}/status`. It reaches `success`.
   - Check `GET /api/v1/repos/{owner}/{repo}/actions/runs?ref=refs/heads/{branch}`. It lists the run. The full `refs/heads/` ref is required: a bare branch name returned `{"workflow_runs":[],"total_count":0}`.
6. `docker compose down -v` removes everything, and a fresh `up` passes 1–5 again.
7. **Backup round trip.** Seed a repo with a commit, an issue, an Actions secret, a workflow that checks the secret, and an SSH key. Run `make backup`, then make further changes. Run `make reset`, `make up`, then `make restore` the first backup. Afterwards: the branch head and issues match the backup, later changes are gone, SSH works with the same host key, and a new push runs CI that reads the secret to `success`. Run this in a separate project (`COMPOSE_PROJECT_NAME=forgetest`) so real data is never at risk.

## Out of scope

- TLS, a reverse proxy, or a public hostname.
- Email, OAuth or LDAP.
- Several runners or autoscaling.
- Scheduled or off-machine backups (backups themselves are in scope; see requirement 9).
- Branch-protection setup. The forge only needs to be ready for those tests.

## Reference

A build meeting this intent was verified on 2026-12-01 (macOS, Docker Engine 29.10.1, Docker Compose v5.8.1) with these images:

- `codeberg.org/forgejo/forgejo:17.0.2`
- `postgres:17.7`
- `data.forgejo.org/forgejo/runner:13.2.2`
- `docker:29.1-dind`
- Job image: `node:22-bookworm`

Re-check the versions before reusing them. Criteria 1, 2, 3 and 5 were observed on that build. Criteria 4 and 6 were not run.
