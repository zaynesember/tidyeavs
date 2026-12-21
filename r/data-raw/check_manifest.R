## Checks that the files the EAC publishes still match their pinned SHA-256
## checksums in eavs_manifest. The EAC re-releases revised versions of a cycle
## for years after the first release, and eac.gov URLs churn; when either
## happens this script fails, which is the signal to update data-raw/manifest.R
## (version, release_date, source_url) and rebuild the manifest.
##
## This checks source_url only, and deliberately ignores mirror_url. The mirror
## holds copies we uploaded ourselves, so it matches its pinned checksum by
## construction and would report "ok" forever no matter what the EAC did. Asking
## whether the upstream file changed is the entire point of this script; serving
## users a file that works is eavs_download()'s job, and that one is right to
## prefer the mirror.
##
## A checksum only notices a file replaced at its own URL, and the EAC usually
## posts a revision at a new URL and leaves the old file up. So the script also
## reads the EAC's datasets page and fails on any data file linked there that is
## neither pinned in the manifest nor listed in data-raw/datasets_page_known.txt,
## the links already reviewed and not pinned (older versions, other formats,
## codebooks, cycles before 2016). When it reports one, look at the file, then
## either pin it in data-raw/manifest.R or add its URL to that list.
##
## Run from the package root every few weeks:
##   Rscript data-raw/check_manifest.R
##
## Needs only the curl and digest packages, not the package itself.

load("data/eavs_manifest.rda")

label <- sprintf("%s %d %s", eavs_manifest$survey, eavs_manifest$year,
                 eavs_manifest$format)

check_url <- function(url, sha256) {
  dest <- tempfile()
  on.exit(unlink(dest), add = TRUE)
  ok <- tryCatch(
    {
      curl::curl_download(url, dest, quiet = TRUE)
      TRUE
    },
    error = function(e) FALSE
  )
  if (!ok) {
    return("unreachable")
  }
  got <- digest::digest(dest, algo = "sha256", file = TRUE)
  if (identical(got, sha256)) "ok" else "drift"
}

status <- character(nrow(eavs_manifest))
for (i in seq_len(nrow(eavs_manifest))) {
  url <- eavs_manifest$source_url[i]
  status[i] <- if (is.na(url) || !nzchar(url)) {
    "no source_url"
  } else {
    check_url(url, eavs_manifest$sha256[i])
  }
  cat(sprintf("%-18s %s\n", label[i], status[i]))
}

datasets_page <- "https://www.eac.gov/research-and-data/studies-and-reports"

## One spelling per file, whatever the page's escaping.
normalize_url <- function(url) {
  url <- gsub("&amp;", "&", trimws(url), fixed = TRUE)
  url <- sub("[?#].*$", "", url)
  url <- ifelse(startsWith(url, "/"), paste0("https://www.eac.gov", url), url)
  vapply(url, utils::URLdecode, character(1), USE.NAMES = FALSE)
}

page_links <- function(url) {
  res <- curl::curl_fetch_memory(utils::URLencode(url))
  if (res$status_code != 200) {
    stop("HTTP ", res$status_code, " from ", url)
  }
  html <- rawToChar(res$content)
  Encoding(html) <- "UTF-8"
  href <- regmatches(html, gregexpr("href=\"[^\"]*\"", html))[[1]]
  unique(normalize_url(substr(href, 7, nchar(href) - 1)))
}

is_data_file <- function(url) {
  grepl("\\.(csv|xlsx?|zip)$", url, ignore.case = TRUE)
}

## Some files are linked through /media/NNNNNN landing pages. Those are followed
## to the file, since the EAC can point an existing one at a new version.
listed_files <- function() {
  links <- page_links(datasets_page)
  media <- grep("^https://www\\.eac\\.gov/media/[0-9]+$", links, value = TRUE)
  files <- c(links, unlist(lapply(media, page_links)))
  sort(unique(files[is_data_file(files)]))
}

listed <- tryCatch(listed_files(), error = function(e) {
  cat("\nCould not read the datasets page:", conditionMessage(e), "\n")
  NULL
})
known <- readLines("data-raw/datasets_page_known.txt", encoding = "UTF-8")
known <- known[nzchar(known) & !startsWith(known, "#")]
pinned <- normalize_url(eavs_manifest$source_url)
new_files <- setdiff(listed, c(pinned, known))
## Also the guard against a page redesign: if links stop being found, the pinned
## files go missing here rather than the check passing on an empty list.
unlisted <- if (is.null(listed)) character() else setdiff(pinned, listed)

bad <- status != "ok"
if (any(bad)) {
  cat("\nThe published files no longer match the manifest:\n")
  cat(sprintf("  %s: %s\n", label[bad], status[bad]), sep = "")
  cat("\nLikely an EAC re-release or a moved URL. Update data-raw/manifest.R",
      "(version, release_date, source_url) and rebuild.\n")
}
if (length(new_files) > 0) {
  cat("\nThe datasets page links files not seen before:\n")
  cat(sprintf("  %s\n", new_files), sep = "")
  cat("\nIf one is a new version or cycle, pin it in data-raw/manifest.R and",
      "rebuild.\nOtherwise add its URL to data-raw/datasets_page_known.txt.\n")
}
if (length(unlisted) > 0) {
  cat("\nThe datasets page no longer links these pinned files:\n")
  cat(sprintf("  %s\n", unlisted), sep = "")
  cat("\nThey may have been superseded, or the page layout may have changed.\n")
}
if (any(bad) || is.null(listed) || length(new_files) > 0 ||
    length(unlisted) > 0) {
  quit(status = 1)
}
cat("\nAll", length(status), "files match the manifest, and the datasets page",
    "lists nothing new.\n")
