
/*
 * Copyright (c) 2026 Ryan John Sabra
 * SPDX-License-Identifier: Apache-2.0
 *
 * Basic Neural Spike Detector
 */

`default_nettype none

// Tiny Tapeout top-level module
// gives 24 data I/O pins and 3 control signals
module tt_um_rs2387_project (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,  // bi-directional input mode
    output wire [7:0] uio_out, // bi-directional output mode
    output wire [7:0] uio_oe,  // controls whether each bi-directional pin is I/O
    input  wire       ena,     // enable, 1 when design is powered
    input  wire       clk,     // clock
    input  wire       rst_n    // reset, low to reset
);



    // one-bit spike signal
    wire raw_spike;

    // flip flop to store the previous raw spike
    reg previous_raw_spike;

    // combinational: current spike gated by the previous one
    wire filtered_spike;



    // input 0: miso
    // input 1: adc_ready
   

    // assign ema to a wire
    wire signed [15:0] ema;

    wire ema_valid;

    wire sample_valid;
    wire signed [15:0] raw_sample;
    wire spi_sclk;
    wire spi_mosi;
    wire spi_cs;

    spi_interface spi (
        .clk(clk),
        .rst_n(rst_n),
        .miso(ui_in[0]),
        .adc_ready(ui_in[1]),
        .sclk(spi_sclk),
        .mosi(spi_mosi),
        .cs(spi_cs),
        .data_out(raw_sample),
        .sample_valid(sample_valid)
    );

    // create an instance of the neural spike detector module
    spike_detector detector (
        .sample(raw_sample),
        .raw_spike(raw_spike),
        .ema(ema)
    );

    exponential_moving_average average (
        .sample(raw_sample),
        .clk(clk),
        .ena(ena),
        .rst_n(rst_n),
        .ema(ema),
        .sample_valid(sample_valid),
        .ema_valid(ema_valid)
    );

    // keep a snapshot of raw_spike from the previous cycle
    always @(posedge clk) begin
        if (!rst_n)
            previous_raw_spike <= 1'b0;
        else if (ena && ema_valid && sample_valid)
            previous_raw_spike <= raw_spike;
    end

    // spike event = raw_spike rising 0->1: compared against the previous
    // value, which only updates on the NEXT edge
    assign filtered_spike = raw_spike && !previous_raw_spike && ena && ema_valid && sample_valid;

    // The output pin is driven from a flip-flop, not from the comparator, so it
    // cannot glitch while a new sample settles, and each event is stretched to
    // SPIKE_PULSE_CLOCKS clocks (800 ns at 20 MHz) so a microcontroller can catch
    // it. Samples are at least ~21 clocks apart and events at least two samples
    // apart, so stretched pulses never merge.
    localparam [4:0] SPIKE_PULSE_CLOCKS = 5'd16;
    reg       spike_out;
    reg [4:0] spike_hold;
    always @(posedge clk) begin
        if (!rst_n) begin
            spike_out  <= 1'b0;
            spike_hold <= 5'd0;
        end else if (filtered_spike) begin
            spike_out  <= 1'b1;
            spike_hold <= SPIKE_PULSE_CLOCKS - 5'd1;
        end else if (spike_hold != 5'd0) begin
            spike_hold <= spike_hold - 5'd1;
        end else begin
            spike_out  <= 1'b0;
        end
    end

    // bit 0 = spike event, bits 7:4 = unused, set to 0
    assign uo_out = {4'b0000, spi_mosi, spi_cs, spi_sclk, spike_out};

   
    // makes bidirectional pins inputs but unused anyway
    assign uio_oe = 8'b0;
    assign uio_out = 8'b0;

    // intentionally unused input pins
    wire unused = &{ui_in[7:2], uio_in, 1'b0};


endmodule


`default_nettype wire
