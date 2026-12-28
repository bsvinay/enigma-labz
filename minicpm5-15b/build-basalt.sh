#!/usr/bin/env bash
# Basalt's MiniCPM5 branch at the commit we measured, with our patch. RTX 50 cards only.
# Needs git, curl, python3, patch, xz, GCC 13 or newer, Ninja and CMake 3.25 or newer. JOBS sets the parallel compiles (default: one per core, at most one per 2 GB of RAM).
set -euo pipefail
source "$(dirname "$0")/common.sh"
cuda
src=$root/build/basalt
source_tree https://github.com/dendec/basalt 3a683396c0772504ebc28192990ef369fca10098 basalt.patch "$src"
export PATH=$CUDA/bin:$PATH CUDACXX=$CUDA/bin/nvcc
cmake -S "$src" -B "$src/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DBASALT_MODELS=minicpm5 -DCUDAToolkit_ROOT="$CUDA"
cmake --build "$src/build" --target basalt python_env -j "${JOBS:-$(jobs_that_fit)}"   # the engine and the Python environment of its server
echo "Built $src/bin/basalt"
