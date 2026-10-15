# Risks and Dependencies

## Risk Register

### High Severity

| ID | Risk | Probability | Impact | Mitigation | Owner |
|----|------|------------|--------|------------|-------|
| R1 | **Scope creep** — Feature requests expand beyond MVP capacity | High | High | Strict MVP scope document; backlog for deferred features; Phase 1 boundary enforcement | Product |
| R2 | **NLP accuracy insufficient** — Rule-based parser fails on edge cases | Medium | High | Comprehensive test dataset; fallback to manual form entry; LLM-ready architecture for future upgrade | Engineering |
| R3 | **Financial calculation errors** — Rounding, splitting, or settlement bugs | Low | Critical | Integer arithmetic (paisa); extensive unit tests; deterministic calculation engine; reconciliation tests | Engineering |

### Medium Severity

| ID | Risk | Probability | Impact | Mitigation | Owner |
|----|------|------------|--------|------------|-------|
| R4 | **Flutter Web performance** — Large app may have slow initial load | Medium | Medium | Code splitting where possible; lazy loading; monitor bundle size; defer non-critical features | Engineering |
| R5 | **Hive storage limitations** — Complex queries not well-supported | Medium | Medium | Repository abstraction pattern; consider SQLite if query complexity grows; data volume limits documented | Engineering |
| R6 | **Browser compatibility** — Edge cases on Safari or Firefox | Low | Medium | Primary target is Chrome; progressive enhancement; test on secondary browsers periodically | QA |
| R7 | **State management complexity** — Financial state across workspaces, conversations, and drafts | Medium | Medium | Riverpod with clear domain separation; state design before implementation; integration tests | Engineering |

### Low Severity

| ID | Risk | Probability | Impact | Mitigation | Owner |
|----|------|------------|--------|------------|-------|
| R8 | **Design inconsistency** — Components diverge from design system over time | Medium | Low | Design system tokens in code; component library with documentation; periodic design review | Design |
| R9 | **Missing accessibility** — App not usable with assistive technology | Medium | Low | Follow accessibility guidelines from Phase 3; test with screen reader; WCAG AA contrast | Design |
| R10 | **Data loss** — Browser clears IndexedDB/LocalStorage | Low | Medium | Document limitation; future: server-side backup; export functionality in backlog | Engineering |

## Dependencies

### External Dependencies

| ID | Dependency | Status | Required For | Alternative |
|----|-----------|--------|-------------|-------------|
| ED1 | Flutter SDK 3.47.4 | ✅ Available | Core framework | None — required |
| ED2 | Chrome browser | ✅ Available | Primary web target | Edge (secondary) |
| ED3 | Google Fonts (Inter) | ⚠️ Network required | Typography | System font fallback |
| ED4 | Hive package | ⚠️ To be added | Local persistence | SharedPreferences (limited) |
| ED5 | go_router package | ⚠️ To be added | Navigation | Navigator 2.0 (more complex) |
| ED6 | Riverpod package | ⚠️ To be added | State management | Provider (less testable) |
| ED7 | intl package | ⚠️ To be added | Date/currency formatting | Manual formatting |
| ED8 | LLM API (Gemini/OpenAI) | ❌ Not configured | Enhanced NLP (future) | Rule-based parser (MVP) |
| ED9 | Java + Spring Boot | ❌ Not available | Server backend (future) | Dart-only architecture (MVP) |
| ED10 | PostgreSQL | ❌ Not available | Relational DB (future) | Hive local storage (MVP) |

### Internal Dependencies (Phase Ordering)

| Phase | Depends On | Notes |
|-------|-----------|-------|
| Phase 2 (Architecture) | Phase 1 (Requirements) | Cannot design without requirements |
| Phase 3 (Design System) | Phase 0 (Reference analysis) | Design reference must be analyzed first |
| Phase 4 (Foundation) | Phase 2 (Architecture), Phase 3 (Design) | Cannot scaffold without architecture and design tokens |
| Milestone 3 (Calc Engine) | Milestone 2 (Data Models) | Calculations operate on models |
| Milestone 5 (NLP) | Milestone 2 (Data Models) | NLP produces model instances |
| Milestone 6 (Clarification) | Milestone 5 (NLP), Milestone 3 (Calc Engine) | Clarification bridges NLP and calculations |
| Milestone 7 (Dashboard) | Milestone 3 (Calc Engine), Milestone 2 (Data) | Dashboard aggregates calculated data |

## Contingency Plans

| Scenario | Contingency |
|----------|------------|
| Rule-based NLP fails on > 30% of test inputs | Prioritize the most common 10 patterns; offer manual form as fallback; document enhancement plan |
| Hive performance degrades with data volume | Migrate to SQLite (drift package); repository pattern makes this a low-risk swap |
| Flutter Web bundle too large | Implement deferred loading; split workspace features; optimize asset loading |
| User requests mobile app builds | Same Flutter codebase; install Android SDK and/or use macOS for iOS |
| User requests server-side persistence | Extract service layer to Spring Boot; add REST API; Flutter app becomes API client |
