# Roadmap

Eris grows from a voice assistant into a personal intelligence layer: it remembers, learns, adapts and acts, and it belongs to its user. The full plan is in [SPECIFICATION.md](docs/SPECIFICATION.md); this page is the order of work. What exists today is in [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md).

One phase at a time, in small steps: Mac first, then Windows. Each phase ends with a test by someone who does not know the code, and a release.

| Phase | Name | Release | Needs |
|---|---|---|---|
| 0 | Lite: foundations, measuring, load on demand | 1.2.x | |
| 1 | Sentinel: one safety system for every AI | 1.3 | 0 |
| 2 | Brain: a private memory that lasts | 1.4 | 1, for private and encrypted notes |
| 3 | Nexus: any AI, one Eris | 1.5 | 1, 2 |
| 4 | Forge: skills she learns from you | 1.6 | 1, 2 |
| 5 | Chronos: picks up where you left off | 1.7 | 2, 4 |
| 6 | Vision: understands and uses the screen | 1.8 | 1 |
| 7 | Connect: tools and services from outside | 1.9 | 1, 4 |
| 8 | Presence: voice and timing | 1.10 | 2, 7 |
| 9 | Interface: a home for all of it | 1.11 | The parts it shows |
| 10 | Evolution: across devices | 2.0 | All |

The specification gives phase 1 the number 1.2. That number was already released, so every later one moves up by one. 2.0 stays.

## Phase 0, step by step

- [x] Audit, architecture, status, baseline
- [x] The voice loads on first use (Mac)
- [x] A script that measures against budgets, run by GitHub
- [ ] The same on Windows, and let Whisper go when it is not used
- [ ] Move the self-check out of `main.swift`
- [x] One list of safety cases that both versions have to pass ([safety.json](tests/safety.json))
- [ ] Say so when a note or conversation could not be saved (Mac)
- [ ] A log file that never holds secrets or requests
- [ ] Eco, Balanced and Performance modes

## Outside projects

Looked up on 28 December 2026. The rule stays: verify again and build a prototype before anything is added. So far Eris needs none of them.

| Project | Licence | What it means for Eris (MIT) |
|---|---|---|
| GRDB.swift, sqlite-vec, FluidAudio, KeyboardShortcuts, LaunchAtLogin, SQLCipher | MIT, Apache 2.0 or BSD | May be used. macOS already does what LaunchAtLogin does, and Eris uses that |
| Sparkle, MCP Swift SDK, MCP Servers, LiteLLM | GitHub does not recognise one licence | Read the licence files before use |
| Ice | GPL 3.0 | Ideas only, no code |
| ScreenHand | AGPL 3.0 | Ideas only, no code |
| Screenpipe | Commercial | Ideas only, no code |
| Anthropic Skills | None for the whole repository | Check each skill |
| Hammerspoon | MIT, but archived | Reference only, no longer maintained |
| The others in the specification | MIT, Apache 2.0, BSD or MPL 2.0 | References |
