# debian-server-setup

Bash scripts that set up a new Debian server from plain bash config files.
The server hosts game servers and homelab services, uses one or more
dedicated GPUs (NVIDIA, with AMD planned), and serves both private and public
web services.

> **Status: planning.** Nothing here is implemented yet.

## What will be supported (planned)

- **OS:** Debian's current stable release, today Debian 13 "trixie"
  (not a release in Debian's extended "LTS" phase)
- **Language:** bash only; nothing to compile or install first
- **Config:** bash config files (`config/server.conf` plus one file per game
  server or web service) drive every step
- **Network:** two Ethernet interfaces, one public and one private
- **Firewall:** ufw, denying all incoming *and* outgoing traffic by default
- **GPUs:** detected by vendor, then the matching driver is installed
  - NVIDIA: the main target; will be tested on the real server
  - AMD: planned, but **untested**: no AMD card is available to test on
- **Modules:** each one can be applied, removed, or checked with a read-only `status`
  - base: updates, users, SSH hardening, firewall
  - storage: disks, mounts, backups
  - gpu: detect NVIDIA/AMD cards, driver, GPU access for containers
  - containers: container runtime
  - game servers: one config entry per server
  - web: reverse proxy, public sites vs. private (VPN-only) services

## How it works (planned)

```mermaid
flowchart TD
    CFG[/"config/ files"/] -->|check + source| TOOL["setup.sh"]
    TOOL -->|apply / remove / status| BASE(["base"])
    TOOL -->|apply / remove / status| STO(["storage"])
    TOOL -->|apply / remove / status| GPU(["gpu"])
    TOOL -->|apply / remove / status| CTR(["containers"])
    TOOL -->|apply / remove / status| GAME(["game servers"])
    TOOL -->|apply / remove / status| WEB(["web"])

    classDef config fill:#E69F00,stroke:#000,color:#000;
    classDef tool fill:#56B4E9,stroke:#000,color:#000;
    classDef module fill:#F0E442,stroke:#000,color:#000;
    class CFG config;
    class TOOL tool;
    class BASE,STO,GPU,CTR,GAME,WEB module;
```

**Legend:** slanted box (orange) = config file · rectangle (blue) = `setup.sh` ·
rounded box (yellow) = module. Arrow labels show the calls.

Each module is its own script, run through one entry point:

```bash
sudo ./setup.sh <module> apply|remove|status
```

## Config files (planned)

Settings are plain bash files that `setup.sh` reads with `source`. Settings
that come once live in `server.conf`. Things that repeat get one file each.

```
config.example/        committed: copy to config/ and edit
config/                ignored by git: the real settings for this server
├── server.conf        hostname, NICs, users, SSH, disks, GPUs
├── games.d/
│   └── minecraft.conf one file per game server
└── services.d/
    └── wiki.conf      one file per web service
```

A worked example (values are placeholders):

```bash
# config/server.conf
PUBLIC_NIC="enp1s0"
PRIVATE_NIC="enp2s0"
SSH_ALLOW_FROM="192.168.1.0/24"

# config/games.d/minecraft.conf
NAME="minecraft"
RUN_ON="container"        # or "host", with HOST_REASON="..."
PORTS=("25565/tcp")       # opened on the public NIC
OUTGOING=()               # extra outbound ports, if the game needs any
```

Because sourcing a file runs it as code, `setup.sh` refuses any config file
or folder that is a symlink, isn't owned by the user running it (root, in
real use), or can be written by group or others. Each entry file is read in
its own subshell, so one game's settings can't leak into the next.

`./setup.sh check` validates everything and changes nothing:

- `server.conf`: `PUBLIC_NIC` and `PRIVATE_NIC` are set, valid and different
- each entry: `NAME` matches the file name; `RUN_ON` is `container`, or
  `host` with a `HOST_REASON`; every port looks like `25565/tcp` or
  `2456-2458/udp`

## Getting started on the server

Root runs these scripts, so keep the checkout root-owned. Otherwise anyone
who can edit the scripts can run code as root. The repo is private, so the
clone needs a GitHub login or a read-only deploy key on the server.

```bash
sudo git clone https://github.com/Karathera/debian-server-setup.git /opt/debian-server-setup
cd /opt/debian-server-setup
sudo cp -r config.example config
sudo chmod -R go-w config
sudo ./setup.sh check
```

## How `setup.sh` runs a module

```mermaid
flowchart TD
    YOU(["you"]) -->|"sudo ./setup.sh games apply"| SETUP["setup.sh"]
    SETUP -->|"require_root, require_debian, take_lock"| GUARD{"safe to change?"}
    GUARD -->|"no: error, exit 1"| STOP>"stopped, nothing changed"]
    GUARD -->|yes| CHECK{"config_check_all"}
    CHECK -->|"invalid: error, exit 1"| STOP
    CHECK -->|valid| MOD[["modules/games.sh in a subshell"]]
    MOD -->|"module_apply"| SYS[("system")]

    classDef person fill:#FFFFFF,stroke:#000,color:#000,stroke-dasharray:5 3;
    classDef script fill:#56B4E9,stroke:#000,color:#000;
    classDef decision fill:#F0E442,stroke:#000,color:#000;
    classDef module fill:#E69F00,stroke:#000,color:#000;
    classDef stop fill:#000000,stroke:#000,color:#FFFFFF;
    class YOU person;
    class SETUP script;
    class GUARD,CHECK decision;
    class MOD module;
    class STOP stop;
    class SYS person;
```

**Legend:** dashed box (white) = outside the scripts · rectangle (blue)
= `setup.sh` · diamond (yellow) = check · double-edged box (orange) = module ·
flag (black) = stopped. Arrow labels show the calls.

`status` skips the root, Debian and lock steps and only loads `server.conf`.
Exit codes: `0` done, `1` error (always with a message), `2` wrong arguments.

## Writing a module

A module is `modules/<name>.sh`, sourced by `setup.sh` in a subshell after
the config is loaded. It sets a description and three functions:

```bash
MODULE_DESC="one line for ./setup.sh list"

module_status() { ...; }  # read-only: report what is and isn't applied
module_apply()  { ...; }  # make the changes, say what changed, safe to re-run
module_remove() { ...; }  # undo only what module_apply created
```

Helpers from `lib/common.sh` and `lib/config.sh` are available: `info`,
`warn`, `die`, and `config_each_entry <games.d|services.d> <function>` to
visit each entry.

## Tests

```bash
./tests/run.sh
```

Runs as a normal user and changes nothing on the system. It points
`setup.sh` at throwaway config copies and the test-only modules in
`tests/modules/`, and checks the config rules, the error messages and the
exit codes. Cases that need root are skipped.

To cover the root-only paths too (`apply`, `remove`, the lock, the Debian
check, config owned by another user), run the suite inside a throwaway
Debian 13 container. It has no network, copies the repo to a root-owned
`/opt` the way the install steps do, runs the suite as root and then as
`nobody`, and is deleted afterwards:

```bash
docker pull debian:trixie
./tests/in-container.sh
```

Root here means root *inside the container*; nothing runs as root on the
machine that starts it.

## Network and firewall (planned)

The server has two NICs. `config/server.conf` names which one is which.

- **Public NIC:** only what the internet should reach: the reverse proxy
  (web), game servers, and the VPN endpoint.
- **Private NIC:** management and private services: SSH, admin web UIs,
  private (VPN/LAN-only) sites.

ufw denies all traffic in both directions by default. Each module opens only
the ports it needs, and only on the NIC it needs. Replies to allowed
connections pass automatically (ufw allows established connections).

```mermaid
flowchart LR
    NET(("internet")) -->|"80, 443, game ports, VPN"| PUB["public NIC"]
    LAN(("private LAN")) -->|"SSH, admin UIs"| PRV["private NIC"]
    PUB -->|"ufw input rules"| HOST{{"host services"}}
    PRV -->|"ufw input rules"| HOST
    PUB -->|"ufw route rules (DOCKER-USER)"| CTR[("containers")]
    PRV -->|"ufw route rules (DOCKER-USER)"| CTR
    HOST -->|"ufw output allowlist"| OUT(("outgoing"))
    CTR -->|"ufw route allowlist"| OUT

    classDef outside fill:#FFFFFF,stroke:#000,color:#000,stroke-dasharray:5 3;
    classDef nic fill:#56B4E9,stroke:#000,color:#000;
    classDef host fill:#E69F00,stroke:#000,color:#000;
    classDef ctr fill:#F0E442,stroke:#000,color:#000;
    class NET,LAN,OUT outside;
    class PUB,PRV nic;
    class HOST host;
    class CTR ctr;
```

**Legend:** dashed circle (white) = outside the server · rectangle (blue) =
network interface · hexagon (orange) = host services · cylinder (yellow) =
containers. Arrow labels show which ports and which ufw rules apply.

### Incoming ports (public NIC)

Examples of common defaults. Each service's config file sets the
real ports. Game defaults are from memory and must be checked per game.

- **Web (reverse proxy):** 80/tcp, 443/tcp, 443/udp (HTTP/3)
- **VPN (WireGuard):** 51820/udp (a common choice, not a fixed standard)
- **Minecraft Java:** 25565/tcp
- **Factorio:** 34197/udp
- **Source-engine games:** 27015/udp (game), 27015/tcp (RCON, keep private)

SSH (22/tcp) listens on the **private NIC only**.

### Outgoing allowlist

Denying outgoing traffic means every outbound need is listed explicitly:

- **DNS:** 53/udp and 53/tcp
- **Time (NTP):** 123/udp
- **apt, container images, GPU vendor repos, Let's Encrypt:** 80/tcp, 443/tcp
- **DHCP:** 67–68/udp, only if a NIC gets its address by DHCP
- **Per game:** some games register with a public server list; their
  outgoing ports go in that game's config file

### Docker and ufw

Docker writes its own firewall rules, so **ufw's normal rules do not apply
to container traffic**:

- Published container ports skip ufw's input rules, so `ufw deny` would not
  block them.
- Traffic *from* containers skips ufw's output rules, so "deny outgoing"
  would not cover it either.

Planned fix: add rules to Docker's `DOCKER-USER` chain through
`/etc/ufw/after.rules`, so container traffic is controlled with `ufw route`
rules in both directions. This is confirmed behavior for Docker's iptables
backend. Whether newer Docker releases using nftables behave the same has not
been checked yet.

## Containers vs. host (planned)

Services run in containers by default. They're isolated, easy to remove, and
pinned to an image version. Some things must run on the host:

- **Docker engine:** it is the container runtime, so it can't run inside itself.
- **GPU drivers:** they're kernel modules that must match the host kernel.
  NVIDIA also needs its container toolkit on the host to give containers GPU
  access. AMD's driver (`amdgpu`) ships in Debian's kernel and needs the
  `firmware-amd-graphics` package; containers reach the card through
  `/dev/kfd` and `/dev/dri`. *(AMD details from memory, not yet checked or
  tested.)*
- **ufw:** it filters traffic for the whole machine, containers included, so
  it must sit outside them.
- **SSH:** management access must keep working when Docker is broken or stopped.
- **WireGuard:** it's built into the kernel. A container would still need host
  networking and admin rights, so it gains no isolation.
- **Updates and backups:** they act on the host and on container data, and
  must run when Docker is down (systemd timers).

**In containers:** the reverse proxy, web services, game servers, and GPU
workloads. A game that can't run in a container (for example because of
anti-cheat) may run on the host, with the reason noted in its config file.

## Step 0: collect hardware and Debian info

[`scripts/collect-info.sh`](scripts/collect-info.sh) prints what's needed to
fill in the config files: boot mode and Secure Boot, CPU and IOMMU, memory/ECC,
disks, NVIDIA and AMD GPUs (driver, PCIe link, IOMMU group, AMD VRAM), NICs, and Debian apt
components and packages. It is read-only and writes no files.

It's a bash script, so it runs the same whether you launch it from bash, zsh or fish:

```bash
sudo ./scripts/collect-info.sh > info.txt
```

Without `sudo` it still runs but skips the DIMM/ECC details. The output
includes IP addresses and kernel arguments, so check it before sharing it.

## License

MIT. See [LICENSE](LICENSE).
