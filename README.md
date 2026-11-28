![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# Izhikevich neuron models with different types of oscillation, excitation levels, and integration constants.

<!---
This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections. You can also include images in this folder and reference them in the markdown.
-->

## How it works

The design implements an **Izhikevich spiking neuron** in Q9.9 fixed point (18 bit, 9 integer / 9 fractional bits):

```
dv = (0.04 v + 5) v + 140 - u + I         v <- v + dv * dt
du = a (b v - u)                          u <- u + du * dt
if v >= 30: spike -> v <- c, u <- u + d
```

* To save area, one **serial shift-add multiplier** is shared and the six products of every time step are computed one after another (about 116 clock cycles per step). The results are bit-exact with a fully combinational implementation.
* The membrane potential (offset by +80 so it stays positive) is sent as a 12-bit word to a **Microchip MCP4921** DAC over SPI (mode 0,0, 16-bit frames: `0011` config nibble + 12 data bits).
* Each time the DAC finishes a frame (CS rising edge) the neuron advances one step. SCK = f_clk / 8 (parameter `CLK_DIV` in `project.v`). Because of the pipeline, frame *k* carries the result of step *k-2*.
* `pulse` is high from the start of the step in which the neuron spiked until the next step.

  <img width="1350" height="686" alt="image" src="https://github.com/user-attachments/assets/95eefc8f-e3a3-4c8a-9b1c-72f4b3fc08ee" />


### Pin map

| Pin | Function |
|-----|----------|
| ui[0], ui[1] | Neuron type `{sw1,sw0}`: 00 Regular Spiking, 01 Intrinsically Bursting, 10 Chattering, 11 Fast Spiking |
| ui[2] | Input current: 0 → I = 10, 1 → I = 15 |
| ui[3], ui[4] | Time step `{sw4,sw3}`: 0.0625 / 0.125 / 0.25 / 0.5 |
| uo[0] | CS (active low) |
| uo[1] | SCK |
| uo[2] | SDI |
| uo[3] | pulse (spike) |

## How to test

1. Reset the design (`rst_n` low for a few clock cycles) with a clock of up to ~10 MHz.
2. Choose a neuron type, current and time step with `ui[4:0]`.
3. Watch `uo[3]` for spikes and/or connect the MCP4921 (below) and look at its analog output on an oscilloscope.

Simulation: `cd test && make` (needs cocotb and Icarus Verilog). The test decodes the SPI stream and compares it bit by bit with the Python model `test/izh_model.py`.

## External hardware

MCP4921 12-bit SPI DAC:

| MCP4921 pin | Connect to |
|-------------|-----------|
| VDD, VREF (via 3.3 V supply) | 3.3 V |
| CS | uo[0] |
| SCK | uo[1] |
| SDI | uo[2] |
| LDAC | GND |
| VSS | GND |
| VOUT | oscilloscope / analog output |
