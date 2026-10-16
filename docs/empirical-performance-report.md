# Empirical Performance & Web Release Audit

**Run date:** 2026-10-16  
**Source revision:** `bcb7edb` (`Add NLP benchmark and LLM gateway`)  
**Environment:** Windows 11 Pro 64-bit (x86_64), 13th Gen Intel Core i7-13700HX, Flutter 3.47.4 stable, Dart 3.13.3.

## Benchmark Method and Results

The automated measurements run in the Flutter test VM on this workstation. Data
generation is outside timed sections. Balance and parser measurements include a
warm-up. The 1,000-entity serialization result reports the fastest of three
post-warm-up round trips to reduce one-off JIT and garbage-collection noise.
These results are local microbenchmarks, not browser frame or end-user latency
measurements.

| Benchmark | Target | Actual | Result |
|---|---:|---:|---|
| Recalculate contact balances and category totals across 5,000 transactions | < 10 ms | 4,367 µs (4.367 ms) | Pass |
| Parse 100 finance phrases, average per phrase | < 25 ms | 135 µs (0.135 ms) | Pass |
| Allocate a 50-participant weighted split | < 5 ms | 2,716 µs (2.716 ms) | Pass |
| JSON encode/decode and reconstruct 1,000 `LedgerTransaction` entities | < 30 ms | 20 ms (best of 3) | Pass |

The measurements are recorded from the passing run of
`test/benchmark/performance_benchmark_test.dart`. Timings vary by machine load;
in particular, split allocation has limited headroom against its 5 ms target.

## Release Build and Asset Audit

`flutter.bat build web --release` completed successfully for `bcb7edb` in
168.8 seconds (`Built build\web`). The app entrypoint is JavaScript
(`main.dart.js`); the output also contains CanvasKit and Skwasm WASM renderer
assets. Flutter emitted a successful WASM dry-run advisory and a Cupertino font
manifest warning (the app references no `CupertinoIcons` in `lib/`); it
tree-shook Material Icons to 13,224 bytes.

| Current `build/web` item | Bytes | Notes |
|---|---:|---|
| `main.dart.js` | 2,931,894 | Current release JS bundle |
| Flutter JS/bootstrap and HTML shell | 25,693 | `flutter.js`, `flutter_bootstrap.js`, `index.html` combined |
| Material Icons font | 13,224 | Only local font file found |
| CanvasKit/renderer directory | 37,851,412 | Includes multiple renderer variants and `.symbols` files |
| Notices, shaders, manifests, service worker, metadata | 1,344,677 | All remaining files |
| **Total `build/web` directory** | **42,166,900 (40.21 MiB)** | 32 files |

The build directory carries several renderer alternatives, not all fetched on a
single browser startup. The prominent WASM files are:

| Renderer asset | Bytes |
|---|---:|
| `canvaskit/canvaskit.wasm` | 7,284,602 |
| `canvaskit/chromium/canvaskit.wasm` | 5,428,806 |
| `canvaskit/skwasm_heavy.wasm` | 5,216,217 |
| `canvaskit/webparagraph/canvaskit.wasm` | 3,729,129 |
| `canvaskit/skwasm.wasm` | 3,593,715 |
| `canvaskit/wimp.wasm` | 3,581,677 |
| `assets/fonts/MaterialIcons-Regular.otf` | 13,224 |
| `index.html` | 463 |

The app uses `GoogleFonts.interTextTheme()`. Inter is not present as a local
asset, so first use may fetch font data from Google Fonts at runtime; its transfer
is not included in the inventory or projection below.

For the Chromium startup path (JS bundle, Flutter bootstrap/runtime, shell,
Chromium CanvasKit JS/WASM, and Material Icons), the files total **8,485,843
bytes raw / 3,026,171 bytes gzip**. At the constraints document's 1.6 Mbps
download rate, the compressed payload alone projects to about **15.1 seconds**,
before latency, request overhead, font fetching, or execution. This assumes
gzip transfer and is a size-based projection, not an observed Chrome DevTools
load. It exceeds the documented <3-second target. Inter is fetched from Google
Fonts at runtime and is not included in these figures.

### Static bundle scan

A simple pattern scan of the current release `main.dart.js` found no strings
matching common OpenAI (`sk-...`), Google (`AIza...`), or GitHub (`ghp_...`) key formats,
and no `DartDevelopmentService`, `dartdevc`, `--enable-asserts`, or `debugPrint(`
markers. This scan is a heuristic, not a proof against obfuscated or differently
formatted secrets, and covered the main JS bundle only. No client-side private
LLM credential is configured in the source. The app's HTTP gateway is an
abstraction for a server-side proxy.

## Browser Compatibility Assessment

The product compatibility targets documented in `docs/technical-constraints.md`
are Chrome 110+ and Edge 110+ on desktop (Tier 1), Firefox 115+ ESR and Safari
16+ (Tier 2), plus the listed mobile Chrome/Safari targets. No browser matrix or
manual browser session was run in this phase; these are support targets, not
new empirical pass claims. Current verification is Flutter unit tests and a
successful release build; browsers were not launched for this phase.

The web target is subject to browser CORS for remote proxy calls and per-origin
IndexedDB quotas/eviction for Hive data. Cross-origin-isolated response headers
are needed for multithreaded Skwasm; without them, the renderer falls back to a
single-threaded mode. Web Fonts may need network access. A target browser run
should verify storage, font loading, rendering, and the HTTP proxy's CORS policy.

## Phase 7 Gate

The four requested local computation benchmarks and current-revision release
build/asset scan are complete. The initial-load projection misses the 3-second
target; a Chrome DevTools throttled load and cross-browser execution have not
been run. Treat those as follow-up optimization and compatibility checks, not as
verified passes.
