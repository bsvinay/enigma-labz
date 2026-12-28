# Shared by the build and run scripts: checked downloads and the CUDA 13 toolkit. Everything lands in build/ and models/ here.
root=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
die() { echo "$*" >&2; exit 1; }
fetch() {   # URL FILE SHA256
    [[ -f $2 ]] && return
    mkdir -p "$(dirname "$2")"
    curl -fL --retry 5 -C - -o "$2.part" "$1"
    printf '%s  %s\n' "$3" "$2.part" | sha256sum -c - || die "Delete $2.part and try again"
    mv "$2.part" "$2"
}
model() { fetch "https://huggingface.co/$1/resolve/$2/$3" "$root/models/$3" "$4"; }   # REPOSITORY REVISION FILE SHA256

# Sets CUDA: the installed toolkit when it is CUDA 13 with cuBLAS, else the parts we need from NVIDIA's archives (0.9 GB, no root).
cuda() {
    local nvcc v=13.0.2 base=https://developer.download.nvidia.com/compute/cuda/redist list part path sha
    nvcc=$(command -v nvcc || true)
    [[ -n $nvcc || ! -x /usr/local/cuda/bin/nvcc ]] || nvcc=/usr/local/cuda/bin/nvcc
    if [[ -n $nvcc ]] && "$nvcc" --version | grep -q 'release 13\.'; then
        CUDA=$(dirname "$(dirname "$(readlink -f "$nvcc")")")
        [[ -f $CUDA/lib64/libcublas.so.13 || -f $CUDA/lib/libcublas.so.13 ]] || CUDA=
    fi
    if [[ -z ${CUDA:-} ]]; then
        CUDA=$root/build/cuda
        if [[ ! -f $CUDA/complete ]]; then
            rm -rf "$CUDA"; mkdir -p "$CUDA/targets/x86_64-linux"
            curl -fsSL "$base/redistrib_$v.json" -o "$root/build/cuda-$v.json"
            list=$(python3 - "$root/build/cuda-$v.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for part in ('cuda_nvcc cuda_cccl cuda_cudart cuda_crt libnvvm cuda_profiler_api cuda_nvtx '
             'libnvptxcompiler cuda_cuobjdump cuda_nvprune libcublas').split():
    f = d[part]['linux-x86_64']
    print(part, f['relative_path'], f['sha256'])
PY
)
            while read -r part path sha; do
                fetch "$base/$path" "$root/build/$part.tar.xz" "$sha"
                tar xJf "$root/build/$part.tar.xz" --strip-components=1 -C "$CUDA" --exclude='libcublas_static.a' --exclude='libcublasLt_static.a'
                rm "$root/build/$part.tar.xz"
            done <<< "$list"
            ln -sfn ../../lib "$CUDA/targets/x86_64-linux/lib"           # where nvcc looks
            ln -sfn ../../include "$CUDA/targets/x86_64-linux/include"
            touch "$CUDA/complete"
        fi
    fi
    export LD_LIBRARY_PATH=$CUDA/lib64:$CUDA/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}   # both engines need cuBLAS 13 at run time
}

# A clean checkout of one commit with our patch: URL COMMIT PATCH DIRECTORY
source_tree() {
    rm -rf "$4"; mkdir -p "$4"
    git -C "$4" init -q
    git -C "$4" fetch -q --depth 1 "$1" "$2"
    git -C "$4" checkout -q FETCH_HEAD
    patch --batch --fuzz=0 -p1 -d "$4" < "$root/$3"
}

# One compile per core, but at most one per 2 GB of RAM.
jobs_that_fit() {
    local cores ram; cores=$(nproc); ram=$(awk '/MemAvailable/ {print int($2 / 2097152)}' /proc/meminfo)
    echo $((ram < 1 ? 1 : ram < cores ? ram : cores))
}
