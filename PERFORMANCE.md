# Performance

Measure on a Mac with `./build.sh && python3 tests/measure.py`. It makes no sound, opens nothing, takes about ten seconds, and fails if a budget is exceeded. GitHub runs it after every change. **Copy diagnostics** under **Activity** shows the memory, average processor use and opening time of the running app.

## How it is measured

- **App on disk, voice, a running Eris**: `tests/measure.py`. It counts memory as Activity Monitor does (`footprint`). For the processor it divides the time the running app has used by its age, and only if it has been open for more than an hour. So that number includes whatever was done with it. The voice is measured only where it is installed; its samples go nowhere.
- **Idle**: the processor time of the running app (`ps -o time= -p` with its number) read twice, about a minute apart, while nobody uses it. The difference divided by the time between is the share of one processor core. Do it in a quiet room and in one with sounds, because the wake word is what costs: nothing is recognised until the room gets louder than its usual background.
- **Budgets** are in `tests/measure.py`: 100 MB for the app, 250 MB of memory and 1% of the processor for a running one, 1,100 MB, 8 s and 2 s for the voice. They are limits against getting worse, not the targets below.

## Idle, 29 December 2026

| Standing by for the wake word | Processor |
|---|---|
| In a quiet room | about 0.6% |
| In a room with sounds | 1.4 to 2% |

So the target of 1% is met in silence, and missed while the wake word hears sounds.

## Baseline, 28 December 2026

MacBook with an Apple A18 Pro and 8 GB of memory, macOS 26.7.3.

| | Target | Measured | |
|---|---|---|---|
| App on disk | 100 MB | 5.1 MB | Met |
| Memory of the app, idle | 250 MB | 72 to 150 MB | Met (1.1.0, up for 19 hours) |
| Processor, average | 1% | 0.3% | Met (1.1.0, over 19 hours, wake word on, normal use included) |
| Memory with everything loaded | 500 MB "where feasible" | about 770 MB | Missed: 100 app, 550 voice, 115 Claude Code |
| Local command | 200 ms | Not measured | |
| Opening | 3 s | Not measured | Shown in the diagnostics from the next version |
| Sessions without a crash | 99.9% | Not measured | Eris reports nothing to us, by design |

The processor does more than the average when there is something to do: 9% over 40 seconds that included some activity. Before the newer numbers above, a quiet minute took 1.3% (2.4% before the hidden animations rested and the silent mode phrase was checked only once), and the open memory map about 6%, more while it is moved.

## Reported apart

| | |
|---|---|
| Voice, on disk | 469 MB: 337 model, 132 Python |
| Voice, in memory | 500 to 550 MB after one sentence. Long texts can take more |
| Voice, first sound | 2.4 to 3.5 s when not loaded, 0.8 to 1.3 s when loaded |
| Claude Code, waiting | 114 MB |

## What this led to

Eris used to load the voice whenever it opened, also at login, and drop it ten minutes later. It now waits until someone talks. That leaves about 500 MB free at every start.

A new conversation with ChatGPT sends 7,237 tokens for "hello". It was 10,873 before Codex's own four pages about being a coding agent and unused tools were left out (28 December 2026).

## Modes

| | Eco | Balanced | Performance |
|---|---|---|---|
| Requests at once | 1 | 4 | 6 |
| Voice leaves after | 1 minute | 10 minutes | Never |
| Speech recognition on Windows leaves after | 1 minute | 10 minutes | Never |
| Connected AI leaves after | 2 minutes | 15 minutes | 15 minutes |
| A conversation continues with a summary after | 40,000 tokens | 90,000 | 200,000 |
| Asks before one request uses more than (deep dive: four times) | 80,000 tokens | 300,000 | No limit |
| Orb, frames a second: resting, busy | 15, 30 | 30, 60 | 30, 60 |
| Helpers in a deep dive (Claude) | No | Yes | Yes |

What needs the user's OK is the same in all three.

## Not measured

- Anything on Windows. The voice and Whisper load when they are needed there too, but how much that saves has not been measured.
- Battery use, also what Eco mode saves, and a Mac with an older chip.

## Operation Velocity

See the [audit](VELOCITY_AUDIT.md), [repeatable benchmarks and trace definitions](VELOCITY_BENCHMARKS.md) and [experiment roadmap](VELOCITY_ROADMAP.md). The default budget check remains unchanged.
