# Add `Origin: CRAN` to the index records of the packages in versions.txt, so
# the release page can tell them from the Bioconductor packages.
#
#   Rscript mark_origin.R <site_dir>
#
# Run after every rwasm::write_packages(), which rewrites the indexes.

site_dir <- commandArgs(trailingOnly = TRUE)[1]
script <- sub("^--file=", "", grep("^--file=", commandArgs(), value = TRUE))
ports <- read.table(
  file.path(dirname(script), "versions.txt"),
  col.names = c("package", "version", "sha256"),
  colClasses = "character"
)

dirs <- c(
  file.path(site_dir, "src", "contrib"),
  Sys.glob(file.path(site_dir, "bin", "emscripten", "contrib", "*"))
)
for (dir in dirs) {
  index <- file.path(dir, "PACKAGES")
  if (!file.exists(index)) next
  db <- read.dcf(index)
  db <- db[, colnames(db) != "Origin", drop = FALSE]
  key <- paste(db[, "Package"], db[, "Version"])
  origin <- ifelse(key %in% paste(ports$package, ports$version), "CRAN", NA)
  db <- cbind(db, Origin = origin)

  write.dcf(db, index)
  con <- gzfile(paste0(index, ".gz"), "wt")
  write.dcf(db, con)
  close(con)
  rownames(db) <- db[, "Package"]
  saveRDS(db, paste0(index, ".rds"), compress = "xz")
  message(sprintf("  %s: %d of %d packages from CRAN", dir, sum(!is.na(origin)), nrow(db)))
}
