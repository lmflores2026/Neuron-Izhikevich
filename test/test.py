# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

from izh_model import RESET_U1, RESET_V1, step_original

CS, SCK, SDI, PULSE = 0, 1, 2, 3

# Pipeline: the DAC loads its next word 1 SPI tick after the neuron step is
# triggered, but the step needs ~116 clocks to finish, so frame k carries the
# result of step k-2 (frames 0 and 1 carry the reset value 0).
LATENCY = 2


def bit(value, n):
    return (int(value) >> n) & 1


async def reset(dut, sw):
    dut.ena.value = 1
    dut.ui_in.value = sw
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1


async def collect_frames(dut, n_frames):
    """Decode SPI (mode 0,0, MSB first) from uo_out. Returns (words, pulse_seen)."""
    words, cur, nbits = [], 0, 0
    prev_cs, prev_sck = 1, 0
    pulse_seen = False
    while len(words) < n_frames:
        await RisingEdge(dut.clk)
        o = int(dut.uo_out.value)
        cs, sck, sdi = bit(o, CS), bit(o, SCK), bit(o, SDI)
        pulse_seen |= bool(bit(o, PULSE))
        if prev_cs == 1 and cs == 0:        # frame start
            cur, nbits = 0, 0
        if cs == 0 and prev_sck == 0 and sck == 1:   # rising SCK: sample
            cur = (cur << 1) | sdi
            nbits += 1
        if prev_cs == 0 and cs == 1:        # frame end
            assert nbits == 16, f"frame had {nbits} bits"
            words.append(cur)
        prev_cs, prev_sck = cs, sck
    return words, pulse_seen


@cocotb.test()
async def test_idle_after_reset(dut):
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    await reset(dut, 0)
    await ClockCycles(dut.clk, 1)
    assert int(dut.uio_oe.value) == 0
    assert bit(dut.uo_out.value, PULSE) == 0


async def run_config(dut, sw, n_frames=60):
    cocotb.start_soon(Clock(dut.clk, 100, unit="ns").start())
    await reset(dut, sw)
    words, pulse_seen = await collect_frames(dut, n_frames)

    # config nibble: A/B=0, BUF=1, GA=1, SHDN=1  -> 0x3
    assert all((w >> 12) == 0x3 for w in words), "bad MCP4921 config bits"

    # bit-exact comparison against the Python model of the original design
    sw_t = tuple((sw >> i) & 1 for i in range(5))
    v1, u1 = RESET_V1, RESET_U1
    expected = [0] * LATENCY
    spikes = 0
    for _ in range(n_frames - LATENCY):
        v1, u1, p, v2 = step_original(v1, u1, sw_t)
        spikes += p
        expected.append(v2)
    got = [w & 0xFFF for w in words]
    assert got == expected, f"DAC data mismatch (sw={sw:#x})\n got={got}\n exp={expected}"
    assert spikes > 0, "test config should produce at least one spike"
    assert pulse_seen, "pulse output never asserted"


@cocotb.test()
async def test_regular_spiking(dut):
    await run_config(dut, 0b11100)   # sw0=0 sw1=0 sw2=1 sw3=1 sw4=1


@cocotb.test()
async def test_intrinsically_bursting(dut):
    await run_config(dut, 0b11101)


@cocotb.test()
async def test_chattering(dut):
    await run_config(dut, 0b11110)


@cocotb.test()
async def test_fast_spiking(dut):
    await run_config(dut, 0b11111)
