#!/usr/bin/env bash
set -euo pipefail
root="$PWD"
exec > >(tee -a "$root/build.log") 2>&1
# Resolve actual MAME executable name, including older naming conventions.
resolve_exe() {
  local target="$1" candidate
  if [[ "$target" == full ]]; then
    candidate=mame.exe
    [[ ! -f "$candidate" ]] || { printf '%s\n' "$candidate"; return; }
  else
    for candidate in "${target}.exe" "mame${target}.exe"; do
      [[ ! -f "$candidate" ]] || { printf '%s\n' "$candidate"; return; }
    done
  fi
  echo "ERROR: executable not found for target $target" >&2
  ls -l *.exe >&2 || true
  return 1
}
case "${1:-all}" in
fetch)
url=https://github.com/mamedev/mame.git
ref=master
if [[ -z "${SOURCE_COMMIT:-}" && "${SOURCE_VERSION:-master}" == release ]]; then
  ref=$(git ls-remote --tags --refs "$url" 'refs/tags/mame*' | awk '{sub("refs/tags/", "", $2); if ($2 ~ /^mame[0-9]+$/) print $2}' | sort -V | tail -1)
  [[ -n "$ref" ]]
fi
if [[ -n "${SOURCE_COMMIT:-}" ]]; then
  [[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]]
  git init source
  cd source
  git remote add origin "$url"
  git fetch --depth 1 origin "$SOURCE_COMMIT"
  git checkout --detach FETCH_HEAD
  [[ "$(git rev-parse HEAD)" == "$SOURCE_COMMIT" ]]
  ref="$SOURCE_COMMIT"
else
  git clone --depth 1 --branch "$ref" "$url" source
  cd source
fi
;;
build)
cd source
for p in "$root"/patches/*.patch; do
  [[ -f "$p" ]] || continue
  git apply --check "$p"
  git apply "$p"
done
args=(REGENIE=1 OVERRIDE_AR=llvm-ar OVERRIDE_CC=gcc OVERRIDE_CXX=g++ ARCHOPTS=-fuse-ld=lld)
target=${BUILD_TARGET:-neogeo}
case "$target" in
  neogeo) sources=src/mame/snk/neogeo.cpp ;;
  y2) sources=src/mame/sega/y2.cpp ;;
  neogeo_y2) sources=src/mame/snk/neogeo.cpp,src/mame/sega/y2.cpp ;;
  full) sources= ;;
  *) echo "Unknown target: $target"; exit 1 ;;
esac
if [[ -n "$sources" ]]; then
  IFS=, read -ra drivers <<< "$sources"
  for driver in "${drivers[@]}"; do
    [[ -f "$driver" ]] || { echo "Missing driver: $driver (choose a newer MAME version)"; exit 1; }
  done
  args+=("SUBTARGET=$target" "SOURCES=$sources")
fi
make -j"${JOBS:-3}" "${args[@]}"
exe=$(resolve_exe "$target")
echo "Built executable: $exe"
./"$exe" -validate
;;
package)
cd source
ref=$(git rev-parse HEAD)
target=${BUILD_TARGET:-neogeo}
exe=$(resolve_exe "$target")
echo "Packaging executable: $exe"
mkdir -p "$root/output"
cp "$exe" COPYING "$root/output/"
for d in bgfx artwork plugins language hash ctrlr; do
  [[ ! -d "$d" ]] || cp -r "$d" "$root/output/"
done
{ echo "Ref: $ref"; git rev-parse HEAD; git diff --stat; } > "$root/output/version.txt"
# Copy non-system DLL dependencies from the UCRT64 toolchain, recursively.
for ((i=0;i<10;i++)); do
  changed=0
  for binary in "$root/output/"*.exe "$root/output/"*.dll; do
    [[ -f "$binary" ]] || continue
    while IFS= read -r dll; do
      if [[ -f "/ucrt64/bin/$dll" && ! -f "$root/output/$dll" ]]; then
        cp "/ucrt64/bin/$dll" "$root/output/"
        changed=1
      fi
    done < <(objdump -p "$binary" | awk '/DLL Name:/ {print $3}' | tr -d '\r')
  done
  [[ "$changed" == 1 ]] || break
done
;;
all)
bash "$0" fetch
bash "$0" build
bash "$0" package
;;
*) exit 2;;
esac
