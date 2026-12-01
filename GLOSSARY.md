# Forge

A self-hosted git forge with CI, run on one developer machine, for testing tooling against a real forge, plus keeping real work safe with backups.

## Language

### The forge

**Forge**:
The local Forgejo instance this project brings up, together with its CI.
_Avoid_: server, instance, Gitea

**Tool under test**:
Software outside this project that talks to the **Forge** (pushing branches, reading CI results, branch protection), and that the **Forge** exists to be tested against.
_Avoid_: client, consumer

**Admin user**:
The one administrator account on the **Forge**, created by **Setup** if it doesn't exist yet.
_Avoid_: operator (that's only the account's default name, not a role), root

**Setup**:
The one-shot step that runs on every start of the **Forge** and makes sure the **Admin user** exists and the **Runner** is registered.
_Avoid_: init, bootstrap, install wizard

### CI

**Runner**:
The single CI agent that takes jobs from the **Forge** and runs them.
_Avoid_: agent, worker, executor

**Runner secret**:
The shared secret that the **Forge** and the **Runner** both hold, and from which the **Runner**'s identity is derived.
_Avoid_: token, registration token

**Runner label**:
The name a workflow asks for to choose where its jobs run. It maps to the **Job image**.
_Avoid_: tag

**Job image**:
The pinned container image every CI job runs in.
_Avoid_: build image, base image

### Data safety

**Forge data**:
Everything that makes up the **Forge**'s state: users, repositories, issues, CI history, keys, and the configuration secrets needed to read the rest.
_Avoid_: volumes, state

**Backup**:
A timestamped, checksummed copy of all **Forge data**, taken at a single moment, together with the secrets the **Forge** was started with.
_Avoid_: snapshot, dump, export

**Manifest**:
The record inside a **Backup** of the image versions it came from and a checksum for each of its files.

**Safety backup**:
A **Backup** taken automatically by a **Restore** or **Reset** before it destroys **Forge data**. It is never pruned.
_Avoid_: pre-restore backup

**Retention**:
The number of newest regular **Backups** kept after pruning. **Safety backups** don't count toward it.
_Avoid_: rotation

**Restore**:
Replacing all **Forge data** with the contents of a verified **Backup**.
_Avoid_: rollback, import

**Reset**:
Deleting all **Forge data**, after first taking a **Safety backup** when there's data to save.
_Avoid_: wipe, teardown
