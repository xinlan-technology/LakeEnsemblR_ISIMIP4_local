#!/usr/bin/env bash
# Download the observation repository at <commit> to <data_root>/upstream/ and check every
# file against config/obs_manifest_<commit>.sha256 (--check: only check, never download).
# Usage: bash scripts/03_get_observations.sh [--check] <data_root> <commit>
set -euo pipefail
only_check=0; if [[ ${1:-} == --check ]]; then only_check=1; shift; fi
root=$1; commit=$2
here=$(cd "$(dirname "$0")/.." && pwd)
manifest="$here/config/obs_manifest_$commit.sha256"
if [[ ! -f "$manifest" ]]; then
  echo "no checksum list $manifest for commit $commit (docs/methods.md: how to make one)" >&2; exit 1
fi
target="$root/upstream/ISIMIP4_Local_Lakes_ObsData"

sha() { if command -v sha256sum > /dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }
# Check that folder $1 holds exactly the listed files with their checksums
check() {
  local dir=$1 extra
  if ! (cd "$dir" && sha --status -c "$manifest" 2> /dev/null); then
    echo "$dir: files missing or different from $manifest, e.g. $(cd "$dir" && sha -c "$manifest" 2> /dev/null |
      grep -v ': OK$' | head -3 | tr '\n' ' ')" >&2; return 1
  fi
  # files not in the list (COMMIT, .git, Python caches and .DS_Store ignored)
  extra=$(cd "$dir" && find . -type f ! -path './.git/*' ! -name COMMIT ! -path '*/__pycache__/*' \
            ! -name '*.pyc' ! -name .DS_Store | sed 's|^\./||' | LC_ALL=C sort |
          LC_ALL=C comm -23 - <(cut -c67- "$manifest" | LC_ALL=C sort))
  if [[ -n "$extra" ]]; then
    echo "$dir: files not in $manifest, e.g. $(echo "$extra" | head -3 | tr '\n' ' ')" >&2; return 1
  fi
}

if [[ -d "$target" ]]; then
  if check "$target"; then echo "already present at commit $commit, files checked: $target"; exit 0; fi
  echo "$target is not the repository at commit $commit; remove it or change obs_commit" >&2; exit 1
fi
if (( only_check )); then echo "no observation repository at $target (run scripts/03_get_observations.sh)" >&2; exit 1; fi
mkdir -p "$root/upstream"
tmp=$(mktemp -d "$root/upstream/.obs_download.XXXXXX")
curl -sSL --fail -o "$tmp/obs.tar.gz" \
  "https://codeload.github.com/ISIMIP-LAKE/ISIMIP4_Local_Lakes_ObsData/tar.gz/$commit"
mkdir "$tmp/repo"
tar -xzf "$tmp/obs.tar.gz" -C "$tmp/repo" --strip-components 1
rm -f "$tmp/obs.tar.gz"
if ! check "$tmp/repo"; then echo "the download does not match $manifest; left in $tmp" >&2; exit 1; fi
echo "$commit" > "$tmp/repo/COMMIT"
mv "$tmp/repo" "$target"; rmdir "$tmp"
echo "observations at commit $commit, files checked -> $target"
