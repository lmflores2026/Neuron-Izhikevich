// -----------------------------------------------------------------------------
// Izhikevich neuron, Q9.9 fixed point (18 bit), area-optimised for Tiny Tapeout.
//
//   dv = (0.04 v + 5) v + 140 - u + I         v += dv * dt
//   du = a (b v - u)                          u += du * dt
//
// The arithmetic is bit-exact with the original fully combinational version
// (six 18x18 multipliers). Here ONE serial shift-add multiplier is shared and
// the 6 products are computed one after another:
//
//   IDLE --step--> M1 .. M6 --> FIN --> IDLE      (~118 clk cycles per step)
//
// "step" is a 1-clk strobe (the DAC frame_done). If a step arrives while the
// neuron is still busy it is ignored.
//
// Switches:  {sw1,sw0}: 00 RS, 01 IB, 10 CH, 11 FS
//            sw2: I = 10 / 15        {sw4,sw3}: dt = 0.0625/0.125/0.25/0.5
// -----------------------------------------------------------------------------
`default_nettype none

module Neurona_Izhikevich (
    input  wire        clk,
    input  wire        rst,          // synchronous, active high
    input  wire        step,         // 1-clk strobe: advance one time step
    input  wire        sw0, sw1, sw2, sw3, sw4,
    output reg         pulse,
    output reg  [11:0] v2,
    output wire        busy
);

    // 9 integer bits, 9 fractional bits
    // Delta
    localparam signed [17:0] dt0 = 18'sh00020;  // 0.0625
    localparam signed [17:0] dt1 = 18'sh00040;  // 0.125
    localparam signed [17:0] dt2 = 18'sh00080;  // 0.25
    localparam signed [17:0] dt3 = 18'sh00100;  // 0.5
    // Current
    localparam signed [17:0] I0  = 18'sh01400;  // 10
    localparam signed [17:0] I1  = 18'sh01E00;  // 15
    // Regular Spiking (RS)
    localparam signed [17:0] a0  = 18'sh0000A;  // 0.02
    localparam signed [17:0] b0  = 18'sh00066;  // 0.2
    localparam signed [17:0] c0  = -18'sh08200; // -65
    localparam signed [17:0] d0  = 18'sh01000;  // 8
    // Intrinsically Bursting (IB)
    localparam signed [17:0] a1  = 18'sh0000A;
    localparam signed [17:0] b1  = 18'sh00066;
    localparam signed [17:0] c1  = -18'sh06E00; // -55
    localparam signed [17:0] d1  = 18'sh00800;  // 4
    // Chattering (CH)
    localparam signed [17:0] a2  = 18'sh0000A;
    localparam signed [17:0] b2  = 18'sh00066;
    localparam signed [17:0] c2  = -18'sh06400; // -50
    localparam signed [17:0] d2  = 18'sh00400;  // 2
    // Fast Spiking (FS)
    localparam signed [17:0] a3  = 18'sh00033;  // 0.1
    localparam signed [17:0] b3  = 18'sh00066;
    localparam signed [17:0] c3  = -18'sh08200; // -65
    localparam signed [17:0] d3  = 18'sh00400;  // 2

    localparam signed [17:0] umbral = 18'sh03C00;   // 30 (spike threshold)
    localparam signed [17:0] K004   = 18'sh00014;   // 0.04
    localparam signed [17:0] K5     = 18'sh00A00;   // 5
    localparam signed [17:0] K140   = 18'sh11800;   // 140
    localparam signed [17:0] K80    = 18'sh0A000;   // 80 (offset for the DAC)

    // ---------------------------------------------------------------- params
    reg signed [17:0] a, b, c, d, I, dt;

    always @(*) begin
        case ({sw1, sw0})
            2'b00:   begin a = a0; b = b0; c = c0; d = d0; end
            2'b01:   begin a = a1; b = b1; c = c1; d = d1; end
            2'b10:   begin a = a2; b = b2; c = c2; d = d2; end
            default: begin a = a3; b = b3; c = c3; d = d3; end
        endcase
        I = sw2 ? I1 : I0;
        case ({sw4, sw3})
            2'b00:   dt = dt0;
            2'b01:   dt = dt1;
            2'b10:   dt = dt2;
            default: dt = dt3;
        endcase
    end

    // ----------------------------------------------------------------- state
    localparam [2:0] S_IDLE = 3'd0,
                     S_M1   = 3'd1,   // 0.04*v
                     S_M2   = 3'd2,   // (0.04v+5)*v
                     S_M3   = 3'd3,   // dv*dt          -> v
                     S_M4   = 3'd4,   // b*v
                     S_M5   = 3'd5,   // a*(b v - u)
                     S_M6   = 3'd6,   // du*dt          -> u
                     S_FIN  = 3'd7;

    reg [2:0]         state;
    reg signed [17:0] v1, u1;     // neuron state
    reg signed [17:0] t;          // temporary

    assign busy = (state != S_IDLE);

    // ------------------------------------------------------ serial multiplier
    // Only bits [26:9] of each 36-bit product are used, so a 27-bit
    // accumulator is enough (low product bits depend only on low operand bits).
    reg  [26:0] mcand, acc;
    reg  [17:0] mplr;
    reg  [4:0]  cnt;
    reg         mul_run;

    // multiplier operands per state
    reg signed [17:0] opa, opb;
    always @(*) begin
        case (state)
            S_M1:    begin opa = v1; opb = K004; end
            S_M2:    begin opa = t;  opb = v1;   end
            S_M3:    begin opa = t;  opb = dt;   end
            S_M4:    begin opa = v1; opb = b;    end
            S_M5:    begin opa = t;  opb = a;    end
            S_M6:    begin opa = t;  opb = dt;   end
            default: begin opa = 18'sd0; opb = 18'sd0; end
        endcase
    end

    wire        last    = mul_run && (cnt == 5'd17);
    // MSB of the (two's complement) multiplier has negative weight
    wire [26:0] addend  = mplr[0] ? ((cnt == 5'd17) ? (~mcand + 27'd1) : mcand) : 27'd0;
    wire [26:0] acc_nxt = acc + addend;
    wire [17:0] prod    = acc_nxt[26:9];

    wire [17:0] v_off   = v1 + K80;

    // ------------------------------------------------------------------ FSM
    always @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            v1      <= -18'sh08C00;   // -70
            u1      <= -18'sh01C00;   // -14
            t       <= 18'sd0;
            pulse   <= 1'b0;
            v2      <= 12'd0;
            mcand   <= 27'd0;
            acc     <= 27'd0;
            mplr    <= 18'd0;
            cnt     <= 5'd0;
            mul_run <= 1'b0;
        end else begin
            case (state)
                S_IDLE: begin
                    if (step) begin
                        if (v1 < umbral) begin
                            pulse <= 1'b0;
                            state <= S_M1;
                        end else begin           // spike: reset
                            pulse <= 1'b1;
                            v1    <= c;
                            u1    <= u1 + d;
                            state <= S_FIN;
                        end
                    end
                end

                S_M1, S_M2, S_M3, S_M4, S_M5, S_M6: begin
                    if (!mul_run) begin          // load operands
                        mcand   <= {{9{opa[17]}}, opa};
                        mplr    <= opb;
                        acc     <= 27'd0;
                        cnt     <= 5'd0;
                        mul_run <= 1'b1;
                    end else begin               // one shift-add per clock
                        acc   <= acc_nxt;
                        mcand <= {mcand[25:0], 1'b0};
                        mplr  <= {1'b0, mplr[17:1]};
                        cnt   <= cnt + 5'd1;
                        if (last) begin
                            mul_run <= 1'b0;
                            state   <= state + 3'd1;
                            case (state)
                                S_M1: t  <= prod + K5;
                                S_M2: t  <= prod + K140 - u1 + I;
                                S_M3: v1 <= v1 + prod;
                                S_M4: t  <= prod - u1;
                                S_M5: t  <= prod;
                                S_M6: u1 <= u1 + prod;
                                default: ;
                            endcase
                        end
                    end
                end

                S_FIN: begin
                    v2    <= v_off[15:4];
                    state <= S_IDLE;
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule
