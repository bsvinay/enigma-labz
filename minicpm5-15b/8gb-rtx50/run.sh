#!/usr/bin/env bash
# MiniCPM5 15B on an RTX 50 card with 8 GB: Basalt, window 253,952. OpenAI API on http://127.0.0.1:8080/v1. PORT changes the port.
set -euo pipefail
source "$(dirname "$0")/../common.sh"
[[ -x $root/build/basalt/bin/basalt && -x $root/build/basalt/.venv/bin/python3 ]] || bash "$root/build-basalt.sh"
pack=MiniCPM5-15B-A2.5B-NVFP4-DSpark.basalt
model ai-inspire/MiniCPM5-15B-A2.5B-Basalt 562da54bb1d5796b4b8761a6c09fd223b4cd4ec6 $pack 70bf53f364ce3df25ccedb462f5446ab0d9745ee659bbc2890a1f1f08e19d354
cuda
cd "$root/build/basalt"
exec .venv/bin/python3 -m serve.server --model "$root/models/$pack" --engine-bin bin/basalt --alias minicpm5 --host 127.0.0.1 --port "${PORT:-8080}" \
    --max-context 253952 --kv int8 --spec 8 --vram-reserve-mib 256
