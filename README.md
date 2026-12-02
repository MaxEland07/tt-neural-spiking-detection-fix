# Real-Time Neural Spike Detector ASIC

> **This copy registers the spike output.** In the [original design](https://github.com/rs2387/tt-neural-spiking-detection) by Ryan John Sabra and Marcus Ho, `uo_out[0]` came straight from the comparator, so it could glitch while each new sample settled, and each event lasted about 20 ns. Here it comes from a flip-flop and every event is a clean **800 ns (16-clock) pulse**. Detection is unchanged: the same 24 events on the test recording.

**UniChip Competition · Tiny Tapeout GF180 · 1 × 1 tile**  
**Authors:** Ryan John Sabra and Marcus Ho  
**Top-level Verilog module:** `tt_um_rs2387_project`

## What this copy changes: before and after

Both designs were run as routed gate-level netlists on the full 20,000-sample recording, with each gate given its delay at three process corners, and every edge on the spike pin was logged.

![The spike pin before and after at the slow corner: the original gives a 19 ns pulse on a real spike and 1.4 ns false pulses on a sample with no spike; the fixed design gives one 800 ns pulse and nothing on the quiet sample](docs/images/spike_pin_before_after.png)

![Before and after summary: rising edges over the recording, events caught by a polling microcontroller, and setup slack at 20 MHz](docs/images/spike_pin_scorecard.png)

| | Original | This copy |
| --- | ---: | ---: |
| Spikes detected | 24 | 24 (same samples) |
| Rising edges on `uo_out[0]` (typical / slow / fast corner) | 2,766 / 2,367 / 1,285 | **24 / 24 / 24** |
| False pulses | 1,261 – 2,742 | **0** |
| Width of a real event pulse | ≈ 19 – 23 ns | **800 ns** |
| Worst setup slack, slow corner (125 °C, 3.0 V) | **−4.99 ns (fails)** | +1.96 ns |
| Tile utilisation | 35.8% | 37.0% |

Why the registered output is better:

1. **No false events.** In the original, the comparator drives the pin directly. When each new ADC word arrives, the subtraction settles bit by bit and can briefly read as below −143, so about 12% of samples produced a 1–2 ns glitch with no spike present. A microcontroller on an edge interrupt would count about 100 times more events than really happened. A flip-flop only changes on a clock edge after the logic has settled, so it cannot glitch.
2. **Every event can be caught.** A 20 ns pulse is missed most of the time by a microcontroller that reads the pin. An 800 ns pulse is caught every time by anything reading the pin at 1.25 MHz or faster.
3. **It meets timing.** The original's failing path ended at the spike pin. With a register in front of the pin, every corner passes.

Detection is not changed: the same spikes are found and missed. The new pulse starts one clock (50 ns) later than the original's. The glitch counts come from a gate-level simulation with approximate per-gate delays, so real silicon will give different numbers, but a comparator driving a pin glitches and a flip-flop does not. The polling curve is calculated from pulse width and read rate.

## Final result

![Final detector at the -143 ADC threshold: Channel 2 waveform with detected events, high-confidence matches and missed reference spikes](docs/images/final_ema_143_result.png)

The completed design detects extracellular neural spike events using a **signed 16-bit input from an external SPI ADC**, a **single exponential moving average (EMA)** and a **negative-only, fixed threshold of −143 ADC counts**. A rising-edge filter outputs one digital event pulse when the threshold condition first becomes true.

| Metric on the 2-second test recording | Final result |
| --- | ---: |
| **High-confidence spike recall** | **89.5% (17 / 19)** |
| **Precision, excluding moderate-associated ambiguous outputs** | **81.0% (17 / 21 scored pulses)** |
| **F1 / recall-weighted F2** | **0.850 / 0.876** |
| Missed high-confidence reference events | 2 |
| Total event output pulses | 24 |
| Pulses matching high-confidence references | 17 |
| Pulses near moderate-confidence annotations (excluded from scoring) | 3 |
| Other unmatched pulses | 4 |
| **Detection threshold** | **`sample - ema < -143`** |
| **ADC-ready to digital detection** | **≈ 0.95 µs at 20 MHz** (simulated), excluding ADC acquisition and conversion |

The latency figure describes the **digital interface and detection path after the ADC indicates that a conversion is ready**; it is not the ADC's sampling or conversion time. At 20 MHz, the 16-bit SPI read takes approximately 0.8 µs, followed by the comparison and one register stage before the output pin. The sub-microsecond estimate depends on the external ADC's SPI timing and physical timing closure.

**Benchmark scope:** The 19 high-confidence spike timestamps were independently annotated from Channel 1. The ASIC itself receives **only Channel 2**. The three outputs near moderate-confidence annotations are not treated as confirmed false detections; if all 24 output pulses are included in the precision denominator, precision is **70.8% (17/24)**. These figures describe agreement with this finite reference, not exhaustive accuracy across all neural activity.

### Every detection on the test recording

These plots come from a bit-exact Python model of the RTL, which gives the same 24 events as the cocotb test.

![The 2-second Channel 2 recording with all 24 detections marked by whether they match a reference spike, and the sample-minus-average signal against the −143 threshold](docs/images/detections_overview.png)

![Each of the 24 detections and the 2 missed reference spikes, zoomed to 2 ms before and 4 ms after](docs/images/detections_zoomed.png)

Two of the unmatched events (#8 at 0.8192 s and #14 at 1.2288 s) are sudden baseline drops of about 400 counts rather than spikes: the average is slow to follow, so the drop crosses the threshold. #15 fires while the average is still catching up after #14. #20 and #21 are one spike counted twice: the signal drifts past the threshold 1 ms before the real spike. The two missed spikes only reach 84 and 114 counts below the average.

## How did we get there though?

The initial implementation combined an EMA with a **bipolar ±150 ADC threshold**. It produced 21 output events on a 20,000-sample extracellular recording, but a plausible-looking count is not a reliable accuracy measure: some neural spikes may be missed, and a negative trough followed by a positive rebound can cause separate positive and negative threshold crossings.

We therefore extended the evaluation by constructing a **timestamped reference from a separate, synchronously recorded extracellular channel**. We annotated the negative troughs of spike-shaped waveforms and classified **30 candidate events** as **19 high-confidence** or **11 moderate-confidence**. Comparing the detector's actual rising-edge pulses against these timestamps revealed which high-confidence events were detected and missed.

We tested fixed EMA thresholds and a noise-adaptive running-MAD threshold, with identical event-matching rules. The final design uses the **negative-only fixed EMA threshold at −143 ADC**: it is hardware-efficient and gave the best practical balance of high-confidence recall and unwanted outputs in this evaluation. The final chip also uses **SPI input** instead of the original direct parallel sample bus.

## 1. Hardware architecture

The detector is a compact **digital** design. It does not contain an analogue front end or ADC; a separate ADC supplies signed 16-bit samples. Four synthesizable Verilog modules form the signal path:

```text
External 16-bit ADC
   │ MISO + ADC-ready
   ▼
spi_interface                 16-bit, MSB-first, SPI Mode 0
   │ raw_sample[15:0], sample_valid
   ├──────────────────────────────────────────┐
   ▼                                          │
exponential_moving_average                   │
   │ ema[15:0]                                │
   └──────────────────────────┐               │
                              ▼               ▼
                         spike_detector (sample - EMA < -143)
                              │ raw_spike
                              ▼
                         rising-edge filter
                              │
                              ▼
                    800 ns pulse register
                              │
                              ▼
                       uo_out[0]: spike_out
```

### Signed EMA baseline filter

The EMA follows slow changes in signal baseline without a general-purpose multiplier. Its smoothing factor is **α = 1/16**:

$$
E[n] \approx E[n-1] + \frac{x[n] - E[n-1]}{16}.
$$

`exponential_moving_average.v` uses a **20-bit signed accumulator with four fractional bits**, initialised from the first valid sample and updated on subsequent valid samples:

```verilog
wire signed [19:0] sample_extended = {{4{sample[15]}}, sample};

ema_accumulator <= ema_accumulator
                 - (ema_accumulator >>> 4)
                 + sample_extended;

assign ema = ema_accumulator[19:4];
```

The arithmetic right shift (`>>>`) preserves the sign. The baseline is stored between samples so the detector can use the previous EMA state for each newly received sample.

### Negative-only spike comparator

The detector computes a 17-bit signed difference to avoid truncating the subtraction of two signed 16-bit values:

```verilog
wire signed [16:0] difference;
assign difference = $signed(sample) - $signed(ema);
assign raw_spike = (difference < -17'sd143);
```

The comparator focuses on **negative-going extracellular spikes** and does not independently flag the positive rebound. The threshold is **fixed**; the final RTL does not include the tested MAD noise estimator.

### Rising-edge event output

A new event is emitted when `raw_spike` transitions from `0` to `1` at a valid sample. Consecutive above-threshold samples therefore do not each create a new pulse.

```verilog
always @(posedge clk) begin
    if (!rst_n)
        previous_raw_spike <= 1'b0;
    else if (ena && ema_valid && sample_valid)
        previous_raw_spike <= raw_spike;
end

assign filtered_spike = raw_spike && !previous_raw_spike &&
                        ena && ema_valid && sample_valid;
```

The SPI receiver asserts `sample_valid` at a falling edge; the previous-spike register updates on the following rising edge. `filtered_spike` is therefore only valid for half a clock, so it is not sent to the pin directly: it starts a 16-clock (800 ns) pulse on the `spike_out` register, which drives `uo_out[0]`. There is no refractory period or software-style event grouping inside the ASIC.

![Rising-edge pulse behaviour](docs/images/rising_edge_output_zoom.png)

### SPI interface and Tiny Tapeout pinout

The final `spi_interface.v` accepts **16-bit, MSB-first SPI Mode 0** words, controlled by an active-low chip-select. It synchronises the ADC-ready input, shifts the serial data into a signed sample, and issues a `sample_valid` strobe for the completed word. The digital SPI interface replaces the original parallel neural-sample input pins.

| Signal | Direction | Function |
| --- | --- | --- |
| `clk` | Input | System clock, configured for **20 MHz** |
| `rst_n` | Input | Active-low reset |
| `ena` | Input | Design enable |
| `ui_in[0]` | Input | ADC SPI MISO |
| `ui_in[1]` | Input | ADC data-ready, rising-edge indication |
| `uo_out[0]` | Output | Digital spike event, 800 ns high pulse (`spike_out`) |
| `uo_out[1]` | Output | SPI SCLK |
| `uo_out[2]` | Output | SPI CS, active low |
| `uo_out[3]` | Output | SPI MOSI, tied low |
| `ui_in[7:2]`, `uio_in[7:0]` | Input | Unused |
| `uo_out[7:4]`, `uio_out[7:0]`, `uio_oe[7:0]` | Output | Tied low |

The external ADC must be compatible with the receiver's data-ready signalling, serial word length, bit order, SPI clock timing and voltage interface.

## 2. Neural recording and reference

We tested the detector using **CRCNS HC-1**, recording **`d533101`** from experiment **`d5331`**, at **10 kHz**. The benchmark uses **20,000 time-aligned samples (2 seconds)**.

- **Channel 2:** Input extracellular waveform processed by the detector.
- **Channel 1:** Separate extracellular recording used offline to identify reference spike timestamps.
- **Reference CSV:** Contains event timestamps, amplitudes, template scores and confidence labels; it is not a chip input.

The reference contains **19 high-confidence** and **11 moderate-confidence** candidate events. We chose the **high-confidence subset** for the final headline benchmark because the weaker annotations are less certain. Their timestamps are still useful when interpreting detections not counted as high-confidence true positives.

### Reference waveforms

**Channel 1 reference times**

![Channel 1 with the 19 high-confidence reference spike timestamps](docs/images/channel_1_overview.png)

**Individual high-confidence events on Channel 1**

![Nineteen individual high-confidence Channel 1 event waveforms](docs/images/channel_1_events_0001.png)

**The same reference times on the Channel 2 detector input**

![Channel 2 with corresponding reference timestamps](docs/images/channel_2_overview.png)

**Individual Channel 2 signal windows**

![Channel 2 windows aligned to the reference spikes](docs/images/channel_2_events_0001.png)

The channels record different extracellular waveforms. Their event timings can agree even when their local amplitudes and baselines differ.

## 3. Evaluation method

For each accepted sample, the Python reference model applies the **signed fixed-point EMA and the comparator's pre-update EMA state**. Its output is subjected to the **same 0→1 rising-edge condition as the RTL**. There is no extra merging, minimum-distance filter or refractory suppression.

Each detected pulse is paired **one-to-one** with a reference event within **±1 ms (10 samples)**. We report:

- **True positives (TP):** Detected pulses matching a high-confidence reference.
- **False negatives (FN):** High-confidence reference events without a match.
- **Moderate-associated outputs:** Detections near the excluded moderate annotations, marked ambiguous rather than scored as false.
- **Other unmatched outputs (FP for the high-confidence benchmark):** Remaining detections without a reference association.

$$
\mathrm{Recall}=\frac{TP}{TP+FN}, \qquad
\mathrm{Precision}=\frac{TP}{TP+FP}
$$

$$
F_1=\frac{2TP}{2TP+FP+FN}, \qquad
F_2=\frac{5TP}{5TP+4FN+FP}
$$

We prioritised **recall** while limiting unmatched outputs. F2 gives recall greater weight than precision. Overall sample accuracy is not the main score because the vast majority of time samples contain no reference spike.

### Final event-level results and alternatives

| Detector | Pulses | Matched high / 19 | Missed high | Near moderate | Other unmatched | High recall | Scored precision |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Original EMA, bipolar ±150 | 21 | 15 | 4 | 2 | 4 | 78.9% | 78.9% |
| EMA, negative-only −147 | 21 | 16 | 3 | 3 | 2 | 84.2% | 88.9% |
| **Final EMA, negative-only −143** | **24** | **17** | **2** | **3** | **4** | **89.5%** | **81.0%** |
| Running MAD, negative-only k = 3.835 | 22 | 15 | 4 | 2 | 5 | 78.9% | 75.0% |
| Running MAD, negative-only k = 2.660 | 78 | 18 | 1 | 8 | 52 | 94.7% | 25.7% |

![High-confidence waveform comparison across fixed EMA and running MAD](docs/images/high_confidence_detector_comparison.png)

**Including the 11 moderate-confidence candidates** changes the denominator. For the same −143 threshold, the detector matches **20/30 = 66.7%** of all candidate annotations, versus **17/19 = 89.5%** of the high-confidence subset. This is why the published result is explicitly **high-confidence detection**, rather than a claim of complete detection of all extracellular spikes.

### ROC curves

ROC curves show **true-positive rate versus false-positive rate** as the decision threshold varies. For the fixed EMA detector, the threshold is an ADC amplitude. For the running-MAD alternative, the threshold is a multiple of the current estimated noise level.

![ROC comparison of fixed negative-only EMA and negative-only running MAD](docs/images/high_confidence_roc_comparison.png)

| Algorithm | Window ROC AUC | Selected threshold | Window TPR | Window FPR |
| --- | ---: | --- | ---: | ---: |
| **Fixed EMA, negative-only** | **0.992** | **143 ADC** | **17/19 = 89.5%** | **2/886 = 0.23%** |
| Running MAD, negative-only | 0.983 | k = 3.835 | 15/19 = 78.9% | 4/886 = 0.45% |

For these curves, **19 high-confidence event windows** and **886 non-overlapping background windows** were scored with a ±1 ms matching window. Moderate annotations and the MAD warm-up region were excluded from background scoring. **ROC false positives count background windows, not individual output pulses**, so window-level AUC is a different statistic from event-level precision.

**Individual ROC plots:**

![Fixed EMA ROC](docs/images/fixed_ema_roc.png)

![Running MAD ROC](docs/images/running_mad_roc.png)

## 4. Dynamic MAD comparison

To study a threshold that adapts to changing noise, we tested a causal **median absolute deviation (MAD)** estimator on the EMA high-pass signal:

$$
h[n] = x[n] - E[n], \qquad m[n] = \mathrm{median}(h_{\mathrm{past}})
$$

$$
\mathrm{MAD}[n] = \mathrm{median}\left( |h_{\mathrm{past}} - m[n]| \right)
$$

$$
\widehat{\sigma}[n] = \frac{\mathrm{MAD}[n]}{0.67448975}, \qquad T[n] = k\widehat{\sigma}[n]
$$

For a Gaussian background, the constant **0.67448975** is the median of the absolute value of a standard normal variable. The software experiment used the **previous 512 samples**, recalculating the estimate for every new sample after a **128-sample warm-up**. This was a tested alternative, **not part of the final ASIC**.

Running MAD can adapt its threshold to changing noise, but exact rolling medians require substantially more state and sorting/comparison resources than a fixed threshold. On the high-confidence benchmark, the simpler −143 EMA design provided a better balance of recall, precision, and hardware cost.

## 5. Fabrication configuration and repository

The completed RTL targets a **1×1 Tiny Tapeout tile using the GF180 process**. The project metadata and synthesis configuration specify:

| Setting | Value |
| --- | --- |
| Top module | `tt_um_rs2387_project` |
| Technology | GF180 (Tiny Tapeout `gf180mcuD` flow) |
| Tile size | `1x1` |
| System clock | `20,000,000 Hz` |
| Physical timing constraint | `CLOCK_PERIOD = 50 ns` |
| Project source list | All four RTL modules below |

The four files listed in `info.yaml` and `test/Makefile` are:

```text
src/exponential_moving_average.v
src/spi_interface.v
src/spike_detector.v
src/tt_um_rs2387_project.v
```

### Repository layout

```text
tt-neural-spiking-detection/
├── .devcontainer/
├── .github/workflows/         # RTL tests, GDS, precheck and gate-level tests
├── .vscode/
├── docs/
│   ├── images/                # README plots and reference illustrations
│   ├── info.md
│   ├── get_samples.py
│   ├── plot_hc1_data.py
│   ├── vcd_plotter.py
│   ├── tt_um_rs2387_project_tb.v
│   └── python_testing_and_results.zip
├── src/
│   ├── config.json
│   ├── exponential_moving_average.v
│   ├── spi_interface.v
│   ├── spike_detector.v
│   └── tt_um_rs2387_project.v
├── test/
│   ├── Makefile
│   ├── tb.v
│   ├── test.py
│   └── requirements.txt
├── info.yaml
├── LICENSE
└── README.md
```

### Build and verification flow

Tiny Tapeout's GitHub Actions workflow reads `info.yaml`, synthesizes and places/routes the digital RTL, and runs its **GDS/precheck** and **gate-level test** stages. The simulation entry point is `test/Makefile`; the physical-design configuration is `src/config.json`.

For local Cocotb tests in an environment with Icarus Verilog and the test requirements installed:

```bash
cd test
pip install -r requirements.txt
make
```

The fabrication deliverable is created by the repository's `.github/workflows/gds.yaml` workflow. **A passing GDS build and Tiny Tapeout precheck are the manufacturing acceptance criteria**; this README documents the design and benchmark rather than constituting a fabrication sign-off itself.

## 6. Conclusion

The finished design is an **SPI-connected, real-time digital neural spike detector** using a signed multiplier-free EMA, a **−143 ADC negative-only comparator**, and a rising-edge event output. On the selected two-second extracellular recording, it identifies **17 of 19 high-confidence annotated spikes**, with **24 output pulses** and **81.0% scored precision** when ambiguous moderate-associated outputs are excluded. The 20 MHz SPI/logic path is designed for **sub-microsecond nominal digital response after ADC-ready**, with no need to transmit the full neural waveform for external spike detection.

The reported performance is specific to this recording, reference annotation and ±1 ms matching rule; it does not establish exhaustive biological, clinical or fabricated-silicon performance.

**License:** Apache-2.0.
