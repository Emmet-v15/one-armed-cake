# one-armed-cake — agent guidelines

A one-armed CAKE router that fixes bufferbloat on the owner's VDSL2 line: a Raspberry Pi 4B on
one LAN port of the ISP router hands itself out as the gateway over DHCP and shapes both
directions on egress, after NAT. The repo also holds the live dashboard, the public read-only
view, the measurement toolkit, the raw data and the paper. What it is and how it works, for
people: [README.md](README.md).

## Commands

One entry point, `.\one-armed-cake.ps1 <command>` in PowerShell from the repo: alone it lists the
commands, `-WhatIf` prints what one would run.

| Verb | Command |
|---|---|
| dev | none: the shaper and dashboard need the box's interfaces, `tc` and sysfs, so they only run on the box |
| test | `.\one-armed-cake.ps1 test`: what the old CI ran, locally and quietly. `bash -n` on `install.sh` and `router/router-shaper` (Git Bash), ShellCheck at error severity if installed (skipped otherwise, never downloaded), a compile of `tools/*.py` and `echo/*.py`, `tools/analyze.py` on a temp copy of `data/` with its tables diffed against `paper/generated/`, and `bun build` of `dashboard/server.ts` and `relay/relay.ts` into a temp dir. A few seconds |
| build | the paper: `cd paper; latexmk -pdf paper.tex`. Tables and numbers: `python tools/analyze.py` (rewrites `paper/generated/` and `paper/figures/`) |
| deploy | `.\one-armed-cake.ps1 deploy -Confirm`, only on the owner's word (see Deploy) |
| status | `.\one-armed-cake.ps1 status`: read-only over `ssh homenet`. Services, profile, CAKE stats per tin, and each installed file against this checkout. Logs: `ssh homenet journalctl -u router-shaper -u netmon -n 50` |
| measure | `tools/exp.py` (experiment driver), `tools/capan.py` (capture analyser), `tools/valcap.ps1` (admin, pktmon): these load the house's line or capture traffic, so they run only when the owner asks ([docs/measurement.md](docs/measurement.md)) |

## Live

- **The box:** `ssh homenet` (192.168.1.2, Debian 13, key-only, passwordless sudo). Every device
  in the house reaches the internet through it.
  - `router-shaper.service` runs `/usr/local/sbin/router-shaper`, config `/etc/router-shaper.conf`
    (`PROFILE=max`, `PORT_FORWARDS`, `GAME_RELAY`). It owns nft `table ip one_armed_cake`.
  - `dnsmasq` serves the house's DHCP from `/etc/dnsmasq.d/router.conf` (hand-written, not the
    installer's `one-armed-cake.conf`). The ISP router's DHCP is off.
  - `netmon.service`: the dashboard, Bun, `/opt/netmon`, http://192.168.1.2/ on port 80.
  - `netmon-tunnel.service`: reverse SSH tunnel to empire for the public view.
- **empire:** `homenet-echo.service` (UDP echo on 5201, the dashboard's latency probe) and
  `netmon-relay.service` (127.0.0.1:3091) behind nginx at https://homenet.v15.studio.
- **Main equals live** (2026-12-05): every file the installer puts on the box matches main,
  including `GAME_RELAY` (taken from the box) and the redesigned dashboard (from the tag
  `archive/dashboard-redesign`). `status` shows `same` for each; a `DIFFERS` means someone
  changed the box or main since.
- An agent never starts, stops, restarts, reconfigures or reinstalls anything on the box or on
  empire. Read-only inspection over ssh is fine.

## Verification

`.\one-armed-cake.ps1 test` passes. Nothing here exercises `tc` or nftables, so a change to
`router/router-shaper` or `install.sh` also gets `install.sh --dry-run` read through, and the owner
decides when it goes live. Numbers in the README and paper come from `tools/analyze.py`; change
the data or the script, never the generated files by hand.

## Testing

The gate is static: syntax, lint, compile, bundle, and the table reproducibility check. It opens
no window, touches no network and writes only to a temp dir it deletes. There is no unit-test
suite. Measurements (`tools/exp.py`, `valcap`) are not tests: they saturate the live line, so they
never run as part of a check.

## Deploy

One route: `.\one-armed-cake.ps1 deploy -Confirm` (args go to `install.sh`, e.g. `--dry-run`). It
pipes `git archive HEAD` to the box, unpacks it in `/tmp` (tmpfs) and runs
`sudo /tmp/one-armed-cake/install.sh`, which keeps the existing `/etc/router-shaper.conf` and,
without `--dhcp`, leaves dnsmasq alone. Never pass `--dhcp` here: the box's DHCP is the
hand-written `router.conf`, and `--dhcp` would add a second dnsmasq config beside it. Without `-Confirm` it prints a warning and stops. It needs
the owner's word every time: a bad install takes the whole house offline. Check it landed with
`.\one-armed-cake.ps1 status` (files `same`, services `active`) and the dashboard. If the box
dies, the fix is to re-enable the ISP router's DHCP ([docs/operations.md](docs/operations.md)).

## Conventions

- Plain English in docs and messages to the owner. No hardware purchases.
- LF line endings everywhere (`.gitattributes`): a CRLF in a shebang breaks the box.
- SD-card writes stay under 10 GB/year: `/tmp` is tmpfs, journald is volatile. Don't
  re-investigate wear.
- Line capacity drifts, and the line has been upgraded: about 32 down / 5.9 up Mbit/s measured at
  the box on 2026-12-21, against ~5.9/2.0 sync for the paper's reference line. The live caps
  (`DL_RATE=25500kbit`, `UL_RATE=5400kbit`) come from that day's sweep
  ([docs/research/line-upgrade-sweep-2026-12-21.md](docs/research/line-upgrade-sweep-2026-12-21.md)).
  Re-measure at the wire before retuning rates.

## Off-limits

Each of these needs the owner's explicit word:

- Anything that changes the box or empire: deploys, config edits, service restarts, `router-shaper profile`.
- **Shaping stays on eth0 egress, not ingress.** Ingress runs before NAT is reversed, so hosts are
  invisible. Egress splits by destination into `ifb-down` and `ifb-up`.
- **`nat` on ifb-up, `nonat` on ifb-down.** Without `nat`, CAKE sees the whole LAN as one host.
- **Fair split, not per-host priority** (`FAIRNESS=fair`): demoting others to Bulk made tail
  latency about 10x worse, even for the favoured PC.
- **cake-autorate stays disabled** (it steered blind through ICMP policing and cost ~34% of
  throughput; left installed at `/opt/cake-autorate`).
- Ping loss is ICMP policing upstream, not a line fault: never cite it as proof, and don't raise
  ICMP sampling to 10/s.
- Only one DHCP server: the box. Two racing shows up as devices bypassing the box with zero
  counters. IPv6 stays off on the ISP router (with RA it becomes a bypass).
- The public view stays allow-listed in `publicView()` in `dashboard/server.ts` (no MAC, IP or
  hostname) and GET-only.

## Docs

- [docs/installation.md](docs/installation.md): hardware, the installer, DHCP, the reflector
- [docs/architecture.md](docs/architecture.md): why egress, why `nat`, the classifier
- [docs/configuration.md](docs/configuration.md): every setting in `router-shaper.conf`, picking rates, `PORT_FORWARDS`
- [docs/dashboard.md](docs/dashboard.md): UI, HTTP/WebSocket API, latency probe
- [docs/measurement.md](docs/measurement.md): experiments, localizing delay, pitfalls
- [docs/operations.md](docs/operations.md): profiles, troubleshooting, recovery
- [docs/public.md](docs/public.md): the public read-only view
- [docs/research/](docs/research/): gaming vs max on today's line, the cap sweep plan
- [paper/paper.pdf](paper/paper.pdf), source `paper/paper.tex`
- Workspace standard: `~/projects/WORKFLOW.md`
