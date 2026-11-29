// make sure to raise an error for any undeclared wires
`default_nettype none


// makes a module to detect spikes in neural signal input
module spike_detector (
    input wire signed [15:0] ema, // input /sequence of 16 bit signed numbers -32k to 32k
    input wire signed [15:0] sample,
    output wire raw_spike         // output of 1 bit event spike 1 or 0
);


    // same width as abs_diff so this is a clean 15-bit compare
    wire signed [16:0] difference;

    assign difference = $signed(sample) - $signed(ema);

    assign raw_spike = (difference > 17'sd150) ||
                    (difference < -17'sd150);

endmodule

// revert back to default
`default_nettype wire
