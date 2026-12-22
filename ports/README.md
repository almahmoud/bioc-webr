# CRAN packages for webR

Bioconductor packages take their CRAN dependencies from
[repo.r-wasm.org](https://repo.r-wasm.org/). This directory builds the ones that
repository lacks, or has in a version that does not work, and adds them to a
release's repository.

```bash
docker compose run --rm ports              # all of them, about an hour
docker compose run --rm ports XML locfit   # some of them
```

Run it before a full `build`: Bioconductor packages that link to RcppParallel
have to be compiled against the copy in this directory. In a release that is
already built, rebuild the packages with RcppParallel in `LinkingTo`.

## Layout

| Path | Holds |
|---|---|
| `versions.txt` | Package, CRAN version and SHA-256 of the CRAN source |
| `<package>/*.patch` | Changes to the CRAN source, applied with `patch -p1` |
| `<package>/overlay/` | Files copied over the source, such as `src/Makevars.webr`, which rwasm uses in place of `configure` and `src/Makevars` |
| `<package>/libs` | C libraries to build first, from `libs/<name>.sh` |
| `<package>/host` | Marks a package whose headers others compile against, so it is also installed natively |
| `mark_origin.R` | Adds `Origin: CRAN` to the index records, which the pages use to leave these packages out of the Bioconductor counts |

A package without a directory builds from the CRAN source unchanged. The sources
in `src/contrib/` include the changes and keep the CRAN version number.
Patches and overlays are under the license of the package they change, not the
license of this repository.

## Packages

| Package | Change | Differs from native R |
|---|---|---|
| BMA, LogicReg, mclust, rootSolve | Initialised Fortran COMMON blocks; WebAssembly objects cannot hold tentative ones | |
| bnlearn, locfit | Compile C17 code with `emcc` instead of the host compiler | |
| charport, plot3D, tidytree, TMB, treelayout | None | |
| clusterCrit | Links the C++ library that the Fortran runtime uses | |
| coop, huge | Hidden string-length arguments in calls to Fortran | |
| cubature | setjmp/longjmp flags in the bundled libraries | |
| fastmatch | Leaves out a stub that declares R functions with other types | |
| ff | Platform macros for Emscripten | `ffsave()` and `ffload()` need an external `zip`; two objects on one file see each other's writes only after closing |
| float | Bundled single-precision LAPACK | `solve()` and `chol2inv()` can differ in the sixth digit |
| leidenAlg | Fortran calls, build without threads | |
| LiblineaR | Return types of the BLAS functions | |
| misc3d | tcltk loads only when used | `slices3d()` is unavailable |
| ncdf4 | Links netCDF-C from `libs/netcdf.sh` | No remote files, NCZarr, or zstd, bzip2 and Blosc filters |
| NMF | An unknown number of cores counts as one | Serial |
| parallelDist, Rfast | None; compiled against the RcppParallel here | Serial |
| paws.common | Reads the environment without `system()` | |
| qs2 | Built without TBB | `nthreads` above 1 warns and uses one thread |
| RCurl, sf, tiff | Link the libraries that the static libcurl, GDAL and libtiff use | |
| RcppParallel | Runs the work in the calling thread where threads are unavailable | Serial |
| rmutil | Passes the arguments of `R_pow()` by value | |
| Rmpfr | Configuration for wasm32 | |
| RSQLite | Built without libcurl | No read-only access to databases over HTTP |
| rsparse | Links float statically | Serial |
| XML | Configuration for webR's libxml2 | Cannot read gzip-compressed files |

RcppParallel needs the change most: without it, creating a thread fails
silently in webR and functions return results that were never computed.

## Adding or updating a package

1. Add or edit its line in `versions.txt`. The checksum is
   `sha256sum <package>_<version>.tar.gz`.
2. Run `docker compose run --rm ports <package>`; the log is in
   `out/<release>/logs/ports/`.
3. Install it in webR from the local preview server and compare its results
   with native R. Compiling is not enough: several of these packages built
   unchanged and then failed to load, hung or returned wrong numbers.

Drop a package once repo.r-wasm.org has a working build of the same or a newer
version. `webr::install()` takes the highest version it finds in any of the
repositories.
