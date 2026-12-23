#!/usr/bin/env bash
# Download the manifest's forcing files (partial files resumed) and check each sha512;
# files verified before are skipped (VERIFY_ALL=1: check all). Exit status 1 if any fails.
# Usage: bash scripts/02_download_forcing.sh <manifest.csv> <target_dir> [filter] [jobs]
#   filter (optional): lines of the manifest with this text, e.g. spinclim or 2011_2020 ("" = all)
#   jobs   (optional): number of files downloaded at the same time (default 4)
set -euo pipefail
manifest=$1; target=$2; filter=${3:-}; jobs=${4:-4}
mkdir -p "$target"
export VERIFY_ALL target log="$target/verified_sha512.txt"
touch "$log"

sha512() { if command -v sha512sum >/dev/null 2>&1; then sha512sum "$1"; else shasum -a 512 "$1"; fi | cut -d' ' -f1; }
fsize()  { stat -c %s "$1" 2>/dev/null || stat -f %z "$1"; }
fetch() {                                   # arguments: name url size sha512
  local name=$1 url=$2 size=$3 sha=$4 out="$target/$1"
  if [[ "${VERIFY_ALL:-0}" != 1 ]] && grep -qxF "$name $sha" "$log" && [[ -f "$out" && $(fsize "$out") -eq $size ]]; then
    return 0                                # verified before, still complete
  fi
  if [[ ! -f "$out" || $(fsize "$out") -lt $size ]]; then
    # resume partial files; give up on a connection slower than 10 kB/s for 2 min
    curl -sS -L --fail --retry 10 --retry-delay 30 --speed-limit 10000 --speed-time 120 \
         -C - -o "$out" "$url" < /dev/null || { echo "$(date '+%F %T') FAIL $name: download"; return 1; }
  fi
  if [[ $(fsize "$out") -eq $size && $(sha512 "$out") == "$sha" ]]; then
    grep -qxF "$name $sha" "$log" || echo "$name $sha" >> "$log"
    echo "$(date '+%F %T') ok   $name"
  else
    echo "$(date '+%F %T') FAIL $name: size or checksum differs, file removed"; rm -f "$out"
    return 1
  fi
}
export -f sha512 fsize fetch

if tail -n +2 "$manifest" | grep -F -- "$filter" | awk -F, '{print $2, $3, $4, $5}' |
     xargs -n 4 -P "$jobs" bash -c 'fetch "$@"' _; then
  echo "$(date '+%F %T') all requested files verified"
else
  echo "$(date '+%F %T') some files failed; run the script again" >&2
  exit 1
fi
