# Real-Time Neural Spike Detector ASIC

**UniChip Competition · Tiny Tapeout GF180 · 1 × 1 tile**  
**Top-level module:** `tt_um_rs2387_project`  
**Authors:** Ryan John Sabra and Marcus Ho

A compact digital ASIC for detecting extracellular neural spikes as samples arrive from an external 16-bit ADC. The completed design uses an **SPI receiver**, a **signed exponential moving average (EMA)** to track the signal baseline, a **fixed negative-spike threshold**, and a **rising-edge filter** to turn threshold crossings into digital event flags.

## Final result

![Final fixed-EMA detector at the finished -143 ADC threshold, showing detected spikes, matched high-confidence references and missed references](docs/images/final_ema_143_result.png)

The finished detector uses a **single EMA with alpha = 1/16** and reports a spike when the signed difference between the incoming sample and EMA baseline is **less than −143 ADC counts**:

```text
raw_spike = (sample - ema < -143)
```

On **20,000 samples (2 seconds at 10 kHz)** of real extracellular recording data, evaluated against **19 high-confidence reference spike events**, the final detector achieved:

| Final measurement | Result |
| --- | ---: |
| **High-confidence spikes detected** | **17 / 19** |
| **High-confidence recall** | **89.5%** |
| High-confidence spikes missed | 2 |
| Total rising-edge output pulses | 24 |
| Outputs matching high-confidence references | 17 |
| Outputs near excluded moderate-confidence annotations | 3 |
| Other outputs unmatched to annotated spikes | 4 |
| **Precision (excluding ambiguous moderate-associated outputs)** | **81.0%** |
| **F1 score / recall-weighted F2 score** | **0.850 / 0.876** |
| **Digital latency from new ADC sample to spike-detected output** | **< 1 µs** |

**These are results for the 19 high-confidence annotated events—not a claim that the chip detects every biological spike.** The three outputs near moderate-confidence annotations are excluded from precision scoring rather than automatically classified as false positives. If those three are instead counted as unmatched, precision is **17/24 = 70.8%**.

This is the **finished detector**. It is a **fixed-threshold EMA design**, not the dynamic MAD alternative. We explored both approaches during testing, but the final hardware choice was the simpler **negative-only EMA detector with threshold −143 ADC counts**, because it gave the strongest practical balance between **high recall, reasonable precision, low hardware complexity and fast response time**.

## How did we get there though?

At first, the project was evaluated mainly by plotting the neural signal and counting spike flags. A single EMA with a bipolar threshold of ±150 produced **21 output pulses**, which looked plausible on a two-second waveform—but **21 detections alone did not tell us which real spikes had been found or missed**. In particular, a negative spike and its positive rebound could each cross a bipolar threshold and be reported separately.

To measure performance properly, we created a **timestamped reference** from a separate, simultaneously recorded extracellular channel. We inspected individual waveforms, identified the **negative trough of each spike-shaped event**, and assigned a confidence label. This produced **30 candidate events: 19 high-confidence and 11 moderate-confidence**.

That better reference exposed a central lesson: **counting spikes and measuring spike-detection accuracy are not the same thing**. We therefore compared actual rising-edge output pulses against the reference timestamps, explored fixed and dynamic threshold strategies, and chose the final negative-only EMA detector. The rest of this README explains the hardware, experiments and results.

## 1. What the chip does

Extracellular electrodes measure small voltage fluctuations caused by nearby neuronal activity. A raw recording contains slow changes in its baseline as well as fast spike-shaped transients. Instead of sending every sample to a processor for detection, the ASIC performs a simple local operation and outputs a **spike-event flag**.

The design is intended as a building block for multichannel neural acquisition, brain–computer interfaces and closed-loop neuroscience systems. It does **not** contain an analogue-to-digital converter or attempt to identify the neuron that produced a spike; an external ADC supplies the digital samples.

### Final signal-processing pipeline

```text
External ADC: signed 16-bit sample
          |
          | MISO + ADC-ready
          v
+---------------------------+
| spi_interface             | <-- SPI Mode 0, 16 bits, MSB first
+---------------------------+
          | raw_sample[15:0]
          | sample_valid
          +------------------------+
          |                        |
          v                        |
+---------------------------+      |
| exponential_moving_average|      |  signed EMA, alpha = 1/16
+---------------------------+      |
          | ema[15:0]              |
          +------------------------+
          v
+---------------------------+
| spike_detector            |
| difference = sample - ema |
| raw_spike = difference    |
|             < -143        |
+---------------------------+
          |
          v
+---------------------------+
| Rising-edge pulse filter  |
| 0 -> 1 threshold crossing |
+---------------------------+
          |
          v
uo_out[0] = filtered_spike
```

### Pinout

| Tiny Tapeout signal | Direction | Function |
| --- | --- | --- |
| `clk` | Input | System clock (40 MHz specified in `info.yaml`) |
| `rst_n` | Input | Active-low reset |
| `ena` | Input | Design enable |
| `ui_in[0]` | Input | SPI `MISO` |
| `ui_in[1]` | Input | ADC data-ready signal |
| `ui_in[7:2]` | Input | Unused |
| `uio_in[7:0]` | Input | Unused |
| `uo_out[0]` | Output | `filtered_spike` event flag |
| `uo_out[1]` | Output | SPI `SCLK` |
| `uo_out[2]` | Output | SPI chip-select `CS` (active low) |
| `uo_out[3]` | Output | SPI `MOSI` (driven low) |
| `uo_out[7:4]` | Output | Tied low |
| `uio_out[7:0]`, `uio_oe[7:0]` | Output | Tied low; bidirectional pins are inputs |

### Four RTL modules

**`src/spi_interface.v` — Serial sample acquisition.** Receives 16-bit, MSB-first ADC words in SPI Mode 0. It synchronises the ADC-ready signal, controls chip select, shifts in samples on rising clock edges, and asserts `sample_valid` when a complete word is available. The serial interface replaces the original direct parallel sample-pin input, allowing the chip to accept data from an external SPI ADC with fewer data pins. The external ADC must meet the chosen ready-signal polarity, bit order and SPI timing.

**`src/exponential_moving_average.v` — Signed baseline estimation.** Maintains a 20-bit signed accumulator with four fractional bits. The EMA updates once per valid sample using shift-and-add arithmetic:

$$
E[n] \approx E[n-1] + \frac{x[n]-E[n-1]}{16}.
$$

```verilog
wire signed [19:0] sample_extended = {{4{sample[15]}}, sample};

ema_accumulator <= ema_accumulator
                 - (ema_accumulator >>> 4)
                 + sample_extended;

assign ema = ema_accumulator[19:4];
```

On the first accepted sample, the accumulator is initialised to that sample shifted left by four bits. Arithmetic right shifting (`>>>`) and sign extension allow signed 16-bit samples to be processed correctly. This avoids general-purpose multipliers.

**`src/spike_detector.v` — Combinational spike comparison.** Subtracts the 16-bit signed EMA estimate from the 16-bit signed input using a **17-bit signed difference**, then applies the final negative-only criterion:

```verilog
wire signed [16:0] difference;
assign difference = $signed(sample) - $signed(ema);
assign raw_spike = (difference < -17'sd143);
```

The negative-only comparison targets the trough of a typical negative-first extracellular spike. It does not independently trigger on the positive rebound. The final threshold is **fixed at 143 ADC counts below the baseline**; a running MAD circuit is **not** in the final RTL.

**`src/tt_um_rs2387_project.v` — Integration and event output.** Connects SPI acquisition, EMA, detection and the existing rising-edge filter:

```verilog
always @(posedge clk) begin
    if (!rst_n)
        previous_raw_spike <= 1'b0;
    else if (ena && ema_valid && sample_valid)
        previous_raw_spike <= raw_spike;
end

assign filtered_spike = raw_spike && !previous_raw_spike &&
                        ena && ema_valid && sample_valid;

assign uo_out = {4'b0000, spi_mosi, spi_cs, spi_sclk, filtered_spike};
```

`raw_spike` can stay high over consecutive qualifying samples; `filtered_spike` goes high at a **new 0 → 1 crossing**. This is not a refractory timer: if the signal falls back below threshold and crosses again, another pulse is possible. In the SPI design, `sample_valid` is asserted on a falling clock edge and the previous-spike register is updated on the subsequent rising edge, making the event indication a **combinational, sample-valid-qualified pulse**, not a full-clock-cycle registered signal.

## 2. Recording and reference ground truth

We used the [CRCNS HC-1 dataset](https://crcns.org/data-sets/hc/hc-1), recording **`d533101`** from **`d5331`**, sampled at **10 kHz**. Two seconds of synchronised recording were used for this evaluation:

| Data | Purpose |
| --- | --- |
| **Channel 2** | Extracellular waveform supplied to the chip or software detector |
| **Channel 1** | Separate extracellular waveform used **offline** to annotate reference event times |
| `channel_1_spike_reference.csv` | Timestamped, confidence-labelled spike candidates derived from Channel 1 |

Channel 1 is **not supplied to the chip**; it provides reference timestamps for offline performance measurement. Events on Channel 2 without a Channel 1 match are labelled *unmatched detections*, not proven non-neural activity.

### How the reference was made

The reference-generation analysis identified sharp negative troughs with plausible subsequent positive rebounds, evaluated waveform/template strength, and recorded **one timestamp per event** to avoid counting the upward return as a second spike. The resulting CSV includes:

```csv
event_id,sample_index,time_seconds,adc_count,baseline_adc,negative_depth_adc,positive_rebound_adc,peak_to_peak_adc,template_score_sigma,confidence
1,528,0.052800000,1741,2036.00,295.00,291.00,586.00,14.90,high
```

The **30 annotated candidate events** were divided into **19 high-confidence** and **11 moderate-confidence** waveforms. We chose **high-confidence only** for the final headline benchmark because those events are the most reliable reference examples; the moderate ones are valuable context but less certain labels. The confidence categories belong to the *reference annotation*, not to the chip's 1-bit output.

### Seeing the reference across both channels

**Channel 1 — reference timestamps:**

![Channel 1 with 19 annotated high-confidence spike timestamps](docs/images/channel_1_overview.png)

**Channel 1 — individual high-confidence waveforms:**

![Individual high-confidence spike waveforms on Channel 1](docs/images/channel_1_events_0001.png)

**Channel 2 — corresponding times on the detector input:**

![Channel 2 with the same 19 reference timestamps](docs/images/channel_2_overview.png)

**Channel 2 — individual windows at those times:**

![Individual Channel 2 waveform windows at high-confidence reference times](docs/images/channel_2_events_0001.png)

The two channels measure different extracellular waveforms, so the exact waveform amplitude and shape need not be identical even when their event times align.

## 3. Testing method and metrics

For each valid Channel 2 sample, the software model performs the same signed fixed-point EMA arithmetic and threshold comparison as the intended final RTL. Only **actual rising-edge output pulses** are scored. There is **no extra software event merging or refractory suppression**.

A pulse is considered a **true positive (TP)** if it matches a high-confidence reference timestamp within **±1 ms** (**±10 samples at 10 kHz**). Matching is **one-to-one**: each output can match at most one reference, and each reference is matched at most once.

- **FN:** A high-confidence reference without a matching output.
- **Unmatched output:** A pulse without a high-confidence reference match.
- **Moderate-associated output:** A pulse within the allowed interval of an excluded moderate-confidence annotation. These are reported separately as **ambiguous**, rather than declared biologically false.
- **Scored FP:** A pulse matching neither a high-confidence nor a moderate-confidence reference.

We prioritise **recall** (finding reference spikes) while limiting **unmatched output pulses**, using **precision** and recall-weighted **F2** to compare settings:

$$
\mathrm{Recall}=\frac{TP}{TP+FN},\qquad
\mathrm{Precision}=\frac{TP}{TP+FP}
$$

$$
F_1=\frac{2TP}{2TP+FP+FN},\qquad
F_2=\frac{5TP}{5TP+4FN+FP}.
$$

Because the reference contains only 19 high-confidence spikes and is not an exhaustive biological annotation, **overall sample accuracy and ROC AUC alone would be misleading**: the large number of background samples can hide missed spikes or excessive duplicate output pulses. Event-level matches and the total pulse count are the main measures in this project.

### High-confidence-only results

| Detector / setting | Output pulses | High matches | Missed high | Near moderate | Other unmatched | High recall | Scored precision |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Original EMA, bipolar ±150 | 21 | 15/19 | 4 | 2 | 4 | 78.9% | 78.9% |
| EMA, negative-only −147 | 21 | 16/19 | 3 | 3 | **2** | 84.2% | **88.9%** |
| **Final EMA, negative-only −143** | **24** | **17/19** | **2** | **3** | **4** | **89.5%** | **81.0%** |
| Running MAD, negative-only k = 3.835 | 22 | 15/19 | 4 | 2 | 5 | 78.9% | 75.0% |
| Running MAD, negative-only k = 2.660 | 78 | 18/19 | 1 | 8 | 52 | 94.7% | 25.7% |

At **−143 ADC**, the 24 pulses break down as **17 high-confidence matches + 3 near moderate candidates + 4 other unmatched outputs**. This gives **17/19 = 89.5% recall** and **17/(17+4) = 81.0% ambiguity-aware precision**. If every unmatched-to-high pulse is counted as an FP, precision is instead **17/24 = 70.8%**. Neither convention implies that all unmatched extracellular events are biologically false spikes.

![High-confidence spike detection method comparison](docs/images/high_confidence_detector_comparison.png)

![High-confidence threshold and event-metric trade-offs](docs/images/high_confidence_threshold_tradeoff.png)

### What if moderate-confidence events are included?

The **same detector setting** appears less sensitive when less-certain moderate annotations are also required to count as positives:

| Detector / setting | High-confidence only | All 30 candidate annotations |
| --- | ---: | ---: |
| EMA, bipolar ±150 | 15/19 = 78.9% | 17/30 = 56.7% |
| **Final EMA, negative-only −143** | **17/19 = 89.5%** | **20/30 = 66.7%** |
| Running MAD, negative-only k = 3.835 | 15/19 = 78.9% | 17/30 = 56.7% |

For that reason, **the project's reported performance specifically concerns the 19 high-confidence reference events**. It does not claim reliable detection of all weaker or moderate-confidence waveforms.

## 4. Why we tested dynamic MAD—and why the final chip uses fixed EMA

A fixed threshold is simple, but its sensitivity can change if the background noise becomes louder or quieter. We also tested a causal **running median absolute deviation (MAD)** estimate of noise, using the same EMA-filtered signal:

$$
h[n]=x[n]-E[n]
$$

$$
m[n]=\mathrm{median}(h_{\mathrm{past}}),\qquad
MAD[n]=\mathrm{median}(|h_{\mathrm{past}}-m[n]|)
$$

$$
\widehat{\sigma}[n]=\frac{MAD[n]}{0.67448975},\qquad
T[n]=k\widehat{\sigma}[n].
$$

The **0.67448975** factor comes from the standard normal distribution: half of its probability lies between **−0.67449** and **+0.67449**, so for roughly Gaussian noise the MAD is about 0.67449 times the standard deviation. Dividing by that factor yields a robust estimate of the noise standard deviation.

The tested Python method calculated the median from a **causal 512-sample history** (after a 128-sample warm-up), updating the estimate for each incoming sample and sweeping the multiplier **k**. This is a **real-time-varying noise estimate** in software, not a fixed sigma predetermined from the whole recording.

Although it adapts to noise, the exact rolling median needs more memory and comparison logic than the fixed EMA comparator. On the high-confidence benchmark, increasing MAD sensitivity substantially increased unmatched pulses without offering a better overall trade-off than the final −143 ADC EMA setting. **MAD was evaluated as an alternative, not incorporated into the finished ASIC.**

## 5. Rising-edge output: an important distinction

The final detector generates a pulse on a new threshold crossing:

```text
raw_spike:       0 1 1 0 0 0 1 1 0
filtered_spike:  0 1 0 0 0 0 1 0 0
```

This prevents *consecutive above-threshold samples* from being reported repeatedly, but **does not merge distinct threshold-crossing runs**. All of the performance figures above count the actual rising-edge output pulses without a Python-only grouping step.

![Zoomed illustration of the real rising-edge output](docs/images/rising_edge_output_zoom.png)

## 6. Repository layout and verification

The layout below follows the actual [GitHub repository](https://github.com/rs2387/tt-neural-spiking-detection/tree/main) rather than adding folders such as `scripts/` or `evaluation/` that are not present in `main`.

```text
tt-neural-spiking-detection/
├── .devcontainer/
├── .github/
│   └── workflows/
├── .vscode/
├── docs/
│   ├── info.md
│   ├── one_ema_150thres_20000point.png
│   ├── spike_signal_20000point_dynamic_thres_double_ema.png
│   └── images/                       # Figures supplied with this README
├── src/
│   ├── config.json
│   ├── exponential_moving_average.v
│   ├── spike_detector.v
│   ├── spi_interface.v
│   └── tt_um_rs2387_project.v
├── test/
│   ├── Makefile
│   ├── tb.v
│   └── test.py
├── .gitignore
├── LICENSE
├── README.md
├── info.yaml
└── tt_instructions.md
```

The **four `src/*.v` modules** implement the intended hardware datapath. `test/tb.v`, `test/test.py` and `test/Makefile` are the repository's Tiny Tapeout/Cocotb simulation entry points; `src/config.json` and `info.yaml` hold the physical-design and project configuration. The additional figure files under `docs/images/` are included with this README package so their relative links work when it is copied into the repository.

The two-second spike-annotation and threshold comparisons were performed with separate Python analysis scripts and aligned CSV inputs. They measure sample-processing and output-event behaviour rather than a full analogue-electrode-to-silicon system. The repo's existing waveform figures also show early-stage 21-event EMA and 22-event double-EMA experiments, but their counts alone were **not** used as final detection-accuracy measurements.

## 7. Scope and conclusion

This is a **completed digital neural spike-detector design** with an SPI input interface, signed 16-bit EMA filtering, a negative-only fixed threshold of **−143 ADC counts**, and an event-based output. The evaluation's principal result is **17/19 high-confidence annotated extracellular spikes detected (89.5% recall)**, with **24 total pulses**, including **4 outputs unmatched to either confidence class**.

The performance applies to the specific two-second extracellular benchmark and its annotation convention. It does **not** establish accuracy for every neuron, every recording, or moderate-confidence events; nor is it a claim of fabricated-silicon or clinical performance. The project's central result is a small, explainable digital architecture that can recognise many clearly identifiable extracellular spikes locally, using lightweight synthesizable operations rather than continuous software processing.

**License:** Apache-2.0.
