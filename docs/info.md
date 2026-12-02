## How it works

Takes digital input neural samples and applies an EMA threshold detection, if the magnitude is above the threshold it outputs 1. Then applies a rising edge filter onto the raw_spike output to only output a 1 at each independent neural spike, so only an event signal is sent rather than a continuous high. Can be used in neural closed loop feedback systems requiring very low latency, such as epileptic seizure feedback, or instant movement response.

## How to test

Use python files to visualize data and generate "neural_samples.txt". Then upload "neural_samples.txt" file into "tb" folder and run to see how your system reacts to certain input waveforms. You can also use "vcd_plotter.py" to plot your vcd waveform in python and visualize with input reference data.

## External hardware

Will connect to an ADC and take in a digital serial stream of data via SPI MISO and then connect to a bigger processor/ feedback loop. The input value must be a 16bit signed integer, and must have a data ready control signal from ADC sending a high pulse every time a new value is ready (at least 100ns pulse). The output is an 800 ns (16-clock) high pulse for each new independent spike event, driven from a register so it does not glitch. This is a copy of [the original design](https://github.com/rs2387/tt-neural-spiking-detection) with only that output changed.
