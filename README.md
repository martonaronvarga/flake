# nix infrastructure

This repository is the source of truth for my laptop, home server, and public
edge. It started as a "dotfiles" flake and gradually became the place where
I keep the whole system: disks, networking, desktop configuration,
secrets wiring, services, monitoring, backups, and deployment policy.

I want the machines to be reproducible without pretending that state does not
exist. Nix defines what should run, agenix supplies runtime secrets, and
impermanence makes every piece of state earn an explicit place under `/persist`.
In particular, I try to make every runtime directory ephemereal where useless
data would build up long term.

## Three machines

| Host | Role | What lives there |
| --- | --- | --- |
| **shade** | Personal ThinkPad and workstation | Hyprland desktop, Home Manager, development tools, and the main deployment environment |
| **dusk** | Home server and remote builder | Website, Vaultwarden, Forgejo and Actions runner, Matrix, monitoring, alerting, backups, and Nix build capacity |
| **gloam** | Public Ubuntu x86_64 edge | TLS termination, public nginx ingress, and the stable WireGuard meeting point for Shade and Dusk |

Public traffic reaches Cloudflare first, then Gloam, and crosses WireGuard to
the services on Dusk.

```text
internet -> Cloudflare -> gloam -> WireGuard -> dusk
                                      |
                                    shade
```

The generated topology contains the more detailed view:

![Declarative infrastructure topology](assets/topology.svg)

## What is self-hosted

Dusk currently provides:

- `martonaronvarga.dev`, built from its own flake input;
- Vaultwarden for passwords and passkeys;
- Forgejo and a private Actions runner using rootless Podman and isolated job stores;
- a Continuwuity Matrix homeserver;
- Prometheus, Alertmanager, Grafana, node exporters, and layered public/network
  probes;
- local backups and a removable-drive backup module (not yet configured).

Gloam owns the public certificates and reverse proxies. Shade can also offload
ordinary `nix build` work to Dusk without going through Forgejo Actions.

## Repository map

- `parts/hosts.nix` registers each host, its modules, and any deployment settings.
- `profiles/nixos/wireguard-client.nix` connects the laptops to Gloam.
- `lib/mkServerDisk.nix` defines the shared Dusk and Gloam disk layout.
  Each host supplies its own device, partition sizes, and LUKS settings.
- `parts/inventory.nix` is the shared map of addresses, ports, domain names,
  and mail/etc. identities.
- `hosts/<host>/` contains hardware, storage, persistence, and services that
  belong to one machine.
- `profiles/nixos/` composes broad roles such as laptop, desktop, server, and
  headless host.
- `modules/nixos/` contains reusable system modules.
- `modules/home/` contains the user environment and desktop configuration.
- `packages/` contains local packages that are not available in the required
  form upstream.
- `secrets/` contains age-encrypted material and recipient declarations; clear
  text secrets never belong in the flake.
- `docs/` contains operational notes and longer design decisions that would
  make this README noisy.

Host registration is deliberately centralized. `parts/hosts.nix` generates the
NixOS configurations, package aliases such as `.#shade`, and Colmena nodes from
the same declarations. The configuration check compares each Colmena node’s
system derivation with its flake counterpart and fails on any difference.

## Everyday commands

Enter the development environment when the required tools are not already in
your profile:

```sh
nix develop
```

### Format and validate

From the checkout, run `nix run .#check-fast` for formatting, lint and
offline script tests. Use `nix run .#check-host -- shade` to evaluate one
host's system derivation without building it. The same command accepts
`dusk` or `gloam`.

Forgejo runs `check-fast` on pushes and manual dispatches. For a reviewed
checkout on a trusted x86_64 Linux host, `nix run .#check-vms` runs the two
VM checks through the local Nix daemon with one build at a time. This keeps
the rootless CI containers isolated from the host.

Run the full checks before deployment.

```sh
nix fmt .
alejandra --check .
statix check .
deadnix --fail .
nix flake check --no-write-lock-file
```

Build the two x86 machines explicitly:

```sh
nix build .#shade
nix build .#dusk
```

`nix flake check` evaluates all declared hosts and also checks formatting,
Statix, and dead Nix code. It tests monitoring variants, backup settings,
mail policy, and fingerprint package installation. The VM tests exercise rootless
CI, Restic, and encrypted root and home rollback. The explicit builds
realize the full system closures before deployment.

### Switch Shade

Test a generation without making it the boot default:

```sh
sudo nixos-rebuild test --flake .#shade
```

Build, activate, and make it the default:

```sh
sudo nixos-rebuild switch --flake .#shade
systemctl --failed --no-pager
systemctl --user --failed --no-pager
```

Alternative use `nh`:

```sh
nh os switch .#shade
nh os switch .#dusk
```

### Deploy Dusk

Build or deploy one Colmena node from the dev shell:

```sh
nix develop -c colmena build --on dusk
nix develop -c colmena apply --on dusk
```

### Offload a build to Dusk

Shade provides a small wrapper that sends all build jobs to its configured
remote builder:

```sh
nix-build-remote .#shade
nix-build-remote .#some-package
```

The equivalent low-level flag is `nix build --max-jobs 0 ...`.

### Regenerate the topology

```sh
nix build .#topology
cp result/main.svg assets/topology.svg
```

The build also produces `result/network.svg`, which focuses on network links
rather than the full host and service inventory.

### Compare and roll back

Inspect the difference between the active generation and a new build:

```sh
dix /run/current-system result
```

List system generations:

```sh
sudo nix-env --list-generations --profile /nix/var/nix/profiles/system
```

The previous generation can be selected from systemd-boot or activated
directly. Service-specific failures should be investigated before rolling back
unrelated host state; the longer checklist lives in
[`docs/deployment.md`](docs/deployment.md).

## Design rules

- Persistent state must be declared under `/persist`.
- Host-specific decisions stay in `hosts/<host>`; reusable behavior becomes a
  module or capability.
- Secrets are decrypted into `/run/agenix`, never copied into Nix source.
- Dusk services bind to the private WireGuard network unless public exposure is
  deliberately provided through Gloam.
- The disko, encrypted Btrfs, blank-root rollback, and impermanence model are
  part of the architecture, not installation leftovers.
- Changes should pass the complete validation sequence before deployment.

For operational detail, start with [`docs/deployment.md`](docs/deployment.md),
[`docs/dusk-operations.md`](docs/dusk-operations.md), and
[`docs/ci-and-remote-builds.md`](docs/ci-and-remote-builds.md).

### Deployment and recovery constraints

Gloam currently runs Ubuntu on x86_64. `nixosConfigurations.gloam` is an
ARM installation candidate, excluded from Colmena until an explicit migration.
Its disko layout encrypts root and swap and requires console unlocking; never
run disko against the live edge as a routine deployment step.

Dusk's CI runner uses its own rootless Podman socket. Jobs have public IPv4
egress, public DNS, and no access to host/private network services. Both the
rootful socket and shared writable job caches are disabled. Existing rootful
images/volumes are left on disk for deliberate cleanup after verification.
The runner account uses UID 986 and subordinate IDs 300000–365535; reserve these
IDs when provisioning other accounts. CI state persists through the existing
`/persist` bind for `/var/lib/gitea-runner`.

After deploying Dusk, check `gitea-runner-dusk.service`, trigger a normal CI job,
and inspect `nft list table inet ci-egress`. Restart the runner after explicitly
stopping/restarting nftables; stopping the firewall stops its user manager.
Keep the previous boot generation available while validating firewall changes.

The removable/offsite backup destination remains unconfigured. Before enabling
it, supply the real disk ID, LUKS UUID, and agenix password paths. Coverage now
includes website state. The external command uses Restic's locks when copying
Shade's repository and refuses an already-open backup mount. Test restoring
representative files into a temporary directory on the independent destination
before relying on that copy. Local snapshots and backups on Dusk alone do not
cover loss of the host.

Root rollback validates `root-blank` before deleting any root subvolume. If that
snapshot is missing, boot rescue media, unlock `cryptroot`, mount the Btrfs top
level, and inspect the existing root and backups before recreating the blank
snapshot. Do not reformat the disk. Shade's explicit home rollback policy remains
enabled; user data must remain declared under `/persist`.

### Shade cache and research outputs

**New project? Use the normal build command.** No per-project configuration is
needed for the shared caches below. [Shade's cache module](hosts/shade/cache.nix)
sets the defaults for `usu`. Cargo reads `~/.cargo/config.toml` directly.
The other settings come from Home Manager at login. After switching Shade,
log out and back in once. Restart long-lived shells, tmux servers and IDEs
when convenient so their children inherit the new environment.

#### Check a project

Run the relevant check from the same directory and shell as the build, after
entering `nix develop` or loading direnv. Expect paths under `/persist/cache/usu/`.

| Tool | Check | What moves |
| --- | --- | --- |
| Cargo | `cargo metadata --offline --no-deps --format-version 1 \| jq '{build_directory,target_directory}'` | Intermediate files per workspace. The final target directory normally stays local. |
| Cargo registry | `readlink -f "${CARGO_HOME:-$HOME/.cargo}/registry"` | Downloaded packages, index and extracted sources |
| Zig | `zig env` | Global cache only. Check `global_cache_dir`. |
| npm | `npm config get cache` | Download cache |
| pip and uv | `python -m pip cache dir` and `uv cache dir` | Package caches |
| Go | `go env GOCACHE GOMODCACHE` | Build and module caches |
| ccache | `ccache --show-config \| grep cache_dir` | Compiler cache when the build already invokes ccache |
| Hugging Face | `printenv HF_HUB_CACHE HF_XET_CACHE HF_DATASETS_CACHE` | Hub, Xet and dataset caches. `HF_HOME` stays in persistent user data. |
| XDG applications | `printenv XDG_CACHE_HOME` | Applications that honor XDG. Check Firefox's actual disk path in `about:cache`. |
| Alea feature benchmarks | `printenv ALKAT_BUILD_CACHE` | Per-cell builds. Samples and logs default to `results/criterion_features/`. |

If a path differs, compare with `systemctl --user show-environment | grep '^XDG_CACHE_HOME='`.
A stale shell, a different `CARGO_HOME`, an older toolchain, project configuration,
command-line flags or a shell hook can override or bypass the defaults. Sandboxed
Nix builds, CI and remote hosts have their own environments.

**Project-local output still counts toward snapshots.** Examples include
`node_modules/`, `.venv/`, `.zig-cache/`, `zig-out/`, CMake build trees and
Cargo's final binaries. A Restic exclusion does not affect Btrfs snapshots.
For large generated trees, use the tool's out-of-tree build option with a unique
directory per project under the cache. Never put irreplaceable results there.

#### Snapshot and cleanup policy

`/persist/cache` is a nested Btrfs subvolume on the encrypted disk. Snapshots
of `/persist` omit its contents. Restic has separate exclusions for the cache,
Cargo registry and ordinary Cargo debug and release directories. Keep research
results under the project's `results/` or its designated private data directory.
Existing evidence elsewhere under `target/` is eligible for backup.

Cargo puts intermediates in a workspace-specific directory under
`/persist/cache/usu/cargo/build`. Final binaries still land in the project's
target directory. Use `cargo metadata --offline --no-deps --format-version 1`
to inspect both paths. Isolated automation should set both `CARGO_TARGET_DIR`
and `CARGO_BUILD_BUILD_DIR` and disable incremental builds.

Run `shade-cache-clean` to preview eviction. Every six hours on AC power,
`--scheduled` checks a success marker on the cache subvolume. A full cleanup
is due weekly or daily below 80 GiB free. A skipped battery run leaves
the marker unchanged. The cleaner considers entries older than a day, trims
over-budget groups oldest first and expires Cargo builds after 30 days.
Below 80 GiB free it tries to recover to 120 GiB. Busy entries can prevent
reaching the goal. The preview cannot predict actual freed blocks.
uv and npm use their own pruning and verification commands when space is
needed. Go module sources, Cargo archives and Hugging Face datasets count
toward their budgets but are preserved. The `maintenance.slice` limit is shared
with Restic so simultaneous runs cannot each consume the full I/O budget.
Inspect runs with `journalctl -u shade-cache-clean.service`.

On restore, setup recreates a missing subvolume or empty stub. If a normal
directory contains files, inspect and relocate them before restarting
`shade-cache-setup.service`. Home Manager refuses to overwrite an existing
Cargo registry directory. Verify and migrate it while Cargo is idle.

### Recovery on Shade

Home Manager persists both `~/.codex` and `~/.agents`. Preserve the entire
`.agents` directory, including its skill lockfile, when moving machines.
Restore the privately licensed TX-02 archive before a clean desktop build.

```sh
nix-store --add-fixed sha256 /persist/home/usu/.local/share/licensed-fonts/berkeley-mono.zip
```

The archive is covered by Shade’s home backup. Keep it out of Git and public
caches. Downloads remain excluded. System timer stamps survive root rollback
under `/persist/var/lib/systemd/timers`.

### Operations on Shade

Each [mail account](modules/home/programs/email/accounts.nix) has an
`automaticSync` option. It controls scheduled IMAP sync, credential checks,
aerc polling, unified checks and inbox listeners. Only personal mail opts in.
Work sync is paused. For a deliberate one-off attempt, run `mail-sync work fast`.
Changing the marker alone cannot enable automatic work sync.

Dusk monitors Shade over WireGuard. Short laptop outages are expected.
After 36 hours offline, check power and connectivity with
`sudo wireguard-diagnose`. For missing telemetry check
`journalctl -u shade-telemetry.service`. A Gloam mirror older than 48 hours
while Shade is online warrants checking
`journalctl -u gloam-capacity-state-snapshot.service`. Personal backups
continue using the last verified mirror on refresh failure. Dusk reads the
latest completed Shade home snapshot every 15 minutes. A missing snapshot or
one older than 48 hours triggers a warning even while Shade is offline.

### Private Gloam deployment files

Ubuntu is the live deployment. Keep its local scripts out of Git and the Nix
store. On Shade, run the following from the working tree after editing local
deployment inputs. The first command saves a version, the second checks for
drift. Checkout requires a destination that does not exist.

```sh
nix run .#gloam-ops -- snapshot
nix run .#gloam-ops -- status
nix run .#gloam-ops -- list
nix run .#gloam-ops -- checkout VERSION ~/documents/gloam-recovery
```

The private directory `/persist/home/usu/.local/share/gloam-ops` is covered
by Shade's backup paths. Restore it first when recovering on a fresh machine.
The [manifest](scripts/gloam-ops.py) lists the exact scripts, service units,
proxy and OpenTofu files. Credentials, live state, and variable files must
stay outside those inputs. Recover credentials via agenix and use the
verified state mirror separately. Checkouts perform no deployment.
