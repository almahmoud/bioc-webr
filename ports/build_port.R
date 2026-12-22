# Compile one package from src/contrib to WebAssembly.
#
#   Rscript build_port.R <package> <version>

library(rwasm) # sets the rwasm.* options

args <- commandArgs(trailingOnly = TRUE)
pkg <- args[1]
version <- args[2]
site_dir <- Sys.getenv("SITE_DIR")
options(
  repos = c(CRAN = Sys.getenv("CRAN_URL", "https://cloud.r-project.org")),
  timeout = 3600
)

r_minor <- sub("[.][0-9]+$", "", getOption("rwasm.webr_version"))
bin <- file.path(site_dir, "bin", "emscripten", "contrib", r_minor)
dir.create(bin, recursive = TRUE, showWarnings = FALSE)
unlink(Sys.glob(file.path(bin, paste0(pkg, "_*.tgz"))))

# rwasm's own Makevars for a package would take precedence over Makevars.webr.
if (length(Sys.glob(file.path(Sys.getenv("PORT_DIR"), "overlay", "src", "Makevars*.webr")))) {
  unlink(file.path(system.file("Makevars", package = "rwasm"), paste0(pkg, c(".mk", ".in.mk"))))
}

rwasm:::wasm_build(
  pkg,
  file.path(site_dir, "src", "contrib", sprintf("%s_%s.tar.gz", pkg, version)),
  contrib_bin = bin,
  compress = TRUE
)
