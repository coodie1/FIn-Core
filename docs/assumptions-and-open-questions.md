# Assumptions and Open Questions

## Confirmed Decisions

| # | Decision | Rationale |
|---|----------|-----------|
| D1 | Flutter Web as primary platform | Environment supports it; mobile-first as specified |
| D2 | Rule-based NLP first, LLM-ready architecture | No API keys needed; deterministic; testable |
| D3 | Design reference received (ohyes app) | Blue-themed, dark+light modes, premium mobile UI |
| D4 | Dark theme as primary (light also supported) | Matches reference design direction |

## Working Assumptions

These assumptions guide implementation decisions. They will be validated or revised as the project progresses.

### Product Assumptions

| # | Assumption | Risk | Mitigation |
|---|-----------|------|------------|
| A1 | Single-user application initially; multi-user later | Low | Abstract auth/user from business logic |
| A2 | PKR is the only currency for MVP | Low | Use currency abstraction throughout |
| A3 | English is the primary language for NLP | Low | Design NLP pipeline for extensibility |
| A4 | Sample data is sufficient for development evaluation | Low | Clear separation of sample vs. real data |
| A5 | No real bank/wallet integrations in MVP | Low | Build integration interfaces, implement stubs |
| A6 | Local storage (Hive) is acceptable for MVP persistence | Medium | Repository pattern allows database swap |
| A7 | No server-side component in MVP | Medium | Service layer designed for extraction |
| A8 | Push notifications deferred to mobile release | Low | In-app notification system first |

### Technical Assumptions

| # | Assumption | Risk | Mitigation |
|---|-----------|------|------------|
| T1 | Flutter web performance is adequate for this app type | Low | Financial apps are not graphics-intensive |
| T2 | Hive provides sufficient query capabilities | Medium | May need SQLite if complex queries required |
| T3 | Rule-based NLP handles 80%+ of common inputs | Medium | Design for LLM fallback; test coverage |
| T4 | Provider or Riverpod for state management | Low | Standard Flutter state management |
| T5 | Google Fonts (Inter/Outfit) available via Flutter | Low | Fallback to system fonts |
| T6 | No build/deploy pipeline needed for MVP | Low | Manual build and serve |

### Design Assumptions

| # | Assumption | Risk | Mitigation |
|---|-----------|------|------------|
| V1 | Blue-based color system inspired by reference | Low | User approved reference |
| V2 | Dark theme is the primary theme | Low | Both themes will be implemented |
| V3 | Bottom navigation with 5 primary destinations | Low | Standard mobile pattern |
| V4 | AI input is prominent on dashboard (not buried) | Low | Core product differentiator |
| V5 | Circular icon containers for quick actions | Low | Matches reference aesthetic |

## Open Questions

### Product Questions

| # | Question | Impact | Status |
|---|----------|--------|--------|
| Q1 | Should the app support offline-first with sync, or online-only? | High | **Assumed**: Offline-first (local storage) for MVP |
| Q2 | Should financial records be exportable (CSV, PDF)? | Medium | **Deferred**: Post-MVP feature |
| Q3 | Should there be a "demo mode" toggle for sample data? | Low | **Assumed**: Yes, clear demo/sample distinction |
| Q4 | What happens to drafts if the user closes the app mid-flow? | Medium | **Assumed**: Drafts auto-saved locally, expire after 24h |
| Q5 | Should workspaces be creatable by users or pre-defined? | Medium | **Assumed**: Both — templates + custom creation |

### Technical Questions

| # | Question | Impact | Status |
|---|----------|--------|--------|
| Q6 | Which state management: Provider, Riverpod, or Bloc? | Medium | **Assumed**: Riverpod (modern, testable) |
| Q7 | Should we use `go_router` for navigation? | Low | **Assumed**: Yes, standard for Flutter web |
| Q8 | Hive vs. SQLite for local persistence? | Medium | **Assumed**: Hive (simpler), revisit if needed |
| Q9 | Should the NLP parser use a formal grammar or pattern matching? | Medium | **Decision**: Pattern matching + keyword extraction for MVP |
| Q10 | How should monetary values be stored internally? | High | **Decision**: Integer cents (paisa) to avoid floating-point errors |

### Design Questions

| # | Question | Impact | Status |
|---|----------|--------|--------|
| Q11 | Exact primary blue shade to use? | Low | Will be determined in Phase 3 design system |
| Q12 | Should the app support system theme preference? | Low | **Assumed**: Yes, with manual override |
| Q13 | Icon library: Material, Lucide, or custom? | Low | **Assumed**: Material Icons (Flutter default) + selective custom |

## Resolution Log

Questions will be moved to the Confirmed Decisions table as they are resolved.
