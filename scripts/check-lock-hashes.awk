# Prints "<provider> <h1 hash count>" for each provider block of a lock file.
function emit() {
  if (provider != "") print provider, hashes
}

/^provider "/ {
  emit()
  provider = $2
  gsub(/"/, "", provider)
  hashes = 0
}

/^    "h1:/ { hashes++ }

END { emit() }
