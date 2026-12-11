# KWT-1 / NICE32 Feed-Forward ASIC Accelerator (E203 RISC-V SoC)

SystemVerilog RTL, verification testbenches, C firmware drivers, and fixed-point quantization reference for a **32-lane INT16 feed-forward neural network (FFN) accelerator** integrated with the Hummingbird E203 RISC-V SoC via a custom **NICE coprocessor DMA engine**.

> **IP & Licensing Note:** This public release contains only original SystemVerilog RTL, behavioral SRAM simulation models (`macro_model.sv`, `sram16_sp_model.sv`), testbenches, C drivers, and quantization utilities. Licensed foundry standard-cell libraries, compiled SRAM macros (SMIC 40 nm / RAMSP), vendor platform packages, and raw audio datasets are excluded.

## Overview

Each task accelerates the first linear layer of the KWT-1 (Keyword Transformer) FFN across 12 real layers:

```text
Y[99, 256] = sat16(round_away((bias[256] + X[99, 64] × W[64, 256]) / 2^shift))
```

- **Compute:** 1,622,016 scalar INT16 MACs per layer (INT32 bias, exact 38-bit/48-bit integer accumulation with no intermediate truncation) producing 25,344 INT16 outputs.
- **Quantization:** Offline per-layer power-of-two scaling (`model/fixed.py`), keeping worst-layer NRMSE at **0.019653%** across 600 local validation audio clips.

![Top-level E203 RISC-V SoC and NICE32 accelerator architecture](docs/figures/soc-architecture.svg)

## Key Architectural Highlights

1. **4-Row Interleaved Tiling (`TILE_ROWS=4`):** Reuses each 32-weight vector across 4 consecutive input rows while broadcasting one activation across 32 PEs. Keeping live partial sums in **608 B** of local registers avoids the ~14.7 KiB SRAM read-modify-write overhead of full 99-row reuse.
2. **32-Lane Banked Single-Port SRAM Engine:** Maps 128 KiB of internal buffers (`X`, `W`, `bias`, `Y`) across 226 physical single-port SRAM macros so weight streaming overlaps with active PE execution (`52,680` core busy cycles).
3. **Autonomous NICE Coprocessor DMA:** Replaces CPU word-by-word MMIO (`210,766` cycles/task, `711.69 task/s`) with a hardware DMA engine (`rtl/nice32/nice32_top.sv`, `ffn_dma32.sv`), cutting DTCM execution to **61,404 cycles/task (`2,442.84 task/s` @ 150 MHz, 3.43× speedup)** for **+0.85% area**.
4. **Shared 512 KiB System Bus SRAM Target:** Implements a compliant 32-bit single-port shared SRAM target (`rtl/shared_system/shared_sram512_icb.sv`) behind E203's native `sysmem_icb` port without modifying E203's CPU, LSU, BIU, or bus fabric, verified bit-exact across all 12 layers with full cold initial-load timing.

![32-lane PE array and 4-row tiling dataflow](docs/figures/compute-dataflow.svg)

## Performance & SMIC 40 nm PPA Summary

| Configuration (E203 RTL, 12 real layers) | Cycles / task | Throughput @ 150 MHz | Accelerator Area |
|---|---:|---:|---:|
| 32-lane MMIO (DTCM reference) | 210,766 | 711.69 task/s | 1.152 mm² |
| **32-lane NICE DMA (DTCM reference)** | **61,404** | **2,442.84 task/s (3.43×)** | **1.162 mm² (+0.85%)** |
| Shared System Bus 512 KiB SRAM (v2, incl. cold load) | 274,603 | 546.24 task/s | — |
| **Shared System Bus 512 KiB SRAM (v3 controller opt.)** | **238,701** | **628.40 task/s (+15.0%)** | — |

- **SMIC 40 nm Synthesis (`SS 0.99 V / 125 °C`, Synopsys DC `T-2022.03-SP5-5`):** `nice32_top` (NICE interface + DMA + 32-lane core + 226 internal SRAM macros) = **1.162 mm²** (`0.862 mm²` SRAM + `0.300 mm²` standard cells), pre-layout timing closed at **150 MHz** (+0.19 ps setup, +0.32 ps hold; no false paths).
- **Gate-Level Power:** **38.95 mW** / **15.94 μJ/task** (real task 0 SAIF window, 100% activity coverage across accelerator + internal SRAM; whole-SoC power and post-P&R signoff are separate future work).

![Task execution pipeline and compute/DMA overlap](docs/figures/task-schedule.svg)

## Repository Layout

```text
rtl/
  core/           # Parameterized 4/8/32-lane INT16 MAC core, rounding/saturation, ICB wrapper, SRAM banks
  nice32/         # E203 NICE frontend, autonomous DMA controller, memory probe, nice32_top
  shared_system/  # Compliant 512 KiB System Bus SRAM controller, behavioral macro model, bus monitors
tb/               # Unit and integration testbenches (core, NICE32, shared 512 KiB SRAM)
sw/               # C drivers and bare-metal E203 benchmarks (MMIO, NICE32, shared-bus)
model/            # Offline fixed-point quantization reference (fixed.py)
docs/figures/     # Architecture, dataflow, tiling tradeoff, schedule, and memory-traffic SVG diagrams
```

## Author

Mingquan Li — Undergraduate in Microelectronics Science and Engineering, Lanzhou University ([lmq134.github.io](https://lmq134.github.io/)).
