# Architecture: Forge

A self-hosted Forgejo **Forge** with Forgejo Actions CI, brought up with Docker Compose on one developer machine. It exists so a **Tool under test** can be run against a real forge instead of against documentation, and it can also hold real work, protected by **Backups**.

Language: [GLOSSARY.md](./GLOSSARY.md) · Requirements: [INTENT.md](./INTENT.md) · Usage: [README.md](./README.md)

> **Draft.** Quality goals are assumptions until confirmed; see [Open questions](#open-questions).

## Quality goals

_Assumption: derived from [INTENT.md](./INTENT.md), not yet confirmed as goals._

| # | Goal | Scenario |
|---|------|----------|
| 1 | Data safety | Take a **Backup**, make more changes, **Reset**, start, then **Restore** the first **Backup**. Branch heads and issues match the **Backup**, later changes are gone, SSH works with the same host key, and a new push runs CI that reads an Actions secret to `success` (INTENT acceptance criterion 7). |
| 2 | Reproducibility | On a machine that has only Docker, `make up` gives a working **Forge** whose **Runner** runs a pushed workflow to `success`, with no clicks in the UI. Every image is pinned to an exact version. |
| 3 | Local isolation | Nothing is reachable from beyond `127.0.0.1`. The privileged Docker-in-Docker (DinD) daemon isn't reachable from the host at all, only from the compose network. |

## Constraints

- **Testing only, local only.** DinD runs privileged with TLS off. Don't run this on a shared or internet-facing host. (INTENT.md, Constraints)
- **Offline runner registration with the Runner secret.** The older registration commands are marked deprecated in runner 13.x. (INTENT.md, Constraints)
- **Every image pinned to an exact version.** No `latest` and no major-only tags. (INTENT.md, requirement 5)
- **One compose file. Secrets live only in a git-ignored `.env`**, and compose refuses to start without them. (INTENT.md, requirements 1 and 4)
- **Out of scope:** TLS or a public hostname, email/OAuth/LDAP, more than one **Runner**, scheduled or off-machine backups. (INTENT.md, Out of scope)

## System context

```mermaid
C4Context
  title System Context diagram for Forge

  Person(dev, "Developer", "Runs make targets, uses the web UI, owns backups")
  System_Ext(tool, "Tool under test", "Software being tested against a real forge")

  System(forge, "Forge", "Forgejo git forge with Actions CI and backup tooling, on one machine")

  System_Ext(registries, "Container registries", "codeberg.org, data.forgejo.org, Docker Hub")
  System_Ext(actions, "Action source", "Where workflow actions such as actions/checkout are fetched from")
  System_Ext(backupdir, "Backup location", "Directory on local disk, an external drive or a synced folder")

  Rel(dev, forge, "Administers and runs backup, restore, reset on", "HTTP, make")
  Rel(tool, forge, "Pushes branches and reads CI results from", "HTTP API, git over HTTP/SSH")
  Rel(forge, registries, "Pulls pinned images from", "HTTPS")
  Rel(forge, actions, "Fetches workflow actions from", "HTTPS")
  Rel(forge, backupdir, "Writes and reads Backups in", "filesystem")
```

| Element | Meaning |
|---------|---------|
| Person | A human user role |
| Software System | The system described here |
| External system | A system outside our control (`_Ext` elements) |
| Arrow | Direction of the request or data flow, labelled with its purpose and protocol |

| Neighbor | Exchanges | Risk |
|----------|-----------|------|
| Developer | Starts and stops the **Forge**, logs in as the **Admin user**, runs **Backup**, **Restore** and **Reset** | **Reset** and **Restore** destroy **Forge data**; both require a typed confirmation |
| Tool under test | Repositories, pushes, CI status, workflow runs (via `/api/v1/`, port 3000; SSH on port 2222) | — |
| Container registries | Service images and the **Job image** | A missing or retagged pin breaks startup |
| Action source | Workflow action code. _Assumption:_ this is `https://data.forgejo.org`, the default the runner log shows (quoted in INTENT.md); not checked against runner config | Needs network access for CI to work |
| Backup location | **Backups** (default `backups/`, git-ignored) | Defaults to the same disk as the **Forge**; an off-machine copy is the user's job |

## Containers

```mermaid
C4Container
  title Container diagram for Forge

  Person(dev, "Developer", "Runs make targets and uses the web UI")
  System_Ext(tool, "Tool under test", "Software being tested against the forge")
  System_Ext(registries, "Container registries", "Image sources")
  System_Ext(actions, "Action source", "Workflow action code")
  System_Ext(backupdir, "Backup location", "Where Backups are stored")

  System_Boundary(forge, "Forge") {
    Container(forgejo, "Forgejo", "Forgejo 17.0.2", "Web UI, API, git over HTTP and SSH, CI job queue")
    ContainerDb(db, "Database", "PostgreSQL 17.12", "Users, issues, CI history, Actions secrets")
    ContainerDb(fdata, "Forgejo data volume", "Docker named volume", "Git repos, app.ini secrets, SSH host keys")
    Container(setup, "Setup", "Forgejo 17.0.2 image, sh", "One-shot: ensures the Admin user and registers the Runner")
    Container(runner, "Runner", "Forgejo runner 13.3.0", "Takes CI jobs from Forgejo and runs them")
    Container(dind, "DinD", "docker:29.10.1-dind, privileged", "Docker daemon that job containers run in")
    Container(job, "Job container", "node:22.23.5-bookworm", "Runs one CI job")
    Container(tooling, "Backup tooling", "make, POSIX sh", "Backup, Restore and Reset")
  }

  Rel(dev, forgejo, "Browses and administers", "HTTP 127.0.0.1:3000")
  Rel(tool, forgejo, "Pushes branches and reads CI results from", "HTTP 127.0.0.1:3000, SSH 127.0.0.1:2222")
  Rel(dev, tooling, "Runs", "make")
  Rel(forgejo, db, "Reads and writes forge records in", "SQL, db:5432")
  Rel(forgejo, fdata, "Stores repos and config in", "volume mount")
  Rel(setup, fdata, "Reads app.ini from", "volume mount")
  Rel(setup, db, "Writes the Admin user and Runner registration to", "forgejo CLI, SQL")
  Rel(runner, forgejo, "Polls for jobs and reports results to", "HTTP forgejo:3000")
  Rel(runner, dind, "Starts job containers through", "Docker API, tcp dind:2375")
  Rel(dind, registries, "Pulls the Job image from", "HTTPS")
  Rel(job, forgejo, "Checks out code from", "HTTP forgejo:3000, DinD host network")
  Rel(job, actions, "Fetches workflow actions from", "HTTPS")
  Rel(tooling, db, "Dumps and restores", "pg_dump / pg_restore via docker compose exec")
  Rel(tooling, fdata, "Archives and extracts", "tar via docker compose run setup")
  Rel(tooling, backupdir, "Writes and verifies Backups in", "filesystem")
```

| Element | Meaning |
|---------|---------|
| Person | A human user role |
| External system | A system outside our control (`_Ext` elements) |
| Container | A separately deployable or runnable part |
| Database | A container that stores data |
| Boundary | The **Forge** as a whole |
| Arrow | Direction of the request or data flow, labelled with its purpose and protocol |

Service images (everything except the **Job image**) are pulled from the container registries by the host's Docker, not by a container. The diagram leaves out that relationship.

| Container | Responsibility | Technology | Code |
|-----------|----------------|------------|------|
| Forgejo | Serves the web UI, API and git, and queues CI jobs | `codeberg.org/forgejo/forgejo:17.0.2` | [`compose.yml`](./compose.yml) (`forgejo`) |
| Database | Holds the **Forge**'s relational data | `postgres:17.12` | [`compose.yml`](./compose.yml) (`db`) |
| Setup | Makes sure the **Admin user** exists and the **Runner** is registered, on every start | Forgejo image, `sh` | [`compose.yml`](./compose.yml) (`setup`) |
| Runner | Runs CI jobs for the **Forge** | `data.forgejo.org/forgejo/runner:13.3.0` | [`compose.yml`](./compose.yml) (`runner`) |
| DinD | Hosts job containers, reachable only on the compose network | `docker:29.10.1-dind`, privileged, TLS off | [`compose.yml`](./compose.yml) (`dind`) |
| Job container | Runs one CI job in the **Job image** | `node:22.23.5-bookworm` | Started by the Runner; label in [`compose.yml`](./compose.yml) |
| Backup tooling | Carries out **Backup**, **Restore**, **Reset** and **Retention** | GNU Make, POSIX `sh`, runs on the host | [`Makefile`](./Makefile), [`scripts/`](./scripts/) |
| Named volumes | Persist **Forge data** and runtime caches: `db-data`, `forgejo-data`, `dind-data`, `runner-data` | Docker named volumes | [`compose.yml`](./compose.yml) (`volumes:`) |

## Key concepts

- **Ordered startup through health checks.** The database must be healthy before Forgejo starts. Forgejo must be healthy before **Setup** runs. **Setup** must exit successfully, and DinD must be healthy, before the **Runner** starts. `make up` waits for all of it (`docker compose up -d --wait`). See the `depends_on` blocks in [`compose.yml`](./compose.yml).
- **The Runner secret ties the Runner to Forgejo.** **Setup** registers the secret on the Forgejo side (`forgejo-cli actions register --keep-labels`). The **Runner** derives its UUID from the same secret at startup and writes its own config. Neither side needs a UI step. See the `setup` and `runner` commands in [`compose.yml`](./compose.yml) and "Gotchas" in [README.md](./README.md#gotchas-this-setup-already-handles).
- **Two network views of Forgejo.** Browsers and the **Tool under test** reach it at `localhost:3000`/`2222` (`ROOT_URL`). The **Runner** and job containers reach it at `http://forgejo:3000/` on the compose network. Jobs share DinD's network namespace (`container.network: host`). See [`compose.yml`](./compose.yml).
- **Backups capture one consistent moment.** Forgejo and the **Runner** are stopped while the database is dumped and the data volume is archived. A `trap` puts the stack back the way it was afterwards. Each artifact is verified, and the **Manifest** records the checksums that **Restore** checks. See `backup()` and `restore()` in [`scripts/forge.sh`](./scripts/forge.sh).
- **Destructive actions need a typed confirmation.** **Restore** and **Reset** require typing the action name, or `CONFIRM=<action>`. Without a terminal they refuse to run, and they take a **Safety backup** first. See `confirm()` in [`scripts/forge.sh`](./scripts/forge.sh).

## Open questions

- **Quality goals.** The three goals above are my assumptions, taken from INTENT.md. Confirm, reorder or replace them.
- **Action source.** Is `https://data.forgejo.org` really where `actions/checkout` is fetched from? INTENT.md quotes it from a runner log; I didn't find it in the runner config.
- **INTENT.md and the build disagree:**
  - INTENT.md "Reference" lists `postgres:17.7`, `runner:13.2.2`, `docker:29.1-dind` and `node:22-bookworm`, but `compose.yml` pins `postgres:17.12`, `runner:13.3.0`, `docker:29.10.1-dind` and `node:22.23.5-bookworm`.
  - INTENT.md says the one start command is `docker compose up -d`, but README.md and the Makefile use `make up`, which also generates `.env`.
  - Which one is the source of truth?
- **Decision records.** No `docs/adr/` exists yet. Each of these looks hard to reverse, would surprise a reader, and was a real trade-off. Say which ones, if any, to record:
  1. Privileged DinD with TLS off as the way CI jobs run
  2. Offline registration with a shared Runner secret
  3. Stopping the **Forge** during **Backup** (consistency over availability)
