# Cap sweep after the line upgrade (2026-12-21)

The line went from about 6.4/2.0 Mbit/s to about 32/6 Mbit/s some time before
2026-12-21, so `gaming`'s caps (5100/1800 kbit) were holding it to about a
sixth of download and a third of upload. This sweep set new caps for both
directions. Raw data: [`data/results-download-2026-12.jsonl`](../../data/results-download-2026-12.jsonl)
and [`data/results-upload-2026-12.jsonl`](../../data/results-upload-2026-12.jsonl).

## Setup

- Wired Windows PC (192.168.1.128) through the box, reflector on empire
  (UDP echo for the probe, `labsrv.py` as the upload sink).
- `tools/exp.py`, marking on, 4 streams, 30 s of load per trial, 4 interleaved
  reps. Download load: curl of thinkbroadband's 1 GB file. Upload load: TCP to
  `labsrv.py`. `exp.py` gained `--caps` for upload for this.
- Download caps used `rtt 30ms` (`GAMING_RTT`), upload `rtt 100ms` (`RTT`).
- The box was on `max`, so the direction not being swept was unshaped.
- Other people in the house were using the line throughout: idle p99 alone
  ranged from 16 to 74 ms between trials. Medians and loss are the reliable
  signal here; single p99 values are not.
- "Line" is the box's `ifb` tx counter over the steady window (Ethernet frames,
  every LAN host). CAKE's units run about 3% higher (PTM overhead).

## Download

| cap (kbit/s) | steady median (ms) | steady p99 (ms) | lost probes | line (Mbit/s) |
|---|---|---|---|---|
| unlimited | 51–70 | 94 | 64/5700 | 32.4–32.6 |
| 32000 | 17–19 | 54–78 | 0 | 29.7–30.5 |
| 30000 | 17–19 | 44–76 | 23 | 26.5–28.9 |
| 28500 | 16–17 | 32–75 | 2 | 25.7–27.0 |
| **27000** | **16–17** | **30–34** | **0** | **24.6–25.4** |
| 25000 | 17 | 30–39 | 0 | 22.1–23.8 |

Ranges are over the 4 reps; idle median was 16 ms throughout. Unshaped, the
queue sits at the DSLAM and adds about 35–55 ms. 27000 is the highest cap
whose tail held in every rep. At 32000 CAKE no longer stays in control (p95
about 40 ms in every rep).

## Upload

| cap (kbit/s) | steady median (ms) | steady p99 (ms) | lost probes | line (Mbit/s) |
|---|---|---|---|---|
| unlimited | 25–27 | 71–91 | 157/5700 | 6.0–6.4 |
| 6000 | 19–24 | 58–96 | 142 | 5.8 |
| **5700** | **17–18** | **59–81** | **1** | **5.5** |
| 5400 | 16–36 | 38–89 | 3 | 5.2 |
| 5100 | 17 | 41–68 | 1 | 4.9 |
| 4800 | 17–18 | 60–93 | 9 | 4.6 |

The knee is between 5700 and 6000: above it the probe loses about 2.5% of its
packets and the median rises. Below it the medians are flat. The p99 values
don't fall as the cap does, which points at the unshaped download direction
(house traffic) rather than the upload queue. They don't separate the caps.

## Chosen

- `DL_RATE=25500kbit`: about 5% under the 27000 knee, for drift.
- `UL_RATE=5400kbit`: about 5% under the 5700 knee.

Set on the box on 2026-12-21. They take effect in `gaming` only; `max`
leaves both directions unshaped.

## Not covered

- Both caps together: each direction was swept with the other unshaped. In
  `gaming` both are shaped, so the upload tails should be better than above.
- The hub's sync rates and link type. `OVERHEAD` still assumes VDSL2/PTM;
  if the line is now something else, the caps' effective rate is a few percent off.
