/*
* Copyright (c) 2026 Martin Flores
 * SPDX-License-Identifier: Apache-2.0
 */

// Izhikevich neuron with MCP4921 SPI DAC output.

`default_nettype none

module tt_um_izhikevich_neuron (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

    wire rst = ~rst_n;

    wire        CS, SCK, SDI, pulse;
    wire [11:0] valor_a_DAC;
    wire        frame_done;
    wire        neuron_busy;

    // Neuron: advances one step each time the DAC finishes a frame
    Neurona_Izhikevich u1 (
        .clk  (clk),
        .rst  (rst),
        .step (frame_done),
        .sw0  (ui_in[0]),
        .sw1  (ui_in[1]),
        .sw2  (ui_in[2]),
        .sw3  (ui_in[3]),
        .sw4  (ui_in[4]),
        .pulse(pulse),
        .v2   (valor_a_DAC),
        .busy (neuron_busy)
    );

    MCP4921 #(.CLK_DIV(4)) u2 (
        .clk          (clk),
        .rst          (rst),
        .CS           (CS),
        .SCK          (SCK),
        .SDI          (SDI),
        .valor_digital(valor_a_DAC),
        .frame_done   (frame_done)
    );

    // Pin map
    assign uo_out  = {4'b0000, pulse, SDI, SCK, CS};
    assign uio_out = 8'h00;
    assign uio_oe  = 8'h00;     // all bidirectional pins used as inputs

    // List all unused inputs to prevent warnings
    wire _unused = &{ena, uio_in, ui_in[7:5], neuron_busy, 1'b0};

endmodule
