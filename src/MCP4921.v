// -----------------------------------------------------------------------------
// MCP4921 12-bit SPI DAC driver (SPI mode 0,0: SCK idle low, data changes on
// the falling edge, DAC samples on the rising edge, MSB first).
//
// Differences from the original version:
//   * Single clock domain. The undeclared "clk_div" clock was replaced by a
//     clock-enable ("tick") generated every CLK_DIV cycles of clk.
//     SCK frequency = f_clk / (2 * CLK_DIV).
//   * Synchronous active-high reset, CS idles high.
//   * "frame_done" is a 1-clk pulse when CS rises (DAC output latches).
//     It is used to trigger the next neuron step, replacing the old
//     "neuron clocked by CS" trick.
//
// External wiring: tie LDAC to GND so the output updates on the CS rising edge.
// -----------------------------------------------------------------------------
`default_nettype none

module MCP4921 #(
    parameter CLK_DIV = 4
) (
    input  wire        clk,
    input  wire        rst,
    output reg         CS,
    output reg         SCK,
    output wire        SDI,
    input  wire [11:0] valor_digital,   // Value to convert
    output reg         frame_done       // 1-clk pulse at end of each frame
);

    // MCP4921 configuration bits
    localparam MCP_A_B  = 1'b0;
    localparam MCP_BUF  = 1'b1;
    localparam MCP_GA   = 1'b1;
    localparam MCP_SHDN = 1'b1;

    // Tick generator
    localparam W = (CLK_DIV > 1) ? $clog2(CLK_DIV) : 1;
    reg [W-1:0] div_cnt;
    wire tick = (div_cnt == CLK_DIV - 1);

    reg [15:0] bus_datos;
    reg [4:0]  bit_cnt;     // counts transmitted bits (0..16)
    reg        sdi_reg;
    assign SDI = sdi_reg;

    localparam lectura    = 1'b0;
    localparam conversion = 1'b1;
    reg state;

    wire [15:0] next_packet = {MCP_A_B, MCP_BUF, MCP_GA, MCP_SHDN, valor_digital};

    always @(posedge clk) begin
        frame_done <= 1'b0;

        if (rst) begin
            div_cnt   <= {W{1'b0}};
            CS        <= 1'b1;
            SCK       <= 1'b0;
            bit_cnt   <= 5'd0;
            bus_datos <= 16'd0;
            sdi_reg   <= 1'b0;
            state     <= lectura;
        end else begin
            div_cnt <= tick ? {W{1'b0}} : div_cnt + 1'b1;

            if (tick) begin
                case (state)
                    lectura: begin
                        bus_datos <= next_packet;
                        sdi_reg   <= next_packet[15];
                        CS        <= 1'b0;
                        SCK       <= 1'b0;
                        bit_cnt   <= 5'd0;
                        state     <= conversion;
                    end

                    conversion: begin
                        if (bit_cnt == 5'd16) begin
                            // all 16 bits sent: raise CS, DAC latches
                            CS         <= 1'b1;
                            SCK        <= 1'b0;
                            bit_cnt    <= 5'd0;
                            state      <= lectura;
                            frame_done <= 1'b1;
                        end else if (SCK == 1'b0) begin
                            SCK <= 1'b1;                         // rising edge
                        end else begin
                            SCK       <= 1'b0;                   // falling edge
                            sdi_reg   <= bus_datos[14];
                            bus_datos <= {bus_datos[14:0], 1'b0};
                            bit_cnt   <= bit_cnt + 1'b1;
                        end
                    end

                    default: state <= lectura;
                endcase
            end
        end
    end

endmodule
