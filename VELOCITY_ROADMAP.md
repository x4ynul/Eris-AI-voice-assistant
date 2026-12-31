# Velocity roadmap

V1 ends with instrumentation and a baseline. The following experiments require separate review. The [audit](VELOCITY_AUDIT.md) ranks candidates and the [benchmark guide](VELOCITY_BENCHMARKS.md) defines the measurements.

## 1. Close the measurement gaps

- Repeat voice runs on an idle Mac. Collect at least 100 trials per comparison for tail decisions. Record cold process, warm process and cached greeting separately.
- Use a clean profile and consented synthetic phrases. Collect end-of-speech to output and total, grouped by provider, mode, device, local versus AI and typed versus spoken. Include streamed and final-only replies. Report failed, cancelled, clipped and missing samples separately.
- Verify output timing against loopback on built-in and Bluetooth devices. Measure time to silence as well as time to replacement. Compare the last loud buffer with labeled speech endings in quiet and noisy rooms.
- Compare clean start, first request, steady state, interruption and post-idle release. Record app and helper CPU seconds per turn, peak and settled memory separately, GPU activity and energy over fixed-duration runs. Use Activity Monitor and Instruments on Mac. Retain only aggregate counters. Keep visibility, battery state and screen brightness fixed. Avoid double-counting shared memory.

## 2. Decide by evidence

| If the paired runs show… | First experiment | Reject if… |
|---|---|---|
| TTS startup survives the overlap with speech | Compare existing warm policies and observed cache hit rates | Idle residency, wake CPU or energy increases without a measured latency benefit |
| Provider path dominates | Split fresh and reused sessions, compare input counts and handshake waits on identical fixtures | Any consent, context or private-session boundary changes |
| Endpoint dominates | Replay short commands, hesitant speech and mid-sentence pauses across current settings | More cutoffs, false activations or dropped words |
| Replacement audio stalls | Measure stale frames and time spent finishing old chunks under fixed interruptions | Old speech becomes audible, or normal speech develops gaps |
| Local time grows with notes or reply length | Profile generated libraries at 0, 100 and 1,000 notes and short versus long streams | Recall changes, hidden tags become visible or memory grows unchecked |
| Idle resource use dominates | Compare existing Eco, Balanced and Performance modes with equal workloads | Reduced reliability, missed interruptions or delayed actions |

## 3. Gate later changes

Choose a single measured bottleneck per review. Alternate baseline and candidate runs on the same hardware. Publish absolute median and p95, sample count, resource deltas, error rate and worst regressions. Keep the current budgets in `tests/measure.py`. Treat the historical 200 ms local command goal as a separate product target with an explicit start and end. Do not infer battery savings from a lower latency alone. Preserve approval behavior, privacy, voice quality and the existing orb. Roll back a candidate if a correctness check fails or repeated trials cannot separate the gain from normal variation.
