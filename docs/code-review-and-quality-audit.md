# Code Review and Quality Audit

**Review scope:** Flutter Web prototype source under `lib/`, tests, persistence/import boundaries, and release documentation. **Review date:** 2026-10-16.

## Summary

The prototype has a sound financial core and separates domain, repository, browser-adapter, and presentation concerns. The review found no client API credential, raw HTML rendering path, floating-point ledger arithmetic, or business-domain dependency on browser/UI APIs. The primary release limitation is data protection: Hive/IndexedDB and downloaded JSON backups are local and unencrypted. This is a single-user prototype, not a secure multi-user financial service.

## Financial integrity and invariants

| Check | Finding |
|---|---|
| Currency representation | `Money` stores signed integer paisa; `fromPaisa` and arithmetic operators enforce the inclusive ±99,999,999,999 paisa range. JSON requires integer `amountInPaisa`, PKR, and schema version 1. |
| Floating point | No floating-point currency arithmetic was found. `/` in `formattedCompact` converts paisa to a display-only abbreviated label; balance, transaction, and split values remain integer paisa. NLP confidence and layout dimensions are non-currency doubles. |
| Split conservation | `Money.allocate` uses integer quotient/remainder allocation with stable input-order tie-breaking. Its output shares sum to the original signed amount, with no remainder loss. Tests exercise equal/unequal allocations and edge cases. |
| Bounds | Money construction and operations route through range checks. Entity transactions, shared expenses, and settlements use the bounded `Money` value. |

## Security and privacy

| Check | Finding |
|---|---|
| Client secrets | No private API credentials or key literals were found in client sources. The LLM abstraction targets a proxy and the default mock makes no network request. A configured endpoint is not itself a secret. |
| Rendering | User-provided names and descriptions are rendered through Flutter `Text`/form widgets. No raw HTML insertion (`innerHtml`) or HTML view rendering path was found. Keep user text in Flutter's escaped text widgets if adding integrations. |
| Backup validation | Import checks schema version, parses typed entities and bounded Money values, and validates transaction/shared-expense/settlement person and workspace references within the payload before persistence writes. Invalid payload parsing therefore does not partially write records. Merge is by UUID (same IDs overwrite). Restore (`merge: false`) clears existing records before sequential writes, so a storage failure during restore can leave partial restored data; storage writes are not transactional. |
| Backup privacy | Exported JSON is unencrypted and includes personal/contact and financial data. Handle it like a sensitive financial document. The sidebar says browser records are local and unsynced; IndexedDB is not encrypted by this application and can be evicted by the browser. |
| Import edge | The import boundary does not impose a file-size ceiling, reject unknown top-level fields, or enforce cross-record uniqueness beyond repository key behavior. Use trusted backups for this prototype; production import should add bounded input, strict schema/key validation, duplicate-ID checks, and transactional staging. |

## Architecture and code quality

| Check | Finding |
|---|---|
| Layer boundaries | Domain (`core/domain`) depends on Dart/domain packages, not `dart:html`, `dart:js_interop`, or Flutter widgets. Browser file operations are isolated in conditional `data/services/backup_io_web.dart`; UI imports repository contracts and domain values. |
| Repository pattern | Hive implementations sit behind `I*Repository` contracts. Presentation workflows consume abstractions via Provider; domain logic does not access Hive directly. |
| Identifiers | New entity IDs use UUIDv4. Imported IDs are preserved to support backup round trips; entity constructors currently do not independently validate that externally supplied IDs are UUID-shaped. Referential integrity is checked for imported references. |
| Dependency boundary | No API key is bundled as a required setting; an optional remote LLM endpoint must be a public proxy URL and must enforce server-side authentication, rate limiting, privacy, and schema validation. |

## Review outcome and follow-ups

No source-code defect requiring a financial-core change was identified. The technical constraints were corrected to describe the actual unencrypted JSON prototype export instead of promising encryption. Before cloud or production multi-user use, prioritize encrypted backup design, atomic import/restore, payload-size and strict-schema validation, stable account authentication/authorization, and audited server-side tenancy. These are documented scope limitations rather than claims of current capability.
