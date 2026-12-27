# Mistral 5 Nano 95B on a single Radeon RX 7900 XTX

A 95B model on a 24 GB card: the busiest experts live in VRAM, the rest in system RAM, where the CPU calculates them.

| Average tok/s | Our first run, 4 threads | Now |
|---|---:|---:|
| **Code** | 153 | **201** |
| **English prose** | 121 | **139** |
| **Reading a 30K-token prompt** | 4,420 | **4,440** |

500,000-token window, one stock 24 GB card, 27 December 2026, T=0, no thinking, one user. Code is seven tasks (Python, Rust, Java, JSON and a file edit), prose is three, up to 400 tokens per answer, plain average of the rates the server reports. Five runs now, two before. [Raw results](results/).

| In a long chat, one run | 124K tokens | 442K tokens |
|---|---:|---:|
| Prose / code, tok/s | 138 / 141 | 112 / 135 |
| Reading the new part, tok/s | 4,162 | 3,483 |
| Next question, first token | 2.5 s | 2.9 s |

A code hidden in the text came back right both times. Peak VRAM **23.6 GiB**, whatever the length: a longer chat takes room from the experts.

## Needs

* RX 7900 XTX, Linux, ROCm 10
* **64 GB of RAM**, about 50 of them for the model, and 57 GB of disk
* An 8-core CPU with AVX2. We use a Ryzen 7 5700X with DDR4-3200, faster RAM helps

## Build and launch

```bash
bash build.sh      # Pyroclast at the commit we measured, needs Rust
bash download.sh   # Unsloth UD-Q4_K_XL and its draft head, checked by SHA-256
bash run.sh        # http://127.0.0.1:8080/v1, ready after about 40 s
```

`run.sh` pins the engine to six cores. On another CPU set `CPUS` and `THREADS`. If a display runs on the same card, set `RESERVE=2`.

## What we changed

The engine is unmodified, these are settings.

* **Six CPU threads instead of four:** code 153 → 182, prose 121 → 134.
* **More experts in VRAM:** 0.75 GiB left free instead of 2, so 5,308 experts fit instead of 4,906. Together with the next two: code 182 → 201, prose 132 → 139.
* **Up to 32 experts change places per step,** so the card follows the topic faster.
* **Huge pages** for the 46 GiB of experts in RAM.

We also tried DFlash2 drafting in another engine (109 tok/s in code, no better than the model's own draft head there) and several HIP settings (no change).

## Engine and licenses

**Built on [Pyroclast](https://github.com/AlienTekOrigin/Pyroclast) by AlienTekOrigin**, who wrote the engine and its kernels. Its license allows **noncommercial use only**. This folder downloads it from its own repository and contains none of its code. The model has [Mistral's own license](https://huggingface.co/mistralai/NemoChonk-Nano-95B-A7B-Preview). Weights: [Unsloth](https://huggingface.co/unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF).
