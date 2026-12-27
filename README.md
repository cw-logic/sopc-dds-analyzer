# SOPC DDS Signal Generator & Harmonic Analyzer (基于 Nios II SOPC 的 DDS 信号发生器与谐波分析仪)

![Platform](https://img.shields.io/badge/Platform-DE2--115%20(Cyclone%20IV%20E%20EP4CE115F29C7)-blue?style=flat-square)
![Toolchain](https://img.shields.io/badge/Toolchain-Quartus%20II%2013.0%20%2F%20Qsys%20%2F%20Nios%20II%20EDS-red?style=flat-square)
![Language](https://img.shields.io/badge/Language-Verilog%20%2B%20C-orange?style=flat-square)
![Architecture](https://img.shields.io/badge/SoC-Nios%20II%2Fe%20%2B%20Custom%20Avalon--MM%20IPs-green?style=flat-square)
![License](https://img.shields.io/badge/License-MIT-lightgrey?style=flat-square)

> **单 FPGA 内的 SOPC 测量系统**：在 Altera DE2-115 上用 Nios II 软核 + 两个自研 Avalon-MM 数字外设，同时实现**四波形 DDS 信号发生器**与**1–9 次谐波分析仪**（幅度、相对相位、THD）。谐波分析没有走常规 FFT，而是采用**双 bin 同帧 DFT**：同一帧内一路锁定基波、一路锁定待测谐波，帧起点相位相减自动抵消，相对相位误差与谐波次数无关（≤ 1°）；配合**整周期自适应换挡**（约 10,000 点/周期），幅度误差 ≤ 2%。支持 DDS→ADC 环回自验证、115200 串口命令、4 按键与 LCD1602 交互，分析期间系统全程非阻塞。
>
> **A complete single-FPGA SOPC instrument on Altera DE2-115**: a Nios II/e soft-core CPU controlling two hand-written Avalon-MM peripherals — a 3-stage pipelined DDS waveform generator (32-bit phase accumulator, 0.0116 Hz resolution, 4 waveforms) and a **dual-bin same-frame DFT harmonic analyzer** that measures amplitude, relative phase and THD of harmonics 1–9 without phase-reference errors. Verified via RTL simulation, on-board loopback (DDS → ADA-107 → ADC) and numerical modeling.

## 📸 Live Demonstration

| Waveform Generation & On-Chip Capture | Board HMI — LCD1602 & Keys |
|---|---|
| ![Waveform Demo](docs/images/demo-waveform-vofa.gif) | ![LCD Demo](docs/images/demo-lcd-waveform-switch.gif) |
| VOFA+ / SSCOM serial terminal + SignalTap II on-chip capture of `wave_out` (1 kHz → 100 kHz sine) + DE2-115 board | KEY2/KEY1 switch waveforms while frequency/amplitude stay unchanged (`SINE 100000 / AMP:100% / SEL:WAV`) |

**Harmonic Report — real measured output (1 kHz sine, `ADC:ONCE`)**:

![Harmonic Report](docs/images/harmonic-report.jpg)

*`HARMONIC REPORT FUND:1000Hz N:10000 FS:10000000Hz RES:1000.0Hz` → H1 = 497.6 mV, THD = 0.4%; harmonics H2–H9 shown with amplitude and relative phase (or `----` below the 5 mV noise floor).*

🎬 **Full videos & prebuilt bitstreams** (`.sof` / `.jic` + 720p demo recordings) are available in **[Releases](https://github.com/cw-logic/sopc-dds-analyzer/releases)**.

## 📊 Key Metrics (from Design Report Table 3 & Quartus Fitter Summary)

| Parameter | Value | Source |
|---|---|---|
| DDS frequency resolution | **0.0116 Hz** (50 MHz / 2³², 32-bit FTW) | Eq. (2) |
| DDS frequency / amplitude range | **0–5 MHz** / **0–100%** (8-bit gain word) | Driver macros |
| Output waveforms | Sine / Square / Triangle / Sawtooth (midpoint 512, 0–1023 normalized) | `dds_waveform_gen.v` |
| DFT frame length / sample divider | 16–65535 samples / 1–65535 (16-bit registers) | RTL |
| Harmonic orders analyzed | **1–9** (fundamental + 2nd–9th) | Firmware FSM |
| Whole-cycle frame | ≈ **10,000 samples / signal period**, P = 1 (`div = round(50 MHz/(f1×10000))`) | Eq. (6) |
| Amplitude measurement error | **≤ 2%** (whole-cycle frames) | Numerical validation |
| Relative phase error | **≤ 1°** (same-frame, harmonics > 5 mV) | Numerical validation |
| Single 9-point measurement round | **≈ 9 ms** @ 1 kHz fundamental | Timing analysis |
| UART / amplitude calibration | 115200 8N1 (custom 64-deep-FIFO UART) / **110.4 codes·V⁻¹** (measured, not datasheet) | RTL / Bench |
| FPGA utilization (EP4CE115F29C7) | **3,754 / 114,480 LEs (3%)**, 2,537 registers, **1,890,304 / 3,981,312 memory bits (47%)**, **10 / 532 9-bit multipliers (2%)**, 43 pins | `docs/reports/fitter-summary.txt` |
| Timing | TimeQuest setup/hold slack all positive, TNS = 0 | `docs/reports/timequest-summary.txt` |

## 🧠 System Architecture

![System Architecture](docs/images/fig_system-architecture.png)

- **Nios II/e soft core @ 50 MHz** on Avalon-MM interconnect; 64 KB on-chip RAM; JTAG UART & SysID for debug.
- Both the DDS generator and the DFT harmonic analyzer are **custom RTL modules wrapped as Avalon-MM slave peripherals** (no vendor IP cores); an additional complete **1024-point radix-2 FFT engine** (`fft_engine_radix2.v` / `fft_avalon.v`) is kept in the repo as a backup spectrum path, not connected to the main analysis flow.
- AD/DA path: 10-bit parallel DAC & 10-bit ADC on an external **ADA-107** daughter card; all share the 50 MHz clock.

### SoC Peripheral & Address Map

| Peripheral | Base Address | Function |
|---|---|---|
| Nios II/e CPU | — | Command parsing, parameter conversion, task scheduling |
| On-chip RAM (64 KB) | `0x00010000` | Program + data |
| `dft_avalon_0` | `0x00021000` | Dual-bin same-frame harmonic analyzer (11 registers) |
| `dds_avalon_0` | `0x00021040` | DDS waveform generator (6 control registers) |
| `uart_avalon_0` | `0x00021060` | Custom 115200 8N1 UART, 64-deep FIFO |
| `lcd_ctrline` / `lcd_dataline` | `0x00021080` / `0x00021090` | LCD1602 control & data |
| `key` | `0x000210A0` | 4-key input |
| `sysid` / `jtag_uart` | `0x000210B0` / `0x000210B8` | System ID & debug terminal |

## 🔬 Technical Highlights

### 1. Three-Stage Pipelined DDS (`dds_core.v` = phase accumulator → waveform gen → amplitude scale)
- **32-bit phase accumulator** adds the FTW every 50 MHz cycle; top 10 bits address a synchronous 1024×10 sine ROM.
- **Four waveforms share one phase source & one amplitude scaler**, branching only in the phase→code stage: sine via ROM lookup, square = `phase[31]` expanded to 0/1023, sawtooth = top 10 bits, triangle = top 11 bits with MSB selecting direction + one's-complement for the falling half (`1023 − idx` without an extra subtractor).
- **Latency matching & glitch fix**: sine comes out of a synchronous ROM one cycle late while the other three are combinational. The three combinational paths **and** `wave_sel` are registered one extra cycle — otherwise the MUX would pick old data with the new select, producing a single-cycle glitch on waveform switch.
- **Midpoint-aware amplitude scaling**: codes are unsigned 0–1023, so scaling must first center at 512, multiply by gain, and re-center: `y = ((x − 512)·G + 128) >> 8 + 512`. The `+128` compensates arithmetic right-shift rounding on negative half-cycles (keeps both halves symmetric); `G = 0` gives flat 512 (mute).

### 2. Dual-Bin Same-Frame DFT (`dft_avalon.v` instantiating two `dft_single_bin.v`)
- Each engine: NCO phase accumulator → Q15 sin/cos LUT (cos address = sin address + 256 with natural 10-bit wrap — saves half a ROM) → **2 multipliers + 2 accumulators**; `valid` flag travels alongside data (`valid_d2` as accumulate enable); `−Σx·sin` implemented by subtraction, avoiding an extra negate stage.
- **42-bit accumulator budget**: 10-bit signed sample × 16-bit Q15 coefficient = 26-bit product; worst-case 65535 samples add 16 bits → `26 + ceil(log₂ 65535) = 42 bits`, guaranteed overflow-free for any input; readout arithmetic-shifts `>>> 15` back to Q15 scale.
- **3-state frame FSM**: IDLE (wait `frame_start`) → RUN (count N samples) → FLUSH (3 idle clocks to drain the lookup/multiply/accumulate pipeline) → snapshot all four accumulators into result registers & assert `done`. `frame_start` masks `valid` and clears the sample divider so both channels share the exact same frame origin and samples.
- **Relative phase cancellation**: `θh = φh − h·φ1` measured in the same frame. The frame-start phase `φ1` is identical on both channels and cancels on subtraction — phase error no longer grows with harmonic order (a 7.2° start jitter would become 65° at h = 9 if measured in separate frames).

### 3. Whole-Cycle Adaptive Gear Shifting (`dft.c` — `dft_pick_sample_div` / `dft_pick_n_samples`)
- Samples must cover an integer number of signal cycles or spectral leakage makes readings swing wildly (measured: N = 2048 vs N = 2050 changed amplitude by nearly 30%).
- Firmware derives the sample divider from the fundamental: `div = round(50 MHz / (f1 × 10,000))`, `fs = 50 MHz / div`, then picks the whole-cycle frame length `N = round(fs / f1)` (≈ 10,000 samples/cycle, P = 1). Transparent to the user — only `FUND:n` is entered.

![Whole-Cycle Validation](docs/images/fig_whole-cycle-leakage.png)

### 4. Phase-Error Validation & Harmonic Measurement
![Phase Error Validation](docs/images/fig_phase-error.png)

**Measured 1 kHz square loopback (DDS → ADA-107 → ADC, whole-cycle frame N = 10000, fs = 10 MHz):**

| Harmonic | 1 | 3 | 5 | 7 | 9 |
|---|---|---|---|---|---|
| Measured (mV) | 1000 | **332** | **199** | **144** | **110** |
| Theory 1/h (mV) | 1000 | 333 | 200 | 143 | 111 |

- Odd-harmonic amplitude deviation **< 2%**; even harmonics ≈ 3 mV (quantization / power-rail noise floor — intentionally reported as-is to expose instrument noise floor).
- **THD = 42.8%** vs theoretical `√(1/9 + 1/25 + 1/49 + 1/81) ≈ 42.9%`.
- Square-wave harmonic relative phases: **0.0°, 179.4°, 0.6°, 179.1°, 0.9°** vs theory alternating 0°/180° — max deviation **0.9°**.

![Harmonics Result](docs/images/fig_harmonics-1khz-square.png)

> *Report §4.1 note: validation curves are computed from a float-equivalent numerical model of each RTL/firmware equation (cross-checked with on-board loopback measurements), so absolute values may vary slightly across boards while trends hold.*

### 5. ADC / DAC Interfaces & Custom UART
- **DAC clock inversion** (`dac_parallel_driver.v`): DAC updates on rising edge; FPGA drives its clock inverted so data changes on the rising edge and the DAC latches on the falling edge — 10 ns of setup margin against bus skew.
- **ADC capture** (`adc_parallel_capture.v` + `sample_offset_to_signed.v`): 2-stage synchronizers absorb board/cable delay uncertainty, 32-cycle power-up mask discards invalid pipeline outputs, then offset-binary → two's complement conversion.
- **Custom UART Avalon peripheral** (`uart_avalon.v`, 64-deep FWFT sync FIFOs for TX/RX, `BAUD_DIV = 434` at 115200 bit/s, `STATUS` / `TXCOUNT` / `RXCOUNT` registers).

### 6. Firmware Architecture — 4 Layers, Event Flags & Non-Blocking Measurement
- **Layers**: L0 register macros (`dds.h` / `dft.h`, mirroring RTL `localparam` tables) → L1 single-register drivers → L2 pure math (atan2, THD, scaling `V(mV) = A × 1000 / 110.4`, table-amplitude compensation 32768/32767) → L3 composite operations.
- **Doorbell event flags** with single consumer each (cleared on consumption); `main()`'s `while(1)` has four fixed non-blocking sections: *input layer → work layer → chaining rules → output layer*.
- **`meas_task()`**: a two-state non-blocking FSM (idle → wait `STATUS.done`), one step per loop iteration. An early blocking version froze serial/key response for seconds; the non-blocking version keeps all interfaces responsive during the 9-frame measurement.
- **Safety rules**: fundamental < 20 mV → "no signal"; harmonic < 5 mV → phase `----`; harmonic frequency > fs/2 → `>FS/2` (never reports aliased values); no `printf/sprintf` — custom `u32_to_str` keeps the binary inside 64 KB RAM.
- **Built-in self-test `dft_selftest`**: injects a 400-code cosine at bin 10 (`DFT_REG_SAMPLE` digital injection port), expects 392–408 codes and ±1° channel phase difference.

## 🖥️ Serial Protocol & Keys

| Command | Range / Values | Function |
|---|---|---|
| `WAVE:SINE\|SQUARE\|TRIANGLE\|SAWTOOTH` | 4 waveform names | Set DDS waveform |
| `FREQ:n` | 0–5,000,000 | Set DDS output frequency (Hz) |
| `AMP:n` | 0–100 | Set output amplitude (%) |
| `FUND:n` | 1–100,000 | Set fundamental frequency for harmonic analysis (Hz) |
| `ADC:ONCE` | — | Single harmonic measurement |
| `ADC:START` / `ADC:STOP` | — | Continuous measurement on / finish current round & stop |
| Any invalid command | — | `STATE:ERR!` (all commands uppercase, one per line, CR-terminated) |

**Keys**: `KEY3` cycles selected item (frequency / waveform / amplitude), `KEY2` increases, `KEY1` decreases, `KEY0` cycles step size (1 Hz, 10 Hz, 100 Hz, 1 kHz, 10 kHz, 100 kHz). **LCD1602** shows `WAVE / FREQ / AMP / SEL` (e.g. `SINE 100000 / AMP:100% / SEL:WAV`).

## 📂 Repository Layout

```
sopc-dds-analyzer/
├── fpga/                                  # Quartus II 13.0 project (open sopc_dds.qpf)
│   ├── sopc_dds.qpf / sopc_dds.qsf        # Device EP4CE115F29C7, pin assignments for DE2-115 (SignalTap lines removed)
│   ├── dds_avalon_hw.tcl                  # Qsys component descriptor: custom DDS Avalon-MM peripheral
│   ├── src/                               # 24 custom Verilog modules (≈1,825 lines) + HEX lookup tables
│   │   ├── dds_sopc_top.v                 # Board-level top wrapper (ADC capture → offset→signed → Nios system → DAC driver)
│   │   ├── dds_phase_accumulator.v / dds_waveform_gen.v / dds_sine_rom.v / dds_amp_scale.v / dds_core.v / dds_avalon.v
│   │   ├── dft_single_bin.v / dft_avalon.v
│   │   ├── fft_engine_radix2.v / fft_avalon.v          # Backup 1024-pt radix-2 FFT engine (not in main path)
│   │   ├── uart_avalon.v / uart_rx*.v / uart_tx*.v / sync_fifo_fwft.v
│   │   └── adc_parallel_capture.v / sample_offset_to_signed.v / dac_parallel_driver.v / sig_sync.v / edge_detect.v / sync_rom.v / square_gen.v
│   ├── nios_dds/
│   │   ├── nios_dds.qsys                  # Qsys system: Nios II/e + 64 KB RAM + custom IPs + LCD/key/sysid/jtag_uart
│   │   ├── dft_avalon_hw.tcl / fft_avalon_hw.tcl / uart_avalon_hw.tcl   # Qsys IP descriptors (reference ../src RTL)
│   │   └── software/mcu_code/             # Nios II application (C, ≈1,123 lines): main.c, dds.c/.h, dft.c/.h, cmd.c/.h,
│   │                                      #   key.c/.h, ui.c/.h, lcd1602.c/.h, uart.h, app.h, mem_init/
│   └── *.hex / *.mif                      # Nios RAM init images (firmware image for standalone EPCS boot)
└── docs/
    ├── design-report.pdf / .docx          # 19-page design report (schemes, math, implementation, validation, 4 case studies)
    ├── notes-sopc-dds-practice.docx       # 10-chapter SOPC practical notes (Qsys workflow, Component Editor, SignalTap, UART debug, JIC flashing)
    ├── notes-sopc-custom-peripheral-methodology.docx   # How to wrap arbitrary RTL as Avalon-MM peripherals (register map methodology)
    ├── guide-de2-115-fpga.docx            # DE2-115 getting-started guide
    ├── reports/fitter-summary.txt, timequest-summary.txt   # Quartus compile result summaries
    └── images/                            # 9 report figures, demo GIFs, harmonic report screenshot
```

### Report Figures (drawn for the design report)

| DDS Datapath | Dual-Bin DFT Engine |
|---|---|
| ![DDS Datapath](docs/images/fig_dds-datapath.png) | ![DFT Engine](docs/images/fig_dft-engine.png) |

| Frame FSM & Snapshot | 9-Point Sequential Measurement FSM |
|---|---|
| ![Frame FSM](docs/images/fig_frame-fsm-snapshot.png) | ![Measurement FSM](docs/images/fig_measurement-fsm.png) |

## 🛠️ Building & Flashing (Quartus II 13.0 SP1 + Qsys + Nios II EDS 13.0)

1. **Open hardware project**: launch Quartus II 13.0 and open `fpga/sopc_dds.qpf` (device EP4CE115F29C7, all DE2-115 pin assignments are already in `sopc_dds.qsf`, top-level entity `dds_sopc_top` in `src/dds_sopc_top.v`).
2. **Regenerate the Qsys system**: open `fpga/nios_dds/nios_dds.qsys` in Qsys. Generated outputs are intentionally excluded from Git; click **Generate HDL** — output goes to `nios_dds/nios_dds/synthesis/`, which matches `QIP_FILE` referenced by the QSF. Custom components (`dds_avalon`, `dft_avalon`, `fft_avalon`, `uart_avalon`) are defined by the `*_hw.tcl` files; if Qsys reports *Component not found*, add `fpga` and `fpga/nios_dds` to the IP search path (Tools → Options → IP Search Path). The descriptors reference RTL via relative `src/` / `../src/` paths.
3. **Compile** with Quartus (full compilation → `sopc_dds.sof`). Note: the original 613 MB SignalTap `.stp` file and its QSF settings were removed from this repository to keep it lean; you can re-add your own SignalTap file if needed.
4. **Build Nios II software**: the BSP (`mcu_code_bsp`) and `.sopcinfo` are generated artifacts (excluded). After Qsys Generate, create a Nios II BSP project from `nios_dds.sopcinfo`, then build the application `fpga/nios_dds/software/mcu_code` in Nios II EDS. To embed firmware into on-chip RAM for standalone EPCS boot, run `mem_init_generate` and follow the JIC flow in `docs/notes-sopc-dds-practice.docx` chapter 8.
5. **Program the board**:
   - **JTAG `.sof`** — instant run (rented: lost on power cycle);
   - **`output_file.jic`** — program EPCS64 for power-on standalone boot (bought: persistent).
   - Prebuilt `.sof` and `.jic` are attached to **[Releases](https://github.com/cw-logic/sopc-dds-analyzer/releases)**.

## 📚 Documentation Included

- **Design Report (19 pages, Chinese)** — scheme trade-offs (DFT vs FFT, dual-bin same-frame architecture, 42-bit budget, whole-cycle gear shifting), system implementation, validation curves, and a candid post-mortem of four key problems: waveform-switch glitch, amplitude-scaling offset, phase repeatability failure, and ±30% frame-length leakage error.
- **SOPC Practice Notes (10 chapters)** — DE2-115 + Quartus II 13.0 + Nios II/e field notes: Qsys "four-step rule", Component Editor pitfalls, SignalTap configuration, UART byte-shift/`&&`-vs-`&` debugging, memory overflow from `printf`, and JIC firmware固化.
- **Custom Peripheral Methodology** — general methodology for turning any RTL module into an Avalon-MM memory-mapped peripheral.

## 👤 Contributions & Credits

- **Caiwei Zhao (赵才威)** — Independent design and implementation (sole author): system architecture & scheme selection, custom Avalon-MM RTL peripherals (DDS pipeline, dual-bin DFT, radix-2 FFT backup, UART with FIFO), Nios II C firmware (4-layer architecture, non-blocking 9-point measurement FSM, serial protocol), whole-cycle adaptive gear-shifting algorithm, AD/DA interface timing design, and the complete design report & technical notes.

## 📄 License & Third-Party Notices

- All custom RTL, Qsys IP descriptors, Nios II firmware, and original documentation are released under the **MIT License** (see [`LICENSE`](LICENSE)).
- **Altera Quartus II / Qsys / Nios II / MegaCore** are trademarks of Altera Corporation (Intel). The included `.qpf/.qsf/.qsys` files and generated-file placeholders remain subject to the Quartus license terms.
- **Terasic DE2-115** board documentation is not redistributed here; refer to the official Terasic DE2-115 pages. The ADA-107 AD/DA daughter card is external hardware.
