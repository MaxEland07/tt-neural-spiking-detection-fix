// SPI Mode 0, receives 16 bits MSB-first

module spi_interface(
    input wire clk,
    input wire rst_n,
    input wire miso,
    input wire adc_ready,

    output wire sclk,
    output wire mosi,
    output reg cs,

    output reg signed [15:0] data_out,
    output reg sample_valid
); 


// used for binary counter to  16
reg [3:0] count;
// used to assign values of data output temporarily
reg [15:0] data_temp;


reg adc_ready_first; // the first value 
reg adc_ready_stable; // the first value assigned to a new cycle
reg adc_ready_previous; // the previous value sued to compare if there was a change

// synchronise the ADC ready signal with our system clock
// delays using the adc_ready signal just in case it's changed in the middle of a cycle
always @(negedge clk) begin
    if (!rst_n) begin
        adc_ready_first <= 1'b0;
        adc_ready_stable <= 1'b0;
        adc_ready_previous <= 1'b0;
    end
    else begin
        adc_ready_first <= adc_ready;
        adc_ready_stable <= adc_ready_first;
        adc_ready_previous <= adc_ready_stable;
    end
end

// change CS on the falling edge so that the SPI clock starts with a full clock pulse rather than a shortened one
always @(negedge clk) begin

    // Default to no new sample
    sample_valid <= 1'b0;

    // make sure reset is low
    if (!rst_n) begin
        cs <= 1'b1;
        count <= 4'b0;
        data_out <= 16'b0;
    end

    // only reset count at a new sample and when drdy from ADC is high
    else if (cs == 1'b1) begin
        if (adc_ready_stable && !adc_ready_previous) begin
            cs <= 1'b0;
            count <= 4'b0;
        end
    end
    // reset cs to 1 after a 16 bit sample
    else if (count == 4'd15) begin
        cs <= 1'b1;
        data_out <= data_temp; // and assign the output
        sample_valid <= 1'b1;
    end
    // increment count every clock cycle 
    else begin
        count <= count + 1'b1;
    end
end

// if chip select is true then assign 0, else assign clk
// mode 0 SPI configuration
assign sclk = cs? 0: clk;

// nothing transmitted from ASIC to ADC
assign mosi = 1'b0;


// shift register instead of long case statement
// uses clk instead of sclk because sclk goes to 0 and we still need to reset the data_temp register
// doesn't make a difference as no new value would enter unless CS is low anyway
always @(posedge clk) begin
    if (!rst_n) begin
        data_temp <= 16'b0;
    end
    else if (cs == 1'b0) begin
        data_temp <= {data_temp[14:0], miso};
    end
end
endmodule

