# Velocity V1 benchmarks

All numbers are elapsed milliseconds. Median uses the midpoint for even samples. p95 is the nearest rank, sorted sample number ceil(0.95 × n). With 20 runs that is the second slowest observation. This small sample establishes scale. Repeat on an otherwise idle machine before setting budgets.

## Results • 31 December 2026

Apple A18 Pro, 8 GB, macOS 26.7.3, arm64. Checkout based on `4c822ef` with V1 probes. Python 3.15.2 driver, installed Eris voice environment with Python 3.13. No audio device, live provider or user data needed.

| Real Kokoro server after compilation, 20 samples per row | Median | p95 |
|---|---:|---:|
| Cold process launch to first complete PCM frame | 2,696.728 | 4,617.104 |
| Cold through end marker | 2,696.738 | 4,618.047 |
| Warm request to first complete PCM frame | 916.795 | 1,174.624 |
| Warm through end marker | 916.810 | 1,174.638 |
| Interrupt to replacement PCM | 1,845.239 | 2,153.095 |

The one-sentence fixture produced essentially all its sound at once. The warm median was about 1.78 seconds below the cold median. Actual savings from prewarming depend on when the user finishes speaking and how long the helper stays resident.

| Earlier run during Swift compilation, 20 samples per row | Median | p95 |
|---|---:|---:|
| Cold process launch to first complete PCM frame | 2,997.465 | 4,069.730 |
| Cold through end marker | 2,997.492 | 4,069.763 |
| Warm request to first complete PCM frame | 1,058.702 | 1,419.055 |
| Warm through end marker | 1,058.730 | 1,419.080 |
| Interrupt to replacement PCM | 2,106.290 | 2,461.547 |

Keep these runs separate. Cold p95 was higher after the build even though the median fell. Run order, caching, thermal state and other background work were uncontrolled. This comparison cannot establish a causal effect of compilation.

| Mac application executable, 20 samples per row after compilation | Median | p95 |
|---|---:|---:|
| Cold process and both fixtures, mixed real and mock | 17.128 | 26.167 |
| Warm round trip and both fixtures, mixed real and mock | 4.748 | 6.385 |
| Real local time command, first call | 8.775 | 13.133 |
| Real local time command, second call | 4.022 | 5.260 |
| Mock AI request encoding through sentence detection, first call | 0.884 | 1.396 |
| Mock AI request encoding through sentence detection, second call | 0.683 | 1.022 |

The existing budget check passed. It reported 14.2 MB on disk and 582 MB loaded voice footprint. It also saw an existing Eris process using 85 MB and averaging 0.6% of one core over 20 hours. That older process predates V1. A second 36 MB process was present during self-check. These are individual snapshots, not distributions or evidence of an improvement.

**Unmeasured** — microphone and acoustic output, live network/model latency, realistic memory libraries, GPU and battery. The offline mock has no transport delay. Neither mock timing nor a configured timeout estimates live AI latency. Earlier size, footprint and CPU observations are in [PERFORMANCE.md](PERFORMANCE.md).

## Run from the checkout root

The default budget check is unchanged. Velocity modes print distributions and do not enforce budgets. Use an existing installation for voice weights. No samples are played or written to disk. A missing model, broken pipe or timed-out worker fails the run.

### macOS

```sh
./build.sh
python3 tests/measure.py
python3 tests/measure.py --velocity native -n 20
python3 tests/measure.py --velocity voice -n 20
python3 tests/test_velocity.py
```

### Workloads and controls

- Each native pair starts the benchmark entry point in the application executable, sends one line and waits for results, then repeats in the same process. Cold includes launch, imports, fixture work and pipes. Warm includes the same work and pipes in the resident process. OS caches remain intact. GUI launch, recognition and device startup are excluded. For actual Mac GUI opening use the existing **opened in** field in Activity.
- The time command uses the real Quick parser and clock action with a fixed name, empty learned list and empty app inventory. It excludes the handlers before Quick, activity persistence and speech. Compare against the product's 200 ms goal only with a complete local trace.
- Mock AI serializes a fixed request, decodes a fixed Claude streaming delta, filters hidden markup and locates a complete sentence. The fixture never starts Claude or Codex.
- Each voice pair starts `voice/server.py` with a fresh process, sends “It is half past two.” using bf_lily at 1.05, drains the end marker and repeats. Cold includes imports, model initialization and the server's own warm-up. The first PCM time includes pipe transfer.
- The same server then gets eight sentences. After the first frame the driver advances generation, submits one replacement sentence and drains stale frames. The result includes unfinished work and synthesis of the new answer. It does not measure time to silence. Use `stop` to `interrupted` for local teardown and a loopback recording for acoustic silence.
- Hold power mode, thermal state, OS, model, output device and background workload constant. Record the commit, sample size and any failures. Use at least 100 pairs when comparing tails. Run cold and warm under the same conditions. Avoid pooling providers, modes and devices.

## Read real interaction timings

Launch the built app normally, select one mode and use fixed non-sensitive fixtures in a test profile. A live AI request uses the configured account, permissions and context and can incur charges. Collect local “What time is it?”, then a short factual AI request, each typed and spoken separately. For interruption, stop a multi-sentence answer while audio is playing. Repeat with fresh and reused sessions. Keep each workload separate.

In **Activity → Copy diagnostics**, extract only lines beginning with `velocity `. The rest of the existing report includes other diagnostic information. Do not post the clipboard or full report. After each batch of at most five turns run the extraction command. Use a fresh ignored file for each workload.

```sh
mkdir -p reports
pbpaste | grep '^velocity ' >> reports/mac-velocity.txt
python3 tests/measure.py --velocity traces < reports/mac-velocity.txt
```

The app stores up to five recent non-private traces in memory. Each has a random UUID and fixed numeric fields. The summarizer deduplicates completed IDs, groups by entry path and route, and excludes retries, cancellations, interruptions and unrouted dispatches from normal totals. It reports interrupted stop dispatch separately. Missing stages do not contribute zeros. The original coarse answer timings remain available for compatibility.

| Field or difference | Interpretation |
|---|---|
| endpoint | Last detected loud input to endpoint decision. If no reliable loud buffer exists the Mac starts at decision. Discard those samples for pause analysis. |
| transcript − endpoint | Close and final recognition, including any fallback wait |
| routed − transcript or typed | Synchronous checks up to Quick match or AI entry. A failed Quick action can fall through. |
| localDone − routed | Local execution through result selection. Later caption, history and playback can add time. |
| connect − routed | Preflight, provider choice, optional on-device attempt and UI preparation |
| context − connect | Synchronous link selection or creation |
| prepared − context | Context construction including memory, handover, offers and routing work |
| initMS | Separate duration from link construction to initial ready event. Reused links repeat their original value. Never add this to the trace or count repeats as independent launches. |
| ready − prepared | Remaining readiness wait after context preparation, often near zero |
| submitted − ready | Request encoding to outbound queue boundary |
| firstText − submitted | Provider path to first nonempty delta or fallback text. Includes writer queue, IPC, CLI, model, any network and event delivery. The CLI exposes no server-only timer. |
| sentence − firstText | Remaining stream wait plus visible-text filtering and sentence detection |
| tts − sentence, pcm − tts | Presentation and voice setup, then synthesis request to first accepted PCM on the UI thread. Cached audio can bypass both. |
| playback, output | Play request or started stream, then first positive level delivered on the UI thread. Output is the closer proxy. Buffering, scheduling and hardware still affect audibility. |
| providerDone, dispatchEnd, total | Provider completion, synchronous dispatch return and terminal elapsed time. Normal AI total waits for both provider and speaker idle. Silent caption timers count. Interruptions and cancellations end early. |

Offsets use monotonic clocks from last detected voice, typed input or direct AI entry. They may overlap. First occurrences win. The UI queue owns updates and formatting happens on diagnostic copy. Private sessions skip trace history. No new telemetry or conversation logging is added.

**Limits.** The core paths are Quick and foreground AI. Deferred screen/file handoffs can start a separate direct trace. Other asynchronous features may only show initial dispatch. A continuous speaker run belongs to its first owner. Deferred announcements, overlapping speech, approval prompts, retries and background work need individual inspection. A completed error can include its spoken error response. Use successful single-turn fixtures for latency comparisons.
