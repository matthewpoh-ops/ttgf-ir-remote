<!---
This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

An infrared remote-control transmitter for the NEC protocol, which many TVs,
fans and LED lights understand.

Load an 8-bit device address, then send an 8-bit command. The chip sends one
NEC frame: a 9 ms leader burst, 4.5 ms of silence, 32 bits (address,
inverted address, command, inverted command, lowest bit first) and a stop
burst. A bit is a 562.5 us burst followed by 562.5 us of silence for a 0 or
1687.5 us for a 1. Bursts are modulated at 38.46 kHz. Every frame is padded to
108 ms, and SEND is ignored until it finishes.

The address and command are captured when the buttons are pressed, so the
data pins may change while a frame is going out.

## How to test

Set the clock to 2 MHz.

1. Set `ui_in` to the address, then pulse `uio[0]` (LOAD_ADDR).
2. Set `ui_in` to the command, then pulse `uio[1]` (SEND).
3. `uo[2]` (BUSY) goes high for 108 ms. `uo[1]` (ENVELOPE) shows the bursts and `uo[0]` (IR_OUT) the 38 kHz
   modulated signal.

Example: address 0x00, command 0x45 is a common TV power button.

## External hardware

A 940 nm IR LED driven from IR_OUT through an NPN transistor and a resistor.
An IR receiver module (TSOP38238 or similar) to check the signal.
