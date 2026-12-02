# SPDX-License-Identifier: Apache-2.0
#
# Plays the Channel 2 recording through a model of an SPI ADC and checks the
# spike output. The gate-level run plays the first 3,000 samples only, to keep
# CI time down.

import os
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer
from cocotb.utils import get_sim_time

CLK_NS = 50  # 20 MHz
PULSE_CLOCKS = 16
MISO_DELAY_NS = 5  # ADC output delay after SCLK falls
CLOCKS_PER_SAMPLE = 30  # DRDY high 4 clocks, then 26 low

# Sample indices where the original design (uo[0] driven directly by the
# comparator) produced its 24 events on this recording.
EXPECTED = [527, 2715, 2882, 5258, 6238, 6539, 8006, 8192, 8445, 8819, 10324, 10856,
            11558, 12288, 12315, 12334, 14167, 14923, 15159, 16450, 16460, 16829,
            18407, 19588]

GATES = os.environ.get("GATES") == "yes"
N_SAMPLES = 3000 if GATES else 20000


def load_samples():
    lines = (Path(__file__).parent / "data" / "channel_2.csv").read_text().split()
    return [int(x) for x in lines[1:]]  # skip the header


async def reset(dut):
    cocotb.start_soon(Clock(dut.clk, CLK_NS, unit="ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 10)


class Adc:
    """SPI mode 0, 16 bits MSB first, data-ready pulse per sample."""

    def __init__(self, dut):
        self.dut = dut
        self.miso = 0
        self.drdy = 0
        self.word = 0

    def drive(self):
        self.dut.ui_in.value = self.miso | (self.drdy << 1)

    async def serve(self):
        dut = self.dut
        while True:
            await FallingEdge(dut.cs_n)
            bits = [(self.word >> (15 - i)) & 1 for i in range(16)]
            await Timer(MISO_DELAY_NS, unit="ns")
            self.miso = bits[0]
            self.drive()
            for b in bits[1:]:
                await FallingEdge(dut.sclk)
                await Timer(MISO_DELAY_NS, unit="ns")
                self.miso = b
                self.drive()


class SpikeMonitor:
    def __init__(self, dut):
        self.dut = dut
        self.events = []  # (sample index, rise time ns, width ns)
        self.rises = []  # (sample index, rise time ns)
        self.sample = 0

    async def watch(self):
        dut = self.dut
        while True:
            await RisingEdge(dut.spike)
            t0, i = get_sim_time("ns"), self.sample
            self.rises.append((i, t0))
            await FallingEdge(dut.spike)
            self.events.append((i, t0, get_sim_time("ns") - t0))


@cocotb.test()
async def test_outputs_known(dut):
    await reset(dut)
    await ClockCycles(dut.clk, 100)
    assert dut.uo_out.value.is_resolvable, "uo_out has X or Z bits"
    assert int(dut.uo_out.value) == 0b0000_0100, "idle: CS high, SCLK low, no spike"
    assert int(dut.uio_oe.value) == 0


@cocotb.test()
async def test_recording(dut):
    samples = load_samples()[:N_SAMPLES]
    await reset(dut)
    adc = Adc(dut)
    mon = SpikeMonitor(dut)
    cocotb.start_soon(adc.serve())
    cocotb.start_soon(mon.watch())

    latencies = []
    for i, word in enumerate(samples):
        adc.word = word & 0xFFFF
        mon.sample = i
        await RisingEdge(dut.clk)
        await Timer(3, unit="ns")
        adc.drdy = 1
        adc.drive()
        drdy_rise = get_sim_time("ns")
        n_before = len(mon.rises)
        await ClockCycles(dut.clk, 4)
        adc.drdy = 0
        adc.drive()
        await ClockCycles(dut.clk, CLOCKS_PER_SAMPLE - 4)
        if len(mon.rises) > n_before:
            latencies.append(mon.rises[-1][1] - drdy_rise)
        assert dut.uo_out.value.is_resolvable, f"X/Z on outputs at sample {i}"
    await ClockCycles(dut.clk, 2 * PULSE_CLOCKS)

    expected = [e for e in EXPECTED if e < N_SAMPLES]
    got = [e[0] for e in mon.events]
    dut._log.info(f"{len(samples)} samples, {len(got)} spike events")
    dut._log.info(f"DRDY-to-spike latency: {min(latencies):.0f} to {max(latencies):.0f} ns")
    assert got == expected, f"spike events at {got}, expected {expected}"
    widths = {e[2] for e in mon.events}
    assert widths == {PULSE_CLOCKS * CLK_NS}, f"pulse widths {widths} ns, expected {PULSE_CLOCKS * CLK_NS}"
    assert max(latencies) < 1000, "DRDY-to-spike latency must stay under 1 us"
