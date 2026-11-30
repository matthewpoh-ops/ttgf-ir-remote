![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# NEC IR Remote

An infrared remote-control transmitter chip for [Tiny Tapeout](https://tinytapeout.com)
(GF180, wafer.space). It sends the NEC protocol, which many TVs, fans and LED lights
understand.

Set an 8-bit device address and press LOAD_ADDR, then set an 8-bit command and press
SEND. The chip sends one NEC frame on `IR_OUT`, modulated at 38 kHz, ready to drive an
IR LED through a transistor. Its inputs are plain pins, so a Raspberry Pi's GPIO can
drive it as easily as switches and buttons can.

- [How it works and how to test it](docs/info.md)
- [The design](src/project.v)
- [The tests](test/test.py) decode the output the way a TV's receiver would

| Pin | Name | |
|---|---|---|
| `ui[7:0]` | DATA | Address or command byte |
| `uio[0]` | LOAD_ADDR | Rising edge stores DATA as the address |
| `uio[1]` | SEND | Rising edge sends {address, ~address, DATA, ~DATA} |
| `uo[0]` | IR_OUT | 38.46 kHz modulated bursts, for the IR LED |
| `uo[1]` | ENVELOPE | The bursts without the carrier |
| `uo[2]` | BUSY | High for the 108 ms frame; SEND is ignored meanwhile |

Clock: 2 MHz.

## Run the tests

```bash
cd test
pip install -r requirements.txt   # cocotb, pytest; also needs Icarus Verilog
make
```

## Resources

- [Tiny Tapeout FAQ](https://tinytapeout.com/faq/)
- [Digital design lessons](https://tinytapeout.com/digital_design/)
- [Build your design locally](https://www.tinytapeout.com/guides/local-hardening/)
