# SPDX-FileCopyrightText: © 2026 Matthew Poh
# SPDX-License-Identifier: Apache-2.0
#
# Tests for the NEC IR remote chip. The key idea: we don't check the chip
# against its own code. We decode what comes out the way a TV's receiver
# would, and check the TV would have understood it.

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Timer, with_timeout
from cocotb.utils import get_sim_time

CLOCK_NS = 500  # 2 MHz
UNIT_US = 562.5  # one NEC unit

LOAD_ADDR = 0  # uio_in bit
SEND = 1  # uio_in bit


# ---- Helpers: what a person (or a Raspberry Pi) does to the chip --------


async def power_up(dut):
    cocotb.start_soon(Clock(dut.clk, CLOCK_NS, unit="ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)


async def press(dut, pin):
    """Hold a button down for 5 ticks, then let go."""
    dut.uio_in.value = 1 << pin
    await ClockCycles(dut.clk, 5)
    dut.uio_in.value = 0
    await ClockCycles(dut.clk, 5)


async def set_address(dut, address):
    dut.ui_in.value = address
    await press(dut, LOAD_ADDR)


async def send(dut, command):
    dut.ui_in.value = command
    await press(dut, SEND)


async def time_of(trigger):
    """Wait for something to happen; return when it did, in microseconds."""
    await trigger
    return get_sim_time("us")


async def wait_until_idle(dut):
    if dut.busy.value == 1:
        await with_timeout(dut.busy.falling_edge, 200, "ms")


# ---- The "TV": time the bursts and decode them ---------------------------


async def record_frame(dut):
    """Time every on/off change of the burst envelope, in microseconds.

    One frame has 34 bursts (leader, 32 bits, stop), so 68 changes and 67
    durations: burst, silence, burst, silence, ... burst.
    """
    await with_timeout(dut.envelope.rising_edge, 10, "ms")
    times = [get_sim_time("us")]
    for _ in range(67):
        await with_timeout(dut.envelope.value_change, 20, "ms")
        times.append(get_sim_time("us"))
    return [b - a for a, b in zip(times, times[1:])]


def near(actual_us, units):
    """A real receiver accepts timing within about 10%."""
    expected = units * UNIT_US
    return abs(actual_us - expected) <= 0.1 * expected


def decode_nec(durations):
    assert near(durations[0], 16), f"leader burst was {durations[0]} us, want 9000"
    assert near(durations[1], 8), f"leader silence was {durations[1]} us, want 4500"

    bits = []
    for i in range(32):
        burst, silence = durations[2 + 2 * i], durations[3 + 2 * i]
        assert near(burst, 1), f"bit {i}: burst was {burst} us, want 562.5"
        if near(silence, 1):
            bits.append(0)
        elif near(silence, 3):
            bits.append(1)
        else:
            raise AssertionError(f"bit {i}: silence of {silence} us is neither a 0 nor a 1")

    assert near(durations[66], 1), f"stop burst was {durations[66]} us, want 562.5"

    def byte(n):  # lowest bit is sent first
        return sum(bit << i for i, bit in enumerate(bits[8 * n : 8 * n + 8]))

    address, address_check, command, command_check = (byte(n) for n in range(4))
    assert address ^ address_check == 0xFF, "address and its check byte disagree"
    assert command ^ command_check == 0xFF, "command and its check byte disagree"
    return address, command


# ---- Tests ---------------------------------------------------------------


@cocotb.test()
async def test_a_tv_understands_it(dut):
    """Send three different buttons; decode each like a TV would."""
    await power_up(dut)

    # (0x00, 0x45) is a common TV power button; 0xA5 checks an address
    # above 127 works; 0xFF checks a command of all ones.
    for address, command in [(0x00, 0x45), (0x04, 0x08), (0xA5, 0xFF)]:
        await set_address(dut, address)
        frame = cocotb.start_soon(record_frame(dut))
        await send(dut, command)
        durations = await frame

        assert decode_nec(durations) == (address, command)

        # Better than "close enough": every length is an exact number of units.
        for d in durations:
            assert (d / UNIT_US).is_integer(), f"{d} us is not a whole number of units"

        dut._log.info(f"TV decoded address 0x{address:02X}, command 0x{command:02X}")
        await wait_until_idle(dut)


@cocotb.test()
async def test_carrier_is_38khz(dut):
    """Bursts flash at about 38 kHz, and the LED is dark between bursts."""
    await power_up(dut)
    await set_address(dut, 0x04)
    await send(dut, 0x08)

    # The leader burst is lit: time 10 flashes.
    await with_timeout(dut.ir_out.rising_edge, 10, "ms")
    start = get_sim_time("us")
    for _ in range(10):
        await dut.ir_out.rising_edge
    hz = 10 / ((get_sim_time("us") - start) / 1e6)
    dut._log.info(f"Carrier: {hz:.0f} Hz")
    assert 36_000 <= hz <= 40_000, f"carrier is {hz:.0f} Hz"

    # The leader silence: the LED must stay off for all of it.
    await dut.envelope.falling_edge
    for _ in range(int(4000 / 0.5)):  # 4 ms of ticks
        await dut.clk.rising_edge
        assert dut.ir_out.value == 0, "IR LED lit during a silence"


@cocotb.test()
async def test_one_frame_per_press(dut):
    """A frame takes 108 ms, and pressing SEND during it does nothing."""
    await power_up(dut)
    await set_address(dut, 0x04)
    busy_rose = cocotb.start_soon(time_of(dut.busy.rising_edge))
    await send(dut, 0x08)
    started = await busy_rose

    await Timer(20, "ms")
    await send(dut, 0x09)  # ignored: still busy

    ended = await with_timeout(time_of(dut.busy.falling_edge), 200, "ms")
    took = ended - started
    dut._log.info(f"Frame took {took / 1000:.3f} ms")
    assert took == 192 * UNIT_US, f"frame took {took} us, want exactly 108000"

    await Timer(50, "ms")
    assert dut.busy.value == 0, "the ignored press started a second frame"


@cocotb.test()
async def test_switches_can_change_mid_frame(dut):
    """The chip takes a snapshot at SEND, so a Pi can set up the next
    button while the current one is still going out."""
    await power_up(dut)
    await set_address(dut, 0x04)
    frame = cocotb.start_soon(record_frame(dut))
    await send(dut, 0x08)

    await Timer(5, "ms")
    await set_address(dut, 0x77)  # mid-frame: new address for next time
    dut.ui_in.value = 0x33

    assert decode_nec(await frame) == (0x04, 0x08)

    await wait_until_idle(dut)
    frame = cocotb.start_soon(record_frame(dut))
    await send(dut, 0x12)
    assert decode_nec(await frame) == (0x77, 0x12)
