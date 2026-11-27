# Download re-sweep plan (2026-11-27)

Goal: set new download caps for both profiles on today's line, and confirm the
"always fair" rule holds in both. Findings behind it:
[gaming-vs-max-2026-11-27.md](gaming-vs-max-2026-11-27.md).

Outputs:
- `DL_RATE` for Gaming: the highest cap with flat latency, minus a drift margin.
- A cap for Max: near line rate, but still low enough that CAKE stays the
  bottleneck, which is what keeps the fair split.
- `GAMING_RTT`: keep 30 ms, or go back to 100 ms.

Nothing here has been run. Phases 0 and 2–4 touch the live box, the reflector
or this PC's network settings, and each needs your OK before it starts.

## Phase 0: preconditions (blockers found while planning)

**Status 2026-11-27 03:05:** items 1 and 3 are done. The old home IP was
allowed in two places, the VM's firewalld `public` zone and the cloud network
security group (OCI NSG). Both now allow the current IP for TCP and UDP 5201,
and the old IP is removed. Backups on the reflector:
`/etc/firewalld/zones/public.xml.bak-20261127` and
`~/nsg-5201-before-20261127.json`. UDP echo from this PC: 30/30 replies. The
dashboard probe is back on UDP. `/tmp/labsrv.py` is copied (`/tmp` may be
cleared on reboot). If the home IP changes again, update both places.

1. **The reflector is blocking us.** The echo service is running on the
   reflector and listening on UDP 5201. But its nftables rule only accepts one
   old home IP, and the line now connects from a different public IP. Five UDP
   probes from this PC all timed out, and the dashboard probe has fallen back
   to TCP (`probe.mode: tcp`). Fix: allow the current home IP for UDP 5201
   (and TCP 5201 for `labsrv.py`) on the reflector. A new public IP also points
   to the DSL session reconnecting, which fits a retrain to a higher sync.
2. **Sync rate from the hub (you).** Note the downstream and upstream sync
   and the attainable rate on the hub's status page. Caps below are set as a
   share of downstream sync, `S`.
3. **Copy `tools/labsrv.py` to `/tmp/labsrv.py` on the reflector.** `exp.py`
   starts it on every run, download included. It isn't there now.
4. **Client:** this PC is fine: wired, 1 Gbit/s, gateway is the box, and it has
   curl and Python 3.12. Check that `DL_URL` (the tele2 100 MB file) still
   answers (`curl -I`). Close Steam and any other big downloads.
5. **Pick a quiet window of about 45 minutes.** The line is saturated for most
   of it, and caps change live, so nobody should be gaming. If a run dies
   halfway, restore with `sudo router-shaper profile max` on the box.
   `exp.py` also restores the configured profile and marking by itself on exit.

## Phase 1: small exp.py changes (local code, no live effect)

The September driver can't answer the new questions. Three changes, keeping the
paper's defaults so its data still reproduces:

- `--caps "unlimited:100ms,6200:30ms,..."` instead of the hard-coded list
  ([tools/exp.py:184](../../tools/exp.py:184)).
- `--load SECONDS` (default stays 8). Use 30 here, so goodput reflects steady
  state, not slow start.
- **Steady-state goodput**: read the client's entry in the box's
  `nft ... set down` byte counter at the start of the steady window and at
  the end of the load. That gives a per-host rate measured at the shaper,
  which ignores other devices. Keep the old `goodput_mbps` next to it.
- Write to a new file (`data/results-download-2026-11.jsonl`), so
  `tools/analyze.py` and the paper's tables stay untouched.

For phase 4, also a `--second-ip` option that binds half the curls to a
second LAN address (`curl --interface`).

**Done 2026-11-27** (uncommitted, in `tools/exp.py`). Tested without loading
the line: the arguments validate, the read-only router sample parses the live
`nft` set and `ifb-down` counter, and `analyze.py` still reproduces the paper's
tables. Not tested yet: a real trial, which needs phase 0.

Commands, once phase 0 is done (set `S`-based caps after reading the hub):

```bash
# tele2's test file no longer answers; thinkbroadband's (UK, plain HTTP) works
export REFLECTOR=<reflector host> REFLECTOR_SSH=<reflector ssh> ROUTER_SSH=<router ssh> \
  DL_URL=http://ipv4.download.thinkbroadband.com/100MB.zip
python tools/exp.py download --reps 4 --load 30 --out data/results-download-2026-11.jsonl \
  --caps "unlimited:100ms,6100:30ms,5800:30ms,5450:30ms,5100:30ms,4800:30ms"
python tools/exp.py download --reps 4 --load 30 --out data/results-download-2026-11.jsonl \
  --caps "<G>:30ms,<G>:100ms"
python tools/exp.py download --reps 3 --load 30 --out data/results-fair-2026-11.jsonl \
  --streams 8 --second-ip 192.168.1.15 --second-streams 1 \
  --caps "unlimited:100ms,<M>:100ms,<G>:30ms"
```

For phase 4, add the second address with
`New-NetIPAddress -InterfaceAlias Ethernet -IPAddress 192.168.1.15 -PrefixLength 24 -SkipAsSource $true`
(elevated). `-SkipAsSource` stops Windows using it for anything but the bound
curl. Remove it afterwards with `Remove-NetIPAddress -IPAddress 192.168.1.15`.

## Phase 2: cap sweep (about 15 min): done 2026-11-27, see the report, section 6

Marking on, `rtt 30ms`, 4 streams, 30 s load, 4 interleaved reps.

| condition | cap (wire kbit/s) |
|---|---|
| reference | unlimited, rtt 100 ms |
| 95% | 0.95 S |
| 90% | 0.90 S |
| 85% | 0.85 S |
| 80% | 0.80 S |
| 75% | 0.75 S |

**S estimated without the hub: about 6400 kbit/s** (CAKE units, which is
what `bandwidth` means here). That gives the caps 6100, 5800, 5450, 5100 and
4800.

How it was estimated: on 2026-11-27 at about 03:45, Max profile, a 2-minute
passive sampler ran on the box. It sent a 2 Hz UDP echo to the reflector and
read `ifb-down`'s tx counter every 0.5 s. The RTT was 15.6 ms at idle, 21.5 ms
median and 87 ms p90. When every probe in a 2 s window sits at least 25 ms
above idle, the DSLAM's queue is standing, so the line is running flat out.
That held for 15 windows, and they agree closely: 6.08–6.22, median **6.19
Mbit/s** of Ethernet frames. Strip the 14-byte Ethernet header, then add
CAKE's own accounting (34 bytes overhead, ×65/64 PTM):
6.19 × 1500/1514 × 1558/1500 ≈ **6.37 Mbit/s**, the rate at which CAKE would
see the line. The 0.5 s peaks of up to 6.65 are timing jitter, not capacity.

This is the bottleneck in CAKE's terms, not the hub's sync figure, which runs
higher. The cap has to sit below this number. September's 5.9 Mbit/s sync
gave roughly 5.1–5.2 in the same terms, because its 5300 cap already behaved
like unlimited. So the line has gained about 20–25%.

Upstream: no way to tell passively, because the 1800 kbit cap always binds.
Assume about 2.0 Mbit/s sync, unchanged, and leave `UL_RATE` alone.

Educated guess before the sweep:
- **Gaming:** a flat point G of about 5500 kbit. September's was 4500, about
  87% of that line's bottleneck, and 0.87 × 6370 ≈ 5540. Minus 5% for drift,
  that gives `DL_RATE` about **5200 kbit**.
- **Max:** a cap of about **6000 kbit**, about 94%.

The sweep decides.

Six conditions × 4 reps × about 37 s is about 15 minutes.

How to pick:
- **Gaming cap G**: the highest cap where every rep has a steady p99 within
  about 10 ms of idle p99 and no steady loss. Set `DL_RATE` to G minus about 5%
  for drift. On the September line, 4500 kbit was this point, at about 76% of
  sync.
- **Max cap M**: the highest cap that still beats unlimited clearly on steady
  median, and where `ifb-down` actually queues (download tins show nonzero
  `drops`/`marks` during the trial). That means CAKE is still the bottleneck.
  Expect about 90–95% of S.

## Phase 3: rtt check (about 5 min)

At cap G: `rtt 30ms` vs `rtt 100ms`, 4 reps each. Keep 30 ms unless 100 ms gives
more steady goodput with the same p99. This tests the comment in `rates()` that
30 ms costs nothing, which the committed data never isolated.

## Phase 4: fairness check (about 7 min)

dual-dsthost needs two LAN addresses. Option A, recommended: add a second static
IP to this PC's Ethernet, outside the DHCP pool, for example 192.168.1.15, for
the duration of the test, and remove it afterwards. Option B: a phone downloads
a big file by hand at the same time.

- Host 1: 8 curl streams. Host 2: 1 stream.
- Three conditions: unlimited, M, G. 3 reps each.
- Per-host share from the box's `@down` counters.
- Pass: at M and G, host 2 gets about 40–50% of the throughput. Expected at
  unlimited: about 1/9, since the DSLAM is FIFO.

This confirms whether "every device gets a fair cut" holds in each mode.

## After the runs (needs your OK to apply)

1. Set `DL_RATE=<G - 5%>` in `/etc/router-shaper.conf` on the box, and update
   the example config's comments to today's numbers.
2. Replace Max's `unlimited` with a cap: a new `MAX_DL_RATE` read in `rates()`
   ([router/router-shaper](../../router/router-shaper)), with empty meaning `unlimited`, so
   the old behaviour is one setting away. `tc qdisc change` already handles
   switching between `bandwidth X` and `unlimited`.
3. Update the dashboard's Max tooltip ([dashboard/index.html:182](../../dashboard/index.html:182)),
   [docs/architecture.md](../architecture.md) and
   [docs/configuration.md](../configuration.md) to say Max is capped near line rate
   and stays fair.
4. Commit the live-only `GAME_RELAY` change to git, or revert it on the box.

## Not in this sweep

- Valorant upload delay while the tailnet relay is busy: run
  `tools/valcap.ps1` during a match.
- Which inbound flows land in the download Voice and Bulk tins: a temporary
  nft counter, before deciding whether to bleach remote DSCP.
- Upload cap: unchanged unless the hub shows the upstream sync rose
  noticeably above 2.0 Mbit/s.
