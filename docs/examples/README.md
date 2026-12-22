# Examples

## Production configurations

| File | What it is |
|---|---|
| [`production.env`](production.env) | `.env` for a full release build that publishes to object storage |
| [`cluster-issuer-http01.yaml`](cluster-issuer-http01.yaml) | cert-manager ClusterIssuer for Let's Encrypt with HTTP-01 challenges, named by the Ingresses in [`deploy/`](../../deploy/) |
| [`site-overlay/`](site-overlay/) | kustomize overlay adapting the hosting templates in [`deploy/`](../../deploy/) to another site |

## Using the repository from webR

Each section below says what has been run and what is written from webR's
documented interface; parts marked **unverified** have not been run in a
browser.

| | Status |
|---|---|
| Installing a package from the repository in a browser webR session | **verified** against 3.22 — see below |
| The R console on the landing page | [`site/index.html`](../../site/index.html) — **verified in headless Chrome**, see [The landing page and console](#the-landing-page-and-console) |
| Using it from `webr` in Node | not written |
| Pointing Quarto (`quarto-live`) at the repository | **written, render-verified** — see [Quarto](#quarto-quarto-live--render-verified); runtime install not run |
| Which Bioconductor packages work under webR | **unknown** — not tested |

A wasm build can succeed and the package
can still be unusable in a browser — anything relying on threads, sockets,
subprocesses, or a real filesystem may compile and then fail at runtime. Nothing
here tests that.

### Installing from the repository

webR's `installPackages()` takes repository URLs, the same shape as R's
`repos`. A published release is a CRAN-like repository at:

```
https://webr.bioconductor.org/<release>
```

That is the directory *containing* `bin/emscripten/`, not the
`bin/emscripten/contrib/<r-version>/` directory itself. List
`https://repo.r-wasm.org` after it for CRAN dependencies.

The same call against 3.22 with webR `v0.5.9` is verified (see
[Verification status](#verification-status)); the 3.23 form below, with webR
`v0.6.0`, is **unverified**.

```html
<script type="module">
  import { WebR } from 'https://webr.r-wasm.org/v0.6.0/webr.mjs';

  const webR = new WebR();
  await webR.init();

  await webR.installPackages(['BiocGenerics'], {
    repos: ['https://webr.bioconductor.org/3.23', 'https://repo.r-wasm.org']
  });

  const result = await webR.evalR('packageVersion("BiocGenerics")');
  console.log(await result.toString());
</script>
```

**The webR version must match `WEBR_VERSION`.** A webR release fixes the ABI of
every `.wasm` it produces; a browser running one version is not guaranteed to
load packages built by another. See
[operations.md](../operations.md#webr_version-is-not-a-preference).

### The landing page and console

[`site/index.html`](../../site/index.html) is the page for
`https://webr.bioconductor.org/`. It is one self-contained file: it explains
the repositories, lists the releases, and has an R console that loads webR
from `webr.r-wasm.org` only when a visitor presses **Try R in this page**. The
console runs editable R with text and plot output. `help()` and `?topic` print
the help page as text. Before each run it installs
every package named in a `library()`, `require()`, `requireNamespace()` or
`pkg::` call, with `webr::install()` from the chosen release and
`https://repo.r-wasm.org`.

`?release=<release>&pkg=<package>` opens the console on that release, installs
the package and loads it. The **Try** link on each release's package page,
rendered from [`site/release.html`](../../site/release.html), uses it.

#### The webR version for each release

The console loads the webR release that matches the release's R version, from
one table in the page:

```js
const WEBR_FOR_R = { '4.3': 'v0.3.3', '4.4': 'v0.4.4', '4.5': 'v0.5.9', '4.6': 'v0.6.1' };
```

`site/release.html` has the same table for its install snippets. A webR
release fixes the ABI of every package built for it
([operations.md](../operations.md#webr_version-is-not-a-preference)), so an
entry names a webR release that ships that R version, never `latest`. A
release whose R version has no entry is not offered in the console.

The releases themselves are the JSON array on the line
`<script type="application/json" id="releases-data">` in the page's head, one
`{"release": ..., "r": ...}` entry per served release.
[`scripts/publish_pages.sh`](../../scripts/publish_pages.sh) rewrites that line
from the releases named in `deploy/20-webr.yaml` when it publishes the page
([operations.md](../operations.md#updating-the-pages)).

#### Trying it against a local build

The `serve` profile mounts `site/` alongside the repository, so the console can
install from a local build:

```bash
docker compose run --rm build
docker compose --profile serve up serve
```

Open the release page at <http://localhost:8080/> and follow a **Try** link, or
open <http://localhost:8080/site/?release=3.24&repo=http://localhost:8080/>.
The console loads the webR for the release named in `release`, or for the
newest listed release when `release` names one the page does not list, so the
local build has to target that webR's R version: the `.env.example` defaults,
`v0.6.1` and 3.24, build for R 4.6, the R version of the newest listed
release.

The `?repo=` override is honoured **only** when the page is served from
localhost. On a public page it would let a crafted link make a visitor install
packages from an arbitrary origin.

The examples in the console use `S4Vectors` and `GenomicRanges`, so a subset
build needs to include them.

#### Verification status

**Verified in a browser:** the install path. webR `v0.5.9` against
`https://webr.bioconductor.org/3.22` installs `S4Vectors` and evaluates R
returning real output, in roughly seven seconds including the webR download.

**Verified (2026-12-08)** for the console, in headless Chrome 158 with the page
opened from a local file and certificate errors ignored:

- `?release=3.23&pkg=BiocGenerics` started webR `v0.6.1`, installed
  `BiocGenerics` from 3.23 and its dependency `generics` from repo.r-wasm.org,
  and printed `packageVersion("BiocGenerics")`.
- The plot example drew one plot through `captureGraphics`.
- The Genomic ranges example installed `S4Vectors`, `IRanges`, `Seqinfo` and
  `GenomicRanges` and printed the ranges.
- Switching the release to 3.18 started webR `v0.3.3` and ran the DataFrame
  example with `S4Vectors` from 3.18.

**Not verified:** the page served from `https://webr.bioconductor.org/`,
Firefox and Safari, and releases 3.19 to 3.22 in the console. Plots need
`OffscreenCanvas`; where a browser lacks it the console shows text output
only.

### Testing against a local build

This part *is* verified — the `serve` profile works and returns the repository
over HTTP with permissive CORS:

```bash
# .env
BIOC_VERSION=3.24
BIOC_PACKAGES=BiocGenerics

docker compose run --rm build
docker compose --profile serve up serve
```

```bash
curl -s http://localhost:8080/bin/emscripten/contrib/4.6/PACKAGES | head
curl -sI http://localhost:8080/ | grep -i access-control
```

Then point a webR session at `http://localhost:8080/`. Serve the page over HTTP
as well — a page on HTTPS cannot fetch from `http://localhost`.

### Quarto (`quarto-live`) — *render verified*

[quarto-live](https://r-wasm.github.io/quarto-live/) is the r-wasm team's
Quarto extension: a fenced `{webr}` block becomes an editable, runnable code
cell in the rendered page. Pointing it at this repository is YAML only:

```yaml
---
format: live-html
engine: knitr
webr:
  packages:
    - S4Vectors
  repos:
    - https://webr.bioconductor.org/3.23
    - https://repo.r-wasm.org
---

{{< include ./_extensions/r-wasm/live/_knitr.qmd >}}
```

after `quarto add r-wasm/quarto-live`, with code cells written as
````markdown
```{webr}
library(S4Vectors)
DataFrame(gene = c("TP53", "BRCA1"), count = c(120L, 45L))
```
````

**Verified (2026-08-08):** a document with exactly this YAML renders with
Quarto 1.10 and the extension release of that date, and the rendered page's embedded
`webr-data` payload decodes to

```json
{"options":{"baseUrl":"https://webr.r-wasm.org/v0.6.0/"},
 "packages":{"pkgs":["evaluate","knitr","htmltools","S4Vectors"],
             "repos":["https://webr.bioconductor.org/3.23",
                      "https://repo.r-wasm.org"]}}
```

— the extension passes the repositories through unmodified, and bundles its
**own** webR engine (v0.6.0, R 4.6). The
`WEBR_VERSION` contract from
[operations.md](../operations.md#webr_version-is-not-a-preference) therefore
applies to the *extension*, not to a pin in the document: an R 4.6 engine
needs a repository built for R 4.6. To point a quarto-live page at the
published 3.22 repository instead, pin an R 4.5 engine explicitly with the
`engine-url` document option (e.g. `https://webr.r-wasm.org/v0.5.9/`).

**Not verified:** package installation at page load. The extension's R 4.6
engine matches the published 3.23 repository; installing from it has not been
run in a browser.

### Not verified

- Installing a package in a browser from the published 3.23 repository with
  webR `v0.6.0`.
- The landing page served from `https://webr.bioconductor.org/`, and its
  console in Firefox and Safari.
- Using the repository from `webr` in Node.
- Which Bioconductor packages are usable under webR and which fail at runtime.
