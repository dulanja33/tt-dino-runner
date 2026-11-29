# SPDX-FileCopyrightText: © 2026 Dulanja Wijethunga
# SPDX-License-Identifier: Apache-2.0
#
# Tests for the Dino Runner VGA game.
#   - VGA timing: 640x480 @ 60 Hz (800 clocks per line, 525 lines per frame)
#   - Pixels on the start screen (sky, dino, ground, score)
#   - Night mode
#   - Gameplay (RTL only, skipped in the slower gate-level test):
#     start, score counting and jumping

import os

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, RisingEdge, Timer

CLK_NS = 40  # 25 MHz (close to the 25.175 MHz VGA pixel clock)
H_TOTAL = 800
V_TOTAL = 525

# Colours as (R, G, B), 2 bits each
WHITE = (3, 3, 3)
GREY = (1, 1, 1)
NAVY = (0, 0, 1)

GATE_LEVEL = os.environ.get("GATES") == "yes"


def rgb(uo):
    """Decode the TinyVGA Pmod pins into (R, G, B)."""
    r = ((uo >> 0) & 1) << 1 | ((uo >> 4) & 1)
    g = ((uo >> 1) & 1) << 1 | ((uo >> 5) & 1)
    b = ((uo >> 2) & 1) << 1 | ((uo >> 6) & 1)
    return (r, g, b)


async def reset(dut):
    clock = Clock(dut.clk, CLK_NS, unit="ns")
    cocotb.start_soon(clock.start())
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1


async def grab_pixels(dut, points):
    """Wait for the next frame and return the colour at each (x, y) point.

    The vertical sync pulse starts at line 490 (two clocks late, because the
    sync is registered twice). Line 0 of the next frame starts 35 lines later.
    Pixel x of a line appears on the outputs one clock after the beam reaches it.
    """
    await FallingEdge(dut.vsync)
    t0 = cocotb.utils.get_sim_time(unit="ns")
    result = {}
    for (x, y) in sorted(points, key=lambda p: (p[1], p[0])):
        k = (35 + y) * H_TOTAL + x - 1
        target = t0 + k * CLK_NS + CLK_NS // 2  # middle of that clock cycle
        now = cocotb.utils.get_sim_time(unit="ns")
        await Timer(target - now, unit="ns")
        result[(x, y)] = rgb(int(dut.uo_out.value))
    return result


async def frames(dut, n):
    for _ in range(n):
        await FallingEdge(dut.vsync)


@cocotb.test()
async def test_vga_timing(dut):
    await reset(dut)

    # Horizontal sync: one pulse every 800 clocks, 96 clocks long
    await FallingEdge(dut.hsync)
    t0 = cocotb.utils.get_sim_time(unit="ns")
    await RisingEdge(dut.hsync)
    t1 = cocotb.utils.get_sim_time(unit="ns")
    await FallingEdge(dut.hsync)
    t2 = cocotb.utils.get_sim_time(unit="ns")
    assert (t1 - t0) // CLK_NS == 96, "hsync pulse should be 96 clocks"
    assert (t2 - t0) // CLK_NS == H_TOTAL, "a line should be 800 clocks"

    # Vertical sync: one pulse every 525 lines, 2 lines long
    await FallingEdge(dut.vsync)
    t0 = cocotb.utils.get_sim_time(unit="ns")
    await RisingEdge(dut.vsync)
    t1 = cocotb.utils.get_sim_time(unit="ns")
    await FallingEdge(dut.vsync)
    t2 = cocotb.utils.get_sim_time(unit="ns")
    assert (t1 - t0) // CLK_NS == 2 * H_TOTAL, "vsync pulse should be 2 lines"
    assert (t2 - t0) // CLK_NS == V_TOTAL * H_TOTAL, "a frame should be 525 lines"


@cocotb.test()
async def test_start_screen(dut):
    await reset(dut)

    sky, dino, ground = (320, 200), (76, 401), (320, 416)
    score_a, score_gap = (581, 33), (590, 40)  # top bar of the first "0", gap between digits
    px = await grab_pixels(dut, [sky, dino, ground, score_a, score_gap])
    dut._log.info(f"start screen pixels: {px}")

    assert px[sky] == WHITE, "sky should be white"
    assert px[dino] == GREY, "dino should be drawn in grey"
    assert px[ground] == GREY, "ground line should be grey"
    assert px[score_a] == GREY, "score should show 000"
    assert px[score_gap] == WHITE, "gap between score digits should be white"

    # Night mode
    dut.ui_in.value = 0b10
    px = await grab_pixels(dut, [sky, dino])
    assert px[sky] == NAVY, "night sky should be navy"
    assert px[dino] == WHITE, "dino should be white at night"
    dut.ui_in.value = 0


@cocotb.test(skip=GATE_LEVEL)
async def test_gameplay(dut):
    await reset(dut)

    # Press jump to start the game
    dut.ui_in.value = 1
    await frames(dut, 2)
    dut.ui_in.value = 0

    # The score counts up by 1 every 8 frames: wait for "001"
    await frames(dut, 10)
    ones_b, ones_a = (618, 36), (612, 33)  # right bar / top bar of the last digit
    px = await grab_pixels(dut, [ones_b, ones_a])
    assert px[ones_b] == GREY and px[ones_a] == WHITE, "score should have reached 001"

    # Jump: a few frames later the dino has left the ground
    dut.ui_in.value = 1
    await frames(dut, 2)
    dut.ui_in.value = 0
    await frames(dut, 3)
    dino_ground = (76, 401)
    px = await grab_pixels(dut, [dino_ground])
    assert px[dino_ground] == WHITE, "dino should be in the air"
