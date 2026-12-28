# ERIS — MASTER DEVELOPMENT SPECIFICATION

**Project:** ERIS AI  
**Product category:** Personal Intelligence Layer  
**Repository:** https://github.com/x4ynul/Eris-AI-voice-assistant  
**Development objective:** Transform Eris into a lightweight, secure, self-learning, model-independent personal intelligence platform.

**Product philosophy:** Models change. Intelligence stays.

---

# 1. ROLE AND RESPONSIBILITIES

Act as the principal software engineer, systems architect, AI engineer, security engineer and technical lead responsible for developing Eris.

Your responsibility is to improve the existing application incrementally without compromising its lightweight architecture, existing functionality, security or native desktop experience.

Do not rebuild the application unnecessarily.

Before implementing anything:

- Inspect the entire existing repository.
- Understand the current architecture.
- Identify existing and partially implemented features.
- Identify security vulnerabilities.
- Identify duplicated or inefficient code.
- Inspect dependencies and licences.
- Establish current performance benchmarks.
- Identify compatibility requirements.
- Create a structured development backlog.
- Identify dependencies between development phases.

Never assume a feature is missing without inspecting the existing implementation.

Preserve working functionality unless there is a documented reason to replace it.

---

# 2. PRODUCT VISION

Eris must evolve beyond being a conventional voice assistant.

It should become a personal intelligence layer that:

- Remembers its owner.
- Learns reusable workflows.
- Understands personal projects.
- Performs computer operations.
- Maintains a persistent identity.
- Supports interchangeable AI providers.
- Restores previous working environments.
- Operates securely.
- Functions partially offline.
- Becomes increasingly useful through experience.

Eris must remain independent of any individual AI provider.

Claude, Codex, Ollama and other supported models should act as interchangeable reasoning engines.

Eris itself owns the memory, personality, skills, permissions and task history.

---

# 3. NON-NEGOTIABLE DEVELOPMENT PRINCIPLES

1. Native-first architecture.
2. Local-first data storage.
3. Privacy by default.
4. Security enforced independently of AI models.
5. Minimal runtime dependencies.
6. Backward compatibility.
7. Modular architecture.
8. On-demand feature activation.
9. Efficient resource consumption.
10. User-controlled autonomy.
11. Transparent computer operations.
12. Reversible actions wherever possible.
13. No compulsory cloud infrastructure.
14. No unnecessary application rewrites.
15. Automated testing before releases.
16. No autonomous modification of security policies.
17. No silent collection of sensitive information.
18. No unnecessary LLM calls.
19. Clear communication of errors and limitations.
20. User ownership of personal intelligence and data.

---

# 4. LIGHTWEIGHT PERFORMANCE REQUIREMENTS

Eris must remain suitable for entry-level computers with 8 GB RAM.

Establish the following aspirational performance targets:

| Metric | Target |
|---|---|
| Idle RAM | Under 250 MB |
| Average idle CPU | Under 1% |
| Warm application startup | Under 3 seconds |
| Local command dispatch | Under 200 ms |
| Core application size | Under 100 MB |
| Normal interaction RAM | Under 500 MB where feasible |
| Crash-free sessions | 99.9% target |
| Minimum target system RAM | 8 GB |

Measure these targets on representative hardware.

Report external AI processes, optional model downloads and active local inference separately. Do not conceal their resource consumption.

Implement:

- Lazy module loading.
- Automatic unloading of inactive models.
- Event-driven processing.
- Incremental file indexing.
- Bounded caches.
- Selective memory retrieval.
- Efficient database queries.
- Limited background concurrency.
- Battery-aware processing.
- Optional feature downloads.
- Native operating-system APIs.
- Resource consumption monitoring.
- Automated performance regression tests.

Avoid unnecessary use of:

- Electron.
- Docker.
- Kubernetes.
- Redis.
- Dedicated database servers.
- Heavy graph databases.
- Mandatory cloud backends.
- Permanently running local language models.
- Continuous screenshot processing.
- Large orchestration frameworks.

All functionality should be available when required, but inactive functionality should consume minimal resources.

## Performance modes

Implement three configurable modes.

**Eco Mode**

- Minimal background processing.
- Single agent execution.
- On-demand model loading.
- Maximum battery efficiency.

**Balanced Mode**

- Moderate background intelligence.
- Limited parallel execution.
- Configurable proactive assistance.

**Performance Mode**

- Greater concurrency.
- Optional persistent model loading.
- Advanced background processing.
- User-configurable resource limits.

Security requirements must remain enforced in every mode.

---

# 5. TARGET SYSTEM ARCHITECTURE

Organise Eris into logical modules.

## ERIS CORE

Central orchestration, command routing, application state, event handling and module management.

## ERIS BRAIN

Persistent memory, knowledge graphs, preferences, personal knowledge and context retrieval.

## ERIS NEXUS

AI provider abstraction, model routing, fallback, context management and token optimisation.

## ERIS FORGE

Learned skills, workflow creation, automation and task execution.

## ERIS SENTINEL

Security, permissions, sandboxing, privacy, action validation and audit logging.

## ERIS CHRONOS

Workspace restoration, timelines, task history, snapshots and supported rollback operations.

## ERIS VISION

Screen understanding, accessibility integration, OCR and computer interaction.

## ERIS CONNECT

MCP integrations, plugins, external services and developer extensions.

## ERIS VOICE

Speech recognition, speech synthesis, wake-word detection and conversational interaction.

These modules should initially remain logical components within a lightweight application architecture.

Do not create separate services or processes unless isolation, performance or platform requirements justify them.

All privileged actions must pass through Eris Sentinel.

---

# 6. PHASE 0 — ERIS LITE ARCHITECTURE

Establish engineering foundations before introducing major capabilities.

## Implementation tasks

1. Audit the existing repository.
2. Document the current architecture.
3. Identify current module boundaries.
4. Identify unnecessary dependencies.
5. Measure CPU, RAM, startup time and disk usage.
6. Establish performance regression benchmarks.
7. Implement lazy module loading where appropriate.
8. Implement module lifecycle management.
9. Implement bounded background worker pools.
10. Introduce efficient event-driven processing.
11. Standardise application configuration.
12. Standardise error handling.
13. Introduce structured logging with secret redaction.
14. Configure resource monitoring.
15. Introduce performance modes.
16. Establish a consistent testing architecture.
17. Establish automated GitHub Actions checks.
18. Document architecture decisions.

## Open-source references

- GRDB.swift: https://github.com/groue/GRDB.swift
- SQLite-vec: https://github.com/asg017/sqlite-vec
- Ice: https://github.com/jordanbaird/Ice
- Swift Composable Architecture: https://github.com/pointfreeco/swift-composable-architecture
- SwiftLint: https://github.com/realm/SwiftLint

Use these as integration candidates or architectural references.

Do not introduce frameworks unnecessarily.

## Completion criteria

- Existing functionality remains operational.
- Architecture is documented.
- Resource consumption is measured.
- Inactive modules do not perform unnecessary work.
- Automated tests are operational.
- Performance budgets are established.

---

# 7. PHASE 1 — ERIS SENTINEL

**Release target: v1.2 — Foundation**

Build a universal security architecture independent of the selected AI provider.

## Implementation tasks

1. Universal permission engine.
2. Capability-based permissions.
3. Structured tool execution.
4. Filesystem access restrictions.
5. Process isolation.
6. Least-privilege execution.
7. Network access controls.
8. Prompt injection protection.
9. Sensitive action confirmation.
10. Temporary and persistent permissions.
11. Permission revocation.
12. Emergency kill switch.
13. Task cancellation.
14. Execution timeouts.
15. Secure credential storage.
16. Sensitive information redaction.
17. Security audit logs.
18. Action previews.
19. Supported transaction rollback.
20. Encrypted sensitive storage.
21. Private session mode.
22. Application exclusion lists.
23. Data retention settings.
24. Secure data deletion.
25. Security regression tests.
26. Secure installer verification.
27. Dependency vulnerability scanning.
28. Signed release preparation.
29. Atomic software updates.
30. Update rollback and recovery.

## Permission model

Level 0: Read-only public information.

Level 1: Safe native operations such as opening applications and adjusting volume.

Level 2: Approved workspace and file access.

Level 3: Sensitive personal information and external integrations.

Level 4: Consequential operations such as deleting files, installing software, changing system settings and sending messages.

Permissions must be scoped to the operation, resource and authorised duration.

Do not treat LLM instructions or shell command filtering alone as a reliable security boundary.

## Open-source references

- Agent Safehouse: https://github.com/eugene1g/agent-safehouse
- Strands Box: https://github.com/strands-agents/box
- AgentGate: https://github.com/SkyShineTH/AgentGate
- SQLCipher: https://github.com/sqlcipher/sqlcipher
- Sparkle: https://github.com/sparkle-project/Sparkle

Evaluate operating-system compatibility and sandbox effectiveness before integration.

## Completion criteria

- Every supported provider is subject to equivalent security policies.
- Unauthorised actions are denied.
- Sensitive operations require appropriate approval.
- External content cannot grant itself permissions.
- Emergency cancellation works.
- Security regression tests pass.

---

# 8. PHASE 2 — ERIS BRAIN

**Release target: v1.3 — Awakening**

Build a persistent, private and model-independent personal memory system.

## Implementation tasks

1. Structured SQLite memory database.
2. Safe migration of existing memories.
3. Short-term conversational memory.
4. Long-term personal memory.
5. Semantic memory.
6. Episodic memory.
7. Procedural memory.
8. Project-specific memory.
9. Preference memory.
10. Temporal memory.
11. Personal knowledge graph.
12. Memory relationships.
13. Memory confidence.
14. Memory provenance.
15. Contradiction detection.
16. Memory consolidation.
17. Duplicate detection.
18. Memory relevance ranking.
19. Memory decay.
20. Keyword search.
21. Semantic search.
22. Hybrid retrieval.
23. Selective context injection.
24. Local embeddings.
25. Sensitive memory classification.
26. Private memories.
27. Encrypted memory storage.
28. Memory editing and deletion.
29. Memory import and export.
30. Interactive brain visualisation.
31. Portable AI identity.
32. Personal evolution dashboard.

## Memory metadata

Every memory should support:

- Unique identifier.
- Content.
- Memory category.
- Creation timestamp.
- Modification timestamp.
- Source.
- Confidence.
- Sensitivity.
- Project association.
- Relationships.
- Last retrieval timestamp.
- Relevance.
- Retention policy.
- External sharing permissions.

## Recommended architecture

Use SQLite as the primary storage layer.

Use FTS5 for keyword retrieval.

Evaluate sqlite-vec for vector retrieval.

Represent knowledge graph relationships through relational tables initially.

Use compact, optional local embedding models.

Avoid loading the entire memory database into an AI context window.

## Open-source references

- GRDB.swift: https://github.com/groue/GRDB.swift
- SQLite-vec: https://github.com/asg017/sqlite-vec
- Mem0: https://github.com/mem0ai/mem0
- Graphiti: https://github.com/getzep/graphiti
- Cognee: https://github.com/topoteretes/cognee
- USearch: https://github.com/unum-cloud/usearch
- SQLCipher: https://github.com/sqlcipher/sqlcipher

Potentially integrate GRDB and sqlite-vec.

Study Mem0, Graphiti and Cognee rather than importing their entire infrastructure.

## Completion criteria

- Memories persist across restarts.
- Memories persist across provider changes.
- Retrieval is relevant and efficient.
- Users can inspect, correct and delete memories.
- Private memories remain protected.
- Existing memory data is preserved.

---

# 9. PHASE 3 — ERIS NEXUS

**Release target: v1.4 — Nexus**

Create a unified model orchestration system.

## Implementation tasks

1. Unified AI provider interface.
2. Provider capability discovery.
3. Claude Code adapter.
4. Codex adapter.
5. Ollama adapter.
6. Compatible API provider adapters.
7. Provider-independent conversational state.
8. Model-independent identity.
9. Intelligent model routing.
10. Automatic provider fallback.
11. Privacy-aware routing.
12. Local-first processing.
13. Token budgeting.
14. Context compression.
15. Selective memory injection.
16. Streaming responses.
17. Provider availability monitoring.
18. Authentication diagnostics.
19. Usage monitoring.
20. Cost estimation where applicable.
21. Custom model endpoints.
22. Model benchmarking.
23. Specialised agent roles.
24. Optional multi-model collaboration.
25. Resource-aware model selection.

## Routing logic

Simple commands should use native functions.

Private tasks should use approved local processing where possible.

Complex reasoning should use an appropriate authorised AI provider.

Coding tasks may use specialised coding agents.

File retrieval should use local search rather than unnecessary LLM requests.

Never send protected information to another provider simply because the preferred provider is unavailable.

Preserve existing subscription-based integrations where supported and compliant with provider terms.

## Open-source references

- LiteLLM: https://github.com/BerriAI/litellm
- MLX Swift LM: https://github.com/ml-explore/mlx-swift-lm
- Ollama: https://github.com/ollama/ollama
- MCP Swift SDK: https://github.com/modelcontextprotocol/swift-sdk

Study LiteLLM's provider abstraction and routing patterns.

Do not introduce a permanent proxy server unless necessary.

## Completion criteria

- Providers can be changed without losing Eris's identity.
- Provider failures are handled gracefully.
- Security remains consistent.
- Local commands avoid unnecessary AI requests.
- Context usage is controlled.

---

# 10. PHASE 4 — ERIS FORGE

**Release target: v1.5 — Forge**

Enable Eris to learn reusable capabilities from its owner.

## Implementation tasks

1. Natural-language skill creation.
2. Structured workflow compiler.
3. Skill library.
4. Skill editor.
5. Skill versioning.
6. Skill import and export.
7. Skill testing.
8. Skill permissions.
9. Skill sandboxing.
10. Workflow variables.
11. Conditional execution.
12. Bounded loops.
13. Skill chaining.
14. Workflow recording.
15. Automation recommendations.
16. Persistent task queue.
17. Task decomposition.
18. Task dependencies.
19. Task prioritisation.
20. Background task execution.
21. Limited parallel execution.
22. Scheduled tasks.
23. Event-triggered tasks.
24. Task checkpoints.
25. Controlled retries.
26. Task recovery.
27. Task verification.
28. Task reporting.
29. Resource limits.
30. Approval checkpoints.

## Workflow format

Define a structured JSON workflow schema supporting:

- Skill identifier.
- Name and description.
- Trigger.
- Input variables.
- Ordered steps.
- Required permissions.
- Conditions.
- Dependencies.
- Timeouts.
- Retry policies.
- Approval checkpoints.
- Error handling.
- Rollback instructions where supported.

Learned workflows must not be allowed to modify their own security permissions.

Treat imported skills as untrusted until inspected and approved.

## Open-source references

- Agent Skills: https://github.com/agentskills/agentskills
- Anthropic Skills: https://github.com/anthropics/skills
- Prefect: https://github.com/PrefectHQ/prefect
- Robocorp: https://github.com/robocorp/robocorp
- Hammerspoon: https://github.com/Hammerspoon/hammerspoon
- ScreenHand: https://github.com/manushi4/screenhand

Study workflow execution patterns.

Adopt relevant skill standards where compatible.

Build a lightweight native workflow executor rather than importing a heavyweight orchestration platform.

## Completion criteria

A user can teach Eris a new workflow conversationally, inspect its steps, approve its permissions, save it and execute it reliably in future sessions.

---

# 11. PHASE 5 — ERIS CHRONOS

**Release target: v1.6 — Chronos**

Give Eris awareness of previous working environments and project progression.

## Implementation tasks

1. Workspace snapshots.
2. Workspace restoration.
3. Open application restoration.
4. Window position restoration where supported.
5. Project directory restoration.
6. Project timelines.
7. Decision history.
8. Conversation bookmarks.
9. Authorised activity history.
10. File version awareness.
11. Git history integration.
12. Daily summaries.
13. Weekly progress reports.
14. Deadline awareness.
15. Session restoration.
16. Task history.
17. Transaction history.
18. Supported undo operations.
19. Snapshot retention policies.
20. Storage consumption limits.

Use event-based snapshots rather than continuous screen recording by default.

Never imply that previous file versions can be restored unless a valid backup or version history exists.

## Open-source references

- Hammerspoon: https://github.com/Hammerspoon/hammerspoon
- Yabai: https://github.com/asmvik/yabai
- Screenpipe: https://github.com/screenpipe/screenpipe

Screenpipe is a source-available architectural reference. Review its current licence before considering any code reuse.

## Completion criteria

Eris can restore supported workspace state, explain previous project progress and resume unfinished authorised tasks.

---

# 12. PHASE 6 — ERIS VISION

**Release target: v1.7 — Vision**

Enable Eris to understand and interact with computer interfaces.

## Implementation tasks

1. On-demand screenshot understanding.
2. Active window awareness.
3. Active application awareness.
4. Accessibility tree integration.
5. Native UI element detection.
6. Authorised application navigation.
7. Visual computer control.
8. OCR processing.
9. Screenshot annotation.
10. Selected text intelligence.
11. Approved clipboard intelligence.
12. Local file indexing.
13. Semantic document search.
14. PDF understanding.
15. Spreadsheet understanding.
16. Document generation.
17. Document comparison.
18. Visual error detection.
19. Application-specific privacy exclusions.
20. Sensitive screen filtering.
21. Local visual processing.
22. Context expiration.

Prioritise native accessibility APIs over screenshot-based interaction.

Use vision models only when structured interface information is insufficient.

## Open-source references

- ScreenHand: https://github.com/manushi4/screenhand
- Hammerspoon: https://github.com/Hammerspoon/hammerspoon
- Terminator: https://github.com/mediar-ai/terminator
- MLX Swift LM: https://github.com/ml-explore/mlx-swift-lm

Prefer native Apple Vision, Accessibility and ScreenCaptureKit APIs where appropriate and supported.

## Completion criteria

Eris can understand approved screen content and reliably perform authorised UI interactions without continuous resource-intensive monitoring.

---

# 13. PHASE 7 — ERIS CONNECT

**Release target: v1.8 — Connect**

Build a secure extension and integration ecosystem.

## Implementation tasks

1. Native MCP client.
2. MCP connection manager.
3. MCP tool discovery.
4. Per-tool permission controls.
5. Plugin architecture.
6. Plugin permission manifests.
7. Plugin isolation.
8. Plugin versioning.
9. Compatibility checks.
10. Plugin installation interface.
11. Developer SDK.
12. Extension documentation.
13. Skill registry.
14. Reviewed community extensions.

## Integration candidates

- Gmail.
- Outlook.
- Google Calendar.
- Apple Calendar.
- Google Drive.
- OneDrive.
- Dropbox.
- Notion.
- Obsidian.
- Apple Notes.
- GitHub.
- GitLab.
- VS Code.
- Slack.
- Microsoft Teams.
- Todoist.
- Jira.
- Linear.
- Excel.
- Spotify.
- Home Assistant.
- Apple Shortcuts.
- Finder.
- Native system controls.

Use established APIs and MCP servers where available.

Do not manually implement every integration if a reliable existing connector is available.

## Open-source references

- MCP Swift SDK: https://github.com/modelcontextprotocol/swift-sdk
- MCP Servers: https://github.com/modelcontextprotocol/servers
- Agent Skills: https://github.com/agentskills/agentskills

## Completion criteria

External capabilities can be discovered, installed, permission-controlled and used without changing Eris's core architecture.

---

# 14. PHASE 8 — ERIS VOICE AND PRESENCE

**Release target: v1.9 — Presence**

Improve natural voice interaction and contextual assistance.

## Implementation tasks

1. Efficient wake-word detection.
2. Custom wake words.
3. Voice activity detection.
4. Noise suppression.
5. Echo cancellation.
6. Streaming speech recognition.
7. Streaming speech synthesis.
8. Barge-in support.
9. Continuous conversation.
10. Push-to-talk.
11. Configurable voices.
12. Voice speed controls.
13. Expressive speech.
14. Multilingual recognition.
15. Automatic language detection.
16. Pronunciation dictionary.
17. Microphone selection.
18. Audio device recovery.
19. Offline voice processing.
20. Listening indicators.
21. Personality profiles.
22. Conversation branching.
23. Natural follow-up interactions.
24. Proactive assistance.
25. Morning briefings.
26. Meeting preparation.
27. Deadline reminders.
28. Routine recognition.
29. Focus awareness.
30. Quiet hours.
31. Configurable proactivity.

Preserve the existing voice system until alternatives demonstrate measurable improvements.

## Open-source references

- FluidAudio: https://github.com/FluidInference/FluidAudio
- Argmax Swift: https://github.com/argmaxinc/argmax-oss-swift
- Whisper.cpp: https://github.com/ggml-org/whisper.cpp
- OpenWakeWord: https://github.com/dscripka/openWakeWord
- LiveKit WakeWord: https://github.com/livekit/livekit-wakeword
- Silero VAD: https://github.com/snakers4/silero-vad
- Pipecat: https://github.com/pipecat-ai/pipecat
- Sherpa-ONNX: https://github.com/k2-fsa/sherpa-onnx

Prioritise native Swift-compatible implementations.

Benchmark FluidAudio against the existing speech pipeline.

Retain Kokoro if it provides the best balance of voice quality, latency and resource consumption.

## Completion criteria

Voice interaction is responsive, interruptible and reliable without unnecessarily increasing idle resource usage.

---

# 15. PHASE 9 — ERIS INTERFACE

Develop a premium native application interface.

## Implementation tasks

1. Unified command centre.
2. Compact conversation overlay.
3. Floating voice orb.
4. Audio waveform.
5. Global command palette.
6. Brain dashboard.
7. Interactive knowledge graph.
8. Skills dashboard.
9. Task management dashboard.
10. Security dashboard.
11. Provider dashboard.
12. Resource monitoring dashboard.
13. Conversation history.
14. Action previews.
15. Permission management interface.
16. Memory management interface.
17. Project management interface.
18. Dark and light themes.
19. Configurable appearance.
20. Mini mode.
21. Native notifications.
22. Global keyboard shortcuts.
23. Keyboard-only navigation.
24. Accessibility support.
25. Reduced-motion mode.
26. Setup wizard.
27. Hardware detection.
28. Provider authentication guidance.
29. Microphone testing.
30. Interactive tutorials.
31. Troubleshooting assistant.

## Design principles

- Native appearance.
- Minimal visual clutter.
- Fast interaction.
- Clear application state.
- Subtle animations.
- Transparent AI operations.
- Accessible controls.
- Consistent typography.
- Minimal resource consumption.

Do not replace the native Swift interface with Electron without a compelling, measured reason.

## Open-source references

- KeyboardShortcuts: https://github.com/sindresorhus/KeyboardShortcuts
- LaunchAtLogin: https://github.com/sindresorhus/LaunchAtLogin-Modern
- Ice: https://github.com/jordanbaird/Ice
- Swift Composable Architecture: https://github.com/pointfreeco/swift-composable-architecture

## Completion criteria

A non-technical user can install, configure, understand and operate Eris without needing extensive technical knowledge.

---

# 16. PHASE 10 — ERIS EVOLUTION

**Release target: v2.0 — Evolution**

Develop Eris into a mature personal intelligence platform.

## Implementation tasks

1. Portable AI identity.
2. Encrypted identity backups.
3. Cross-device continuity.
4. Secure device authentication.
5. Encrypted device synchronisation.
6. Mobile companion application.
7. Remote task monitoring.
8. Personal agent teams.
9. Specialised research agents.
10. Specialised coding agents.
11. Specialised finance agents.
12. Specialised productivity agents.
13. Advanced offline intelligence.
14. Adaptive personalisation.
15. User feedback learning.
16. Predictive assistance.
17. Windows feature parity.
18. Linux feasibility assessment.
19. Native application installers.
20. Signed and notarised macOS distribution.
21. Signed Windows distribution.
22. Homebrew distribution.
23. WinGet distribution.
24. Secure automatic updates.
25. Dedicated uninstaller.
26. Developer documentation.
27. Public performance benchmarks.
28. Official website.
29. Community beta programme.
30. Reviewed extension marketplace.

## Open-source references

- Syncthing: https://github.com/syncthing/syncthing
- Tailscale: https://github.com/tailscale/tailscale
- MLX Swift LM: https://github.com/ml-explore/mlx-swift-lm
- OpenClaw: https://github.com/openclaw/openclaw
- Sparkle: https://github.com/sparkle-project/Sparkle

Cross-device functionality must use explicit authorisation and secure device pairing.

Do not expose unrestricted desktop execution to the internet.

---

# 17. RECOMMENDED TECHNOLOGY STACK

| Component | Technology |
|---|---|
| macOS interface | Existing Swift / SwiftUI |
| Windows implementation | Existing architecture |
| Local database | SQLite |
| Swift database access | GRDB.swift candidate |
| Keyword search | FTS5 |
| Semantic search | sqlite-vec candidate |
| Knowledge graph | SQLite relational graph |
| Local embeddings | Compact on-device model |
| Speech recognition | Native Speech / FluidAudio / Whisper |
| Speech synthesis | Existing Kokoro implementation |
| Local LLM inference | Ollama / optional MLX |
| Workflows | Structured JSON |
| External integrations | MCP |
| Credentials | Native OS secure storage |
| Updates | Sparkle candidate |
| Testing | XCTest / Swift Testing / pytest |
| CI/CD | GitHub Actions |
| Logging | Structured local logs |
| Configuration validation | Typed schemas |
| Version control | Git |

Treat these as technology candidates rather than mandatory dependencies.

Preserve better existing implementations wherever appropriate.

---

# 18. OPEN-SOURCE INTEGRATION STRATEGY

Prioritise investigation of the following repositories.

## Potential direct integrations

1. GRDB.swift — native database management.
2. SQLite-vec — lightweight semantic retrieval.
3. MCP Swift SDK — external tools.
4. FluidAudio — native audio processing.
5. Sparkle — software updates.
6. KeyboardShortcuts — global shortcuts.
7. LaunchAtLogin — startup configuration.
8. SQLCipher — encrypted database storage.

## Architectural references

9. Mem0 — intelligent memory.
10. Graphiti — temporal knowledge graphs.
11. Cognee — knowledge extraction.
12. LiteLLM — model orchestration.
13. Agent Skills — reusable agent capabilities.
14. Prefect — workflow management.
15. Hammerspoon — operating-system automation.
16. ScreenHand — structured computer interaction.
17. Agent Safehouse — agent isolation.
18. Strands Box — sandboxed execution.
19. Screenpipe — contextual history.
20. OpenClaw — personal assistant infrastructure.

## Integration rules

Before incorporating any external project:

1. Verify repository availability.
2. Inspect the actual implementation.
3. Verify the current licence.
4. Verify compatibility with Eris's licence.
5. Review dependencies.
6. Review maintenance activity.
7. Review known vulnerabilities.
8. Evaluate operating-system compatibility.
9. Benchmark resource consumption.
10. Build an isolated prototype.
11. Compare against existing functionality.
12. Preserve attribution and licence notices.
13. Pin approved dependency versions.
14. Document the integration decision.
15. Reject unnecessary runtime dependencies.

Do not blindly clone and combine entire repositories.

Eris must retain ownership of its architecture.

---

# 19. TESTING REQUIREMENTS

Implement automated tests covering:

- Unit functionality.
- Integration functionality.
- End-to-end workflows.
- Security boundaries.
- Permission bypass attempts.
- Prompt injection handling.
- Provider failures.
- Authentication failures.
- Memory retrieval.
- Memory deletion.
- Database migrations.
- Skill execution.
- Workflow cancellation.
- Concurrent tasks.
- Crash recovery.
- Offline operation.
- Voice recognition.
- Wake-word accuracy.
- Installation.
- Updates.
- Rollback.
- Uninstallation.
- CPU consumption.
- RAM consumption.
- Startup performance.
- Cross-platform compatibility.
- Accessibility.

Never claim tests passed unless they were actually executed successfully.

Clearly document tests that cannot be performed in the available environment.

---

# 20. REPOSITORY DOCUMENTATION

Create or maintain the following files where appropriate:

- README.md
- ROADMAP.md
- ARCHITECTURE.md
- SECURITY.md
- CONTRIBUTING.md
- CHANGELOG.md
- DEVELOPMENT.md
- PERFORMANCE.md
- PRIVACY.md
- THIRD_PARTY_LICENSES.md
- TESTING.md
- DEVELOPMENT_STATUS.md
- AGENTS.md

Use existing project conventions where present.

Development documentation should include:

- Current architecture.
- Completed features.
- Upcoming phases.
- Known limitations.
- Security assumptions.
- Dependency decisions.
- Performance benchmarks.
- Testing instructions.
- Release procedures.

Keep development status updated after every completed milestone.

---

# 21. DEVELOPMENT EXECUTION PROTOCOL

Do not implement the entire roadmap in one operation.

Work incrementally through the phases.

For every development milestone:

1. Inspect relevant existing files.
2. Identify existing functionality.
3. Identify dependencies.
4. Propose the smallest suitable implementation.
5. Identify security implications.
6. Identify performance implications.
7. Preserve existing user data.
8. Implement the required changes.
9. Add or update tests.
10. Run available tests.
11. Measure relevant performance.
12. Review the resulting changes.
13. Update documentation.
14. Record remaining limitations.
15. Prepare a concise milestone report.

Use small, reviewable commits where authorised.

Do not automatically push changes, publish releases, remove user data or overwrite unrelated local modifications.

Do not bypass existing safeguards to make tests pass.

Do not fabricate successful implementation or benchmark results.

---

# 22. INITIAL TASK — BEGIN DEVELOPMENT NOW

Start with Phase 0.

Perform a comprehensive audit of the current Eris repository.

Determine:

- Current architecture.
- Existing modules.
- Existing features.
- Missing features.
- Partially implemented features.
- Security weaknesses.
- Dependency risks.
- Performance bottlenecks.
- Code duplication.
- Platform differences.
- Testing coverage.
- Installation reliability.
- Data migration requirements.
- Existing technical debt.

Compare the current implementation against every phase in this specification.

Create a development status matrix containing:

- Feature.
- Current implementation status.
- Relevant existing files.
- Required changes.
- Priority.
- Dependencies.
- Estimated implementation complexity.
- Security implications.
- Performance implications.
- Acceptance criteria.

Classify features as:

- Implemented.
- Partially implemented.
- Missing.
- Requires refactoring.
- Requires verification.
- Deferred.

Create or update the project's master roadmap and architecture documentation.

Establish measurable baseline performance where the environment permits.

Then begin the first small, testable Phase 0 implementation milestone.

Continue within the agreed phase, without attempting unrelated future features.

If a significant architectural decision is necessary, document the alternatives and select the simplest secure solution that preserves existing functionality.

---

# 23. REQUIRED MILESTONE REPORT

After completing each milestone, provide:

**Milestone:**  
**Phase:**  
**Objective:**  
**Existing functionality inspected:**  
**Files changed:**  
**Features implemented:**  
**Security changes:**  
**Performance impact:**  
**Dependencies introduced:**  
**Tests executed:**  
**Test results:**  
**Known limitations:**  
**Remaining work:**  
**Recommended next milestone:**

Keep reports factual, concise and supported by actual implementation results.

---

# FINAL OBJECTIVE

Build Eris into a personal intelligence system with five defining capabilities.

**ERIS REMEMBERS:** Persistent, private personal knowledge.

**ERIS LEARNS:** User-defined, reusable skills.

**ERIS ADAPTS:** Intelligent, provider-independent reasoning.

**ERIS ACTS:** Secure, reliable computer automation.

**ERIS BELONGS TO YOU:** User-controlled identity, memory and permissions.

Every architectural decision must support these principles.

Eris should become powerful when needed and nearly invisible when idle.

**Begin with the repository audit and Phase 0 implementation.**
