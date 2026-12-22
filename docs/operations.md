# Operations

Running real builds, publishing them, and operating the hosting that serves
them. Update procedures and their cadence are in [updating.md](updating.md).

## Version pinning

| Pin | Where | Current | Why it matters |
|---|---|---|---|
| `WEBR_VERSION` | `.env` | `v0.6.1` | **The compatibility contract.** See below |
| `BIOC_VERSION` | `.env` | per build | The only real input |
| `RCLONE_VERSION` | `.env` | `1.71` | Publishing only |
| `NGINX_VERSION` | `.env` | `1.29-alpine` | Local preview only |
| `debian:12-slim` | `compose.yaml` | — | `verify` and `export` |

### `WEBR_VERSION` is not a preference

A webR release fixes the ABI of every `.wasm` it produces. A browser running
webR X is not guaranteed to load packages built by webR Y. This pin is a
contract with whatever webR is deployed to users.

Consequences:

- **Bumping it for a published release means rebuilding that release.**
  Releases for other R versions are unaffected: their binaries sit under a
  different `bin/emscripten/contrib/<r-version>/` and are loaded by webR builds
  of that R version.
- **Check what is deployed first.** If a site embeds webR from a CDN at a
  floating version, that version — not this file — decides what the repository
  has to match.
- The R version follows from the image (`v0.6.0` → R 4.6.0) and determines the
  `bin/emscripten/contrib/<r-version>/` path in the output. Changing webR can
  therefore change the repository's shape, not only its contents.

Bump procedure. The checks run in a separate Compose project,
`bioc-webr-test`, so they start from an empty volume and leave the release tree
in `bioc-webr_repo` untouched; in that volume, rwasm would skip packages it has
already built for the same R version, and a subset build would mark the tree
`INCOMPLETE`:

```bash
# 1. Check whether the upstream rwasm remotes issue is fixed in the new image
BIOC_PACKAGES=BiocGenerics WEBR_VERSION=<new> \
  docker compose -p bioc-webr-test run --rm -e REMOTES_MODE=strict build

# 2. Subset build against the new image
BIOC_PACKAGES=BiocGenerics WEBR_VERSION=<new> \
  docker compose -p bioc-webr-test run --rm build

# 3. Load a package from it in a real webR session before committing the bump
docker compose -p bioc-webr-test --profile serve up serve

# 4. Remove the test project's containers and volumes
docker compose -p bioc-webr-test --profile serve down --volumes
```

`REMOTES_MODE` reaches the container only through `-e`; step 1's log shows
`REMOTES_MODE=strict - rwasm resolves its bundled list as a batch`. If step 1
succeeds, remove the workaround described in
[architecture.md](architecture.md#rwasms-bundled-remotes-are-filtered).

## A full release build

```bash
# .env
BIOC_VERSION=3.24
BIOC_PACKAGES=            # empty - this is what makes it a full build
```

```bash
docker compose run --rm build
```

### Where to run it

Not on a laptop, and not on a standard GitHub-hosted runner.

| | Needed |
|---|---|
| Disk | tens of GB for the tree, plus the `pkgcache` volume holding every source tarball |
| Memory | 8 GB or more. Emscripten link steps are the hungry part |
| Time | hours |

A hosted `ubuntu-latest` runner has roughly 14 GB free and a six-hour job
limit. The reusable workflow's `runs_on` input exists for this — point it at a
self-hosted runner with real disk. See [deployment.md](deployment.md).

### Re-running a build

The repository lives in a named volume. On a re-run, rwasm skips every package
already in the binary `PACKAGES` index at the same version and builds the rest,
reusing source tarballs it has already downloaded:

```bash
docker compose run --rm build
```

rwasm rewrites the index at the end of a run only if that run downloaded at
least one source tarball. A re-run that only retries packages whose sources are
already in `src/contrib/`, such as packages that failed to compile, builds them
but leaves them out of the index, and `verify` refuses the tree; see
[troubleshooting.md](troubleshooting.md#packages-lists-n-packages-but-m-tgz-files-are-present).

The volume is not cleaned automatically. To force a clean build:

```bash
docker volume rm bioc-webr_repo
```

Start from an empty volume when rebuilding a release the volume already holds,
for example to pick up package updates. When a package's version changes,
rwasm deletes the old source tarball but keeps the old binary, so the tree ends
up with more binaries than its index lists.

### CRAN dependencies

`docker compose run --rm ports` adds the CRAN packages that repo.r-wasm.org
lacks or has in a broken version. Run it before the full build; see
[ports/README.md](../ports/README.md).

### Packages that fail to compile

Some will. rwasm builds what it can and a package that fails is absent
from the result — there is no per-package failure report
(see [Known gaps](#known-gaps)).

When a package blocks progress, exclude it:

```ini
BIOC_SKIP_REGEX=^(SomeBrokenPkg|AnotherOne)$
```

**Record why, here, with a date.** An unexplained skip regex is indistinguishable
from an accident six months later, and the packages that depend on the excluded
one will also be missing without any obvious cause.

<!-- Skipped packages, most recent first, with the release and the reason. -->

## Publishing

```bash
scripts/publish.sh --check-only   # validate, change nothing
scripts/publish.sh --dry-run      # show what would change on the remote
scripts/publish.sh                # publish
```

### What the gate is protecting

`rclone sync` **deletes remote files that are absent locally.** Publishing a
half-built tree does not merely fail to add packages — it destroys the working
repository already published under that version, and there is no undo.

`publish.sh` runs `verify` first and refuses on failure. The checks:

- no `INCOMPLETE` marker (subset builds cannot be published)
- `BUILDINFO` exists and its version matches `BIOC_VERSION`
- a `bin/emscripten/contrib/*/PACKAGES` index exists and is non-empty
- at least `MIN_PACKAGES` binaries are present
- the `PACKAGES` index count matches the `.tgz` files on disk
- `pathlist` and `index.html` exist, and every path carries the version prefix

`MIN_PACKAGES` catches a build that stopped early. **Set it from the previous
release's count**, not from a round number — a build that stops a third of the
way through still produces hundreds of packages.

`--force` exists and requires typing the version number. It is for the case
where you have decided the checks are wrong.

### Configuration

```ini
RCLONE_REMOTE=js2:/webr
RCLONE_CONFIG_DIR=/home/you/.config/rclone   # absolute; Compose will not expand ~
```

The published layout puts each release under its own prefix, so they coexist:

```
<RCLONE_REMOTE>/3.23/...
<RCLONE_REMOTE>/3.24/...
```

`publish.sh` only ever writes under `<RCLONE_REMOTE>/<BIOC_VERSION>`, so a sync
for one release cannot touch another.

## Release cadence

Bioconductor releases twice a year, in spring and autumn.

### At each release

- [ ] Confirm the new version exists:
      `curl -sI https://bioconductor.org/packages/<new>/bioc/src/contrib/PACKAGES`
- [ ] Set `BIOC_VERSION` and run a subset build to confirm the release is
      reachable and resolvable before committing hours to it.
- [ ] Run the full build.
- [ ] `scripts/publish.sh --check-only`, and update `MIN_PACKAGES` to reflect the
      new count once satisfied.
- [ ] `scripts/publish.sh --dry-run`, then publish.
- [ ] Add the release to the served set ([Serving a new release](#serving-a-new-release)).
- [ ] Load a package in a real webR session against the published URL.
- [ ] Decide whether to retire the oldest release still served
      ([Retiring a release](#retiring-a-release)).

### Quarterly

- [ ] Check for a new webR release. Read its notes for ABI or layout changes
      before bumping.
- [ ] Run step 1 of the [bump procedure](#webr_version-is-not-a-preference)
      with the current `WEBR_VERSION` to see whether the upstream rwasm
      resolution failure is fixed. If it is, delete the workaround.
- [ ] `docker system df` on the build host. The `pkgcache` volume grows without
      bound.

## Recovery

### A build died partway

Run it again; see [Re-running a build](#re-running-a-build). If it dies
repeatedly at the same package, that package is the problem — exclude it via `BIOC_SKIP_REGEX` and record why.

### A publish was interrupted

Run `scripts/publish.sh` again. `rclone sync` is idempotent and `--checksum`
means it re-uploads only what differs.

The dangerous state is a publish interrupted partway through its *deletions*,
leaving the remote with a mix of two builds. Re-running from a good local tree
converges it.

### The published repository is broken and the local tree is gone

There is no backup, by design — the repository is reproducible from a
Bioconductor release number. Rebuild and republish. It costs hours, not data.

The exception is a Bioconductor release that has since been withdrawn or
altered upstream, in which case the published tree was the only copy. This is
why `BUILDINFO` records the exact source URL.

## Hosting

The templates in [`deploy/`](../deploy/) serve the published releases; see
[architecture.md](architecture.md#hosting) for how they fit together.

### Health checks

```bash
curl -sI https://webr.bioconductor.org/3.23/bin/emscripten/contrib/4.6/PACKAGES
curl -sI https://run.webr.bioconductor.org/
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' http://webr.bioconductor.org/3.23/
curl -s -o /dev/null -w '%{http_code}\n' https://webr.bioconductor.org/
```

Expect `200` with `access-control-allow-origin: *` on the first, `200` on the
second, `301` to the HTTPS URL on the third, and `200` on the fourth. The
fourth answers `404` when the landing page is not on the volume
([Updating the pages](#updating-the-pages)).

Every served release, with the R version its binaries target:

```bash
for pair in 3.18:4.3 3.19:4.4 3.20:4.4 3.21:4.5 3.22:4.5 3.23:4.6 3.24:4.6; do
  v=${pair%:*}; r=${pair#*:}
  printf '%s %s\n' "$v" "$(curl -s -o /dev/null -w '%{http_code}' \
    "https://webr.bioconductor.org/$v/bin/emscripten/contrib/$r/PACKAGES")"
done
```

Every binary that each release's index lists. A `200` for `PACKAGES` does not
show that the binaries it lists are there; run this after every restart of
`webr-deployment` ([Known limitations](deployment.md#known-limitations)). It
prints each binary that does not answer `200`, and no output means every
release is complete. A single `curl` sends the requests one at a time, a few
minutes per release; the server answers some concurrent requests with `500`.

```bash
for pair in 3.18:4.3 3.19:4.4 3.20:4.4 3.21:4.5 3.22:4.5 3.23:4.6 3.24:4.6; do
  v=${pair%:*}; r=${pair#*:}
  base=https://webr.bioconductor.org/$v/bin/emscripten/contrib/$r
  curl -s "$base/PACKAGES" \
    | awk -v b="$base" '/^Package:/ {p = $2} /^Version:/ {print "url = \"" b "/" p "_" $2 ".tgz\""}' \
    | curl -s -I -K - -w '%{http_code} %{url}\n' \
    | grep -E '^[0-9]{3} https://' | grep -v '^200 '
done
```

Certificate expiry, for each hostname:

```bash
echo | openssl s_client -connect webr.bioconductor.org:443 \
  -servername webr.bioconductor.org 2>/dev/null | openssl x509 -noout -enddate
```

In the cluster:

```bash
kubectl -n webr get pods,certificate
kubectl -n webr-repl get pods,certificate
kubectl -n webr logs deploy/webr-deployment -c webr-container --tail=20
```

### Serving a new release

A published release is served once the init container copies it, which happens
only at pod start and only for the releases its script names.

1. Publish the release ([Publishing](#publishing)).
2. Add a `sh copy_version.sh <release>` line to the init script in
   `deploy/20-webr.yaml`, and add the release to the loops in
   [Health checks](#health-checks).
3. Update the pages, so the landing page lists the release
   ([Updating the pages](#updating-the-pages)). The pod start in step 4 copies
   them.
4. Apply the templates. The changed pod template restarts the Deployment, and
   the init container copies every release again, so the site is unavailable
   for several hours. Schedule it accordingly.

   ```bash
   kubectl apply -k deploy/
   kubectl -n webr rollout status deploy/webr-deployment --timeout=24h
   ```

5. Run the health checks.

### Retiring a release

The server serves everything under `/mnt/webr-js2` on `webr-pvc`, and the init
script never deletes a release it does not name. Removing a release's line from
the script stops it being copied, but the copy already on the volume is still
served.

1. Delete the served copy, and any copy an interrupted start left under
   `newcopy/`:

   ```bash
   kubectl -n webr exec deploy/webr-deployment -c webr-container -- \
     rm -rf /mnt/webr-js2/<release> /mnt/webr-js2/newcopy/<release>
   ```

2. Remove its `sh copy_version.sh <release>` line from the init script in
   `deploy/20-webr.yaml`, and the release from the loops in
   [Health checks](#health-checks). Applying the change restarts the
   Deployment with the hours-long copy, so apply it at a scheduled time; until
   it is applied, any pod start copies the release back.
3. To remove the release from object storage as well, delete
   `<RCLONE_REMOTE>/<release>` with `rclone purge`. This cannot be undone.
4. Update the pages ([Updating the pages](#updating-the-pages)), so the
   landing page stops listing the release.

### Refreshing a served release

Republishing a release updates object storage only. The served copy follows at
the next pod start:

```bash
kubectl -n webr rollout restart deploy/webr-deployment
kubectl -n webr rollout status deploy/webr-deployment --timeout=24h
```

The restart has the same hours-long outage as above.

### Updating the pages

The landing page and each release's `index.html` are rendered from
[`site/`](../site/). `scripts/publish.sh` uploads a release's page with the
release. After a change to `site/`, or when serving a new release, render and
upload every page:

```bash
scripts/publish_pages.sh --dry-run   # render into out/pages/, show what would change
scripts/publish_pages.sh             # upload
```

The script lists each release that has a `sh copy_version.sh <release>` line
in `deploy/20-webr.yaml` and a directory in `RCLONE_REMOTE`, with the R version
from the one directory under its `bin/emscripten/contrib/`. It writes
`<RCLONE_REMOTE>/index.html` and `<RCLONE_REMOTE>/<release>/index.html` with
`rclone copyto`, deletes nothing, and uploads nothing if a release has no R
version directory or more than one. Pages are rendered into `$OUT_DIR/pages/`
when `OUT_DIR` is set. A site whose overlay replaces the init script sets
`DEPLOY_TEMPLATE` to the file that holds its script.

The init container copies the landing page and each release's `index.html`
at the next pod start. To serve the pages without a restart, copy them into the
running pod, once the pod serves every release that `deploy/20-webr.yaml`
names. The copies stay on `webr-pvc` until the init container replaces them
with the copies from object storage.

```bash
POD=$(kubectl -n webr get pod -l app=webr -o jsonpath='{.items[0].metadata.name}')
kubectl -n webr cp out/pages/index.html "$POD":/mnt/webr-js2/index.html -c webr-container
for f in out/pages/3.*/index.html; do
  rel=$(basename "$(dirname "$f")")
  kubectl -n webr cp "$f" "$POD":/mnt/webr-js2/"$rel"/index.html -c webr-container
done
curl -s -o /dev/null -w '%{http_code}\n' https://webr.bioconductor.org/
```

Expect `200`.

### Changing the REPL page

The page is in [`deploy/repl-files/`](../deploy/repl-files/). The ConfigMaps
are generated without a name hash, so applying a change does not restart the
pods:

```bash
kubectl apply -k deploy/
kubectl -n webr-repl rollout restart deploy/webr-repl
```

To roll a change back, revert the files in `deploy/repl-files/` and run the
same two commands. `kubectl rollout undo` does not restore them: the ConfigMaps
keep their names, so the previous ReplicaSet mounts the changed files.

### Certificates

cert-manager renews the certificates for both hostnames before they expire.
A `Certificate` that stays `READY False`, or an expiry date under 30 days in
the health checks, needs attention; see
[troubleshooting.md](troubleshooting.md#a-certificate-is-not-renewed).

### Backups and restore

| What | Backup | Restore |
|---|---|---|
| Release trees in object storage | None; reproducible from a release number | Rebuild and republish ([Recovery](#recovery)) |
| Served copy on `webr-pvc` | None; a cache of object storage | Restart the Deployment |
| `rclone.conf` | The operator's credential store | Recreate the `rclone-conf` secret ([deployment.md](deployment.md#deploying-from-scratch)) |
| Everything else in the cluster | `deploy/` | `kubectl apply -k deploy/` |

## Known gaps

Ordered by how much they would help.

**No per-package failure reporting.** A package that fails to compile is absent
from the result and nothing says which, or why. `verify` catches a tree that is
wholesale too small, but not "342 packages failed for the same missing system
library". Capturing rwasm's per-package outcome in a report alongside
`BUILDINFO` would close this gap.

**No comparison against the previous release.** A build producing 1,900 packages
when the last produced 2,200 passes every check. Diffing the `PACKAGES` index
against the previous release's would catch a regression that
`MIN_PACKAGES` cannot.

**No integrity verification after publish.** `rclone --checksum` verifies
transfer, but nothing fetches the published `PACKAGES` afterwards and confirms
every listed package is retrievable.

**Each release is built from scratch.** Packages unchanged between releases are
recompiled. Sharing them needs a content-addressed store and a way to prove two
releases reference identical sources.
