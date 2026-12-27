#!/usr/bin/env bash
# Unsloth UD-Q4_K_XL (53.4 GB) and its Q8_0 draft head (3.5 GB), at a fixed revision, checked by SHA-256.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p weights/UD-Q4_K_XL weights/mtp
get() {
  if [[ ! -f $3 ]]; then
    curl -fL --retry 8 -C - -o "$3.part" "https://huggingface.co/unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF/resolve/230bd63684ec5070de38c6feecec8ce2767de429/$1"
    printf '%s  %s.part\n' "$2" "$3" | sha256sum -c -
    mv "$3.part" "$3"
  fi
}
n=NemoChonk-Nano-95B-A7B-Preview
get "UD-Q4_K_XL/$n-UD-Q4_K_XL-00001-of-00002.gguf" acaa1922b5c5ec587179a7781ae1d144a985b7929406e9a21c4d59dc0a594c8d "weights/UD-Q4_K_XL/$n-UD-Q4_K_XL-00001-of-00002.gguf"
get "UD-Q4_K_XL/$n-UD-Q4_K_XL-00002-of-00002.gguf" c874ab8b2eac25887ac94889ef1bf966f91945e35f107f020d1f1b84b94ff5c4 "weights/UD-Q4_K_XL/$n-UD-Q4_K_XL-00002-of-00002.gguf"
get "mtp-$n-Q8_0.gguf" 634a6f417421b99bc16e02e1844e55b352406de3adbbd84e4df6fbb536ba69ce "weights/mtp/mtp-$n-Q8_0.gguf"
echo "Weights ready in $PWD/weights"
