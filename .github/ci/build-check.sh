#!/bin/bash
# build-check.sh: what .github/workflows/build.yml runs, with no GPU. The library built as the release archives build
# it (make src.build in NVIDIA's CUDA devel image, with libvulkan-dev), for one card architecture to keep it quick
# (sm_86; the release archives carry every architecture), into a temporary folder; then the library must export NCCL's
# API and carry VRAMShare's transport. Run as root in a fresh container of NVIDIA's CUDA devel image.
# Locally: docker run --rm -v "$PWD:/src:ro" nvidia/cuda:13.5.0-devel-ubuntu22.04 /src/.github/ci/build-check.sh
set -eu
R=$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)
export DEBIAN_FRONTEND=noninteractive
W=$(mktemp -d)
fail() { echo "FAILED: $*"; exit 1; }
[ -x /usr/local/cuda/bin/nvcc ] || fail "no /usr/local/cuda/bin/nvcc: run it in NVIDIA's CUDA devel image"
{ apt-get update -qq && apt-get install -y -qq --no-install-recommends libvulkan-dev python3; } > "$W/apt.log" 2>&1 ||
  { tail -n 30 "$W/apt.log"; fail "apt"; }
mkdir "$W/src" && (cd "$R" && tar --exclude=.git -cf - .) | tar -xf - -C "$W/src"
cd "$W/src"
V=$(awk '$1=="NCCL_MAJOR"{a=$3} $1=="NCCL_MINOR"{b=$3} $1=="NCCL_PATCH"{c=$3} END{print a"."b"."c}' makefiles/version.mk)
echo "NCCL $V, $(/usr/local/cuda/bin/nvcc --version | tail -n 1), $(nproc) CPUs"
t0=$(date +%s)
make -j"$(nproc)" src.build BUILDDIR="$W/build" NVCC_GENCODE="-gencode=arch=compute_86,code=sm_86" > "$W/build.log" 2>&1 ||
  { grep -E '(error|Error)[: ]' "$W/build.log" | head -n 20; tail -n 20 "$W/build.log"; fail "make src.build"; }
L=$W/build/lib/libnccl.so
[ -f "$L" ] || fail "no $L"
for s in ncclCommInitRank ncclAllReduce ncclGetVersion; do
  nm -D --defined-only "$L" | grep -q " $s\$" || fail "libnccl.so does not export $s"
done
grep -a -q NCCL_VRAMSHARE_SPLIT_BYTES "$L" || fail "libnccl.so carries no VRAMShare transport (NCCL_VRAMSHARE_SPLIT_BYTES)"
echo "OK: libnccl.so $V with VRAMShare's transport, sm_86, in $(( $(date +%s) - t0 )) s"
