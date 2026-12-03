# debian-server-setup

Sets up a Debian server from one central TOML config file. The server hosts
game servers, uses one or more dedicated NVIDIA GPUs, and serves both private
and public web services.

> **Status: planning.** Nothing here is implemented yet.

## What will be supported (planned)

- **OS:** Debian 13 "trixie" (current stable)
- **Config:** a single `server.toml` drives every step
- **Modules:** each one can be applied, removed, or checked with a read-only `status`
  - base: updates, users, SSH hardening, firewall
  - storage: disks, mounts, backups
  - nvidia: driver, GPU access for containers
  - containers: container runtime
  - game servers: one config entry per server
  - web: reverse proxy, public sites vs. private (VPN-only) services

## How it works (planned)

```mermaid
flowchart TD
    CFG[/"server.toml"/] -->|read + validate| TOOL["setup tool"]
    TOOL -->|apply / remove / status| BASE(["base"])
    TOOL -->|apply / remove / status| STO(["storage"])
    TOOL -->|apply / remove / status| GPU(["nvidia"])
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

**Legend:** slanted box (orange) = config file · rectangle (blue) = setup tool ·
rounded box (yellow) = module. Arrow labels show the calls.
