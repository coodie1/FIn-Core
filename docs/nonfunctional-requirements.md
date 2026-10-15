# Non-Functional Requirements

## NFR-100: Performance

| ID | Requirement | Target |
|----|------------|--------|
| NFR-101 | Initial page load time (cold) | < 3 seconds on 4G connection |
| NFR-102 | Screen-to-screen navigation | < 300ms |
| NFR-103 | NLP parsing response time | < 500ms |
| NFR-104 | Financial calculation response | < 100ms |
| NFR-105 | Local database read operations | < 50ms |
| NFR-106 | Local database write operations | < 200ms |
| NFR-107 | UI frame rate | 60fps for animations |
| NFR-108 | Bundle size (compressed) | < 5MB for initial load |

## NFR-200: Responsiveness & Compatibility

| ID | Requirement | Target |
|----|------------|--------|
| NFR-201 | Minimum supported viewport width | 360px (mobile) |
| NFR-202 | Maximum tested viewport width | 1920px (desktop) |
| NFR-203 | Primary browser | Chrome 100+ |
| NFR-204 | Secondary browser | Edge 100+ |
| NFR-205 | Best-effort browsers | Firefox 100+, Safari 16+ |
| NFR-206 | Touch-friendly tap targets | Minimum 44x44px |
| NFR-207 | Responsive breakpoints | Mobile: <768px, Tablet: 768-1024px, Desktop: >1024px |
| NFR-208 | Orientation support | Portrait and landscape |

## NFR-300: Usability

| ID | Requirement | Target |
|----|------------|--------|
| NFR-301 | Time to record a common transaction (NLP) | < 30 seconds |
| NFR-302 | Maximum clarification questions per transaction | 3 on average |
| NFR-303 | Error messages | Non-technical, actionable language |
| NFR-304 | Empty states | Meaningful guidance, not blank screens |
| NFR-305 | Loading states | Skeleton screens or progress indicators |
| NFR-306 | Confirmation before destructive actions | Always for financial changes |
| NFR-307 | Undo/correction capability | Available for recent financial changes |

## NFR-400: Accessibility

| ID | Requirement | Target |
|----|------------|--------|
| NFR-401 | Color contrast ratio (text) | WCAG AA (4.5:1 normal, 3:1 large) |
| NFR-402 | Focus indicators | Visible on all interactive elements |
| NFR-403 | Semantic HTML/widget structure | Proper heading hierarchy, landmark regions |
| NFR-404 | Screen reader labels | All interactive elements labeled |
| NFR-405 | Keyboard navigation (web) | All primary flows accessible via keyboard |
| NFR-406 | Font scaling | Respects system font size preferences |
| NFR-407 | Color-blind safe | Financial status not conveyed by color alone |

## NFR-500: Data Integrity

| ID | Requirement | Target |
|----|------------|--------|
| NFR-501 | Monetary arithmetic | Integer-based (paisa), no floating-point |
| NFR-502 | Calculation consistency | Deterministic — same inputs always produce same outputs |
| NFR-503 | Settlement reconciliation | All settlements must balance to zero net |
| NFR-504 | Data persistence | Survives browser refresh and tab close |
| NFR-505 | Draft isolation | Unconfirmed drafts never appear as confirmed records |
| NFR-506 | Concurrent modification | Last-write-wins for local storage (acceptable for single-user MVP) |
| NFR-507 | Data validation | All financial inputs validated before storage |

## NFR-600: Security

| ID | Requirement | Target |
|----|------------|--------|
| NFR-601 | Local data isolation | Browser same-origin policy (default) |
| NFR-602 | No credential storage | No banking passwords, no payment tokens |
| NFR-603 | Input sanitization | All user inputs sanitized before rendering |
| NFR-604 | XSS prevention | Flutter web's built-in protection |
| NFR-605 | API key handling | Not hardcoded in frontend; env vars for future APIs |
| NFR-606 | Sensitive data in logs | No financial amounts or personal details in console |

## NFR-700: Reliability

| ID | Requirement | Target |
|----|------------|--------|
| NFR-701 | Graceful degradation | App remains functional if NLP fails |
| NFR-702 | Error recovery | User can retry failed operations |
| NFR-703 | State preservation | Navigation doesn't lose in-progress work |
| NFR-704 | Offline capability | Core features work without network (local data) |

## NFR-800: Maintainability

| ID | Requirement | Target |
|----|------------|--------|
| NFR-801 | Code organization | Modular architecture with clear boundaries |
| NFR-802 | Test coverage (calculations) | > 90% for financial calculation functions |
| NFR-803 | Test coverage (NLP) | > 80% for common input patterns |
| NFR-804 | Documentation | Setup, architecture, and API documented |
| NFR-805 | Dependency management | Minimal, audited dependencies |
| NFR-806 | Code style | Consistent formatting (dart format) |
