
`timescale 1ns / 1ps

module spi_interface_tb;

    reg clk = 0;
    reg rst_n;
    reg miso;
    reg adc_ready;

    wire sclk;
    wire mosi;
    wire cs;

    wire signed [15:0] data_out;
    wire sample_valid;

    integer bit_count;
    integer sample_count = 0;
    integer error_count = 0;

    reg previous_valid = 0;

    // Instantiate our SPI module
    spi_interface dut (
        .clk(clk),
        .rst_n(rst_n),
        .miso(miso),
        .adc_ready(adc_ready),
        .sclk(sclk),
        .mosi(mosi),
        .cs(cs),
        .data_out(data_out),
        .sample_valid(sample_valid)
    );

    // 40 MHz system clock
    // Full clock period = 25 ns
    always #12.5 clk = ~clk;


    // Count the number of SPI clock pulses
    always @(negedge cs) begin
        bit_count = 0;
    end

    always @(posedge sclk) begin
        if (!cs)
            bit_count = bit_count + 1;
    end


    // Monitor completed samples
    always @(posedge clk) begin
        if (!rst_n) begin
            previous_valid <= 1'b0;
            sample_count <= 0;
        end
        else begin
            if (sample_valid) begin

                sample_count <= sample_count + 1;

                $display(
                    "Time: %0t | Received: %0d | Binary: %016b",
                    $time, data_out, data_out
                );

                // Check that exactly 16 bits were received
                if (bit_count != 16) begin
                    $display("FAIL: Incorrect number of SPI pulses");
                    error_count = error_count + 1;
                end

                // Check that sample_valid lasts only one cycle
                if (previous_valid) begin
                    $display("FAIL: sample_valid held high");
                    error_count = error_count + 1;
                end
            end

            previous_valid <= sample_valid;
        end
    end


    // Simulate an external ADC transmitting a sample
    task send_adc_sample;

        input signed [15:0] adc_sample;

        integer i;
        integer previous_sample_count;

        begin

            previous_sample_count = sample_count;

            // ADC has completed a new conversion
            $display("\nADC sending: %0d", adc_sample);

            // Assert ready between system clock edges
            #5;
            adc_ready = 1'b1;

            // Wait until our ASIC selects the ADC
            @(negedge cs);

            // Transmit 16 bits, MSB-first
            for (i = 15; i >= 0; i = i - 1) begin

                // ADC outputs the current bit
                miso = adc_sample[i];

                // ASIC reads the bit on the rising edge
                @(posedge sclk);

                // ADC waits for the falling edge
                @(negedge sclk);

            end

            // Allow register assignments to complete
            #1;

            // Check the completed sample
            if (data_out !== adc_sample) begin
                $display(
                    "FAIL: Expected %0d, received %0d",
                    adc_sample, data_out
                );

                error_count = error_count + 1;
            end
            else if (sample_valid !== 1'b1) begin
                $display("FAIL: sample_valid not asserted");
                error_count = error_count + 1;
            end
            else begin
                $display("PASS: Correct ADC sample received");
            end

            // Keep ADC ready high to test whether
            // the ASIC incorrectly reads the same sample again
            repeat (25) @(posedge clk);
            #1;

            if (sample_count != previous_sample_count + 1) begin
                $display("FAIL: Sample processed multiple times");
                error_count = error_count + 1;
            end

            if (cs !== 1'b1) begin
                $display("FAIL: Unexpected SPI transaction");
                error_count = error_count + 1;
            end

            if (sample_valid !== 1'b0) begin
                $display("FAIL: sample_valid did not return to 0");
                error_count = error_count + 1;
            end

            // ADC ready returns low between conversions
            adc_ready = 1'b0;
            miso = 1'b0;

            // Allow ready synchronisation registers to update
            repeat (5) @(posedge clk);

        end

    endtask


    // Main test sequence
    initial begin

        // Record waveforms for Vulkos
        $dumpfile("spi.vcd");
        $dumpvars(0, spi_interface_tb);

        rst_n = 1'b0;
        miso = 1'b0;
        adc_ready = 1'b0;

        // Reset the ASIC
        repeat (4) @(negedge clk);

        #1;
        rst_n = 1'b1;

        repeat (4) @(posedge clk);

        // Test normal neural ADC values
        send_adc_sample(16'sd2000);
        send_adc_sample(16'sd2500);
        send_adc_sample(-16'sd2500);

        // Test signed 16-bit limits
        send_adc_sample(16'h7FFF);
        send_adc_sample(16'h8000);

        // Test all zeros and all ones
        send_adc_sample(16'h0000);
        send_adc_sample(16'hFFFF);

        // Test alternating bit patterns
        send_adc_sample(16'hAAAA);
        send_adc_sample(16'h5555);

        // Test consecutive identical samples
        send_adc_sample(16'sd2000);
        send_adc_sample(16'sd2000);

        $display("\n==============================");
        $display("Samples received: %0d", sample_count);
        $display("Errors: %0d", error_count);

        if (error_count == 0 && sample_count == 11)
            $display("ALL TESTS PASSED");
        else
            $display("TEST FAILED");

        $display("==============================");

        $finish;

    end


    // Prevent simulation running forever if SPI fails
    initial begin
        #100000;
        $display("FAIL: Simulation timed out");
        $finish;
    end

endmodule
