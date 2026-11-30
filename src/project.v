/*
 * Copyright (c) 2026 Matthew Poh
 * SPDX-License-Identifier: Apache-2.0
 *
 * IR remote-control transmitter — NEC protocol (most TVs, aircons, fans).
 *
 * How you use it (by hand on the demo board, or from a Raspberry Pi's GPIO):
 *   1. Set the 8 data switches (ui_in) to the device's ADDRESS, pulse LOAD_ADDR.
 *   2. Set the 8 data switches to the button's COMMAND, pulse SEND.
 *   3. The chip sends one NEC frame on IR_OUT: drive an IR LED from it
 *      through a transistor. BUSY is high until another SEND will be taken.
 *
 * One NEC frame, in "units" of 562.5 us:
 *   leader burst 16 | silence 8 | 32 bits | stop burst 1 | gap 71   = 192 units = 108 ms
 *   each bit:  burst 1, then silence 1 (a '0') or silence 3 (a '1')
 *   the 32 bits, lowest bit first: address, ~address, command, ~command
 * A "burst" is the IR LED flashing at 38 kHz; the TV's receiver only
 * listens for light flashing at that rate, which is how it ignores daylight.
 */

`default_nettype none

module tt_um_matthewpoh_ir_remote (
    input  wire [7:0] ui_in,    // DATA[7:0]: address or command byte
    output wire [7:0] uo_out,   // [0] IR_OUT, [1] ENVELOPE, [2] BUSY
    input  wire [7:0] uio_in,   // [0] LOAD_ADDR, [1] SEND
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,   // all bidirectional pins are inputs
    input  wire       ena,      // always 1 when the design is powered
    input  wire       clk,      // 2 MHz
    input  wire       rst_n     // low to reset
);

  // ---- Timing ----------------------------------------------------------
  // At 2 MHz, one NEC unit (562.5 us) is exactly 1125 clock ticks.
  localparam [10:0] UNIT_LAST    = 11'd1124;  // count 0..1124 = 1125 ticks
  localparam [4:0]  CARRIER_LAST = 5'd25;     // flip every 26 ticks: 2 MHz / 52 = 38.46 kHz

  localparam [6:0] LEAD_MARK_UNITS  = 7'd16;  // 9 ms
  localparam [6:0] LEAD_SPACE_UNITS = 7'd8;   // 4.5 ms
  localparam [6:0] ONE_SPACE_UNITS  = 7'd3;
  localparam [6:0] ZERO_SPACE_UNITS = 7'd1;
  localparam [6:0] GAP_UNITS        = 7'd71;  // pads every frame to 108 ms

  // ---- States (what the chip is doing right now) -----------------------
  localparam [2:0] S_IDLE       = 3'd0,
                   S_LEAD_MARK  = 3'd1,
                   S_LEAD_SPACE = 3'd2,
                   S_BIT_MARK   = 3'd3,
                   S_BIT_SPACE  = 3'd4,
                   S_STOP_MARK  = 3'd5,
                   S_GAP        = 3'd6;

  // ---- Buttons ---------------------------------------------------------
  // A button (or a Pi's pin) changes whenever it likes, not in step with our
  // clock. Each one passes through two flip-flops (a "synchroniser") before
  // we trust it; the third remembers last tick's value so we can spot the
  // moment it goes from 0 to 1 (a "rising edge").
  // No debouncing is needed: a bouncing SEND only repeats while BUSY,
  // and BUSY ignores it; a bouncing LOAD_ADDR loads the same byte again.
  reg [2:0] send_sync;
  reg [2:0] load_sync;

  always @(posedge clk) begin
    if (!rst_n) begin
      send_sync <= 3'b000;
      load_sync <= 3'b000;
    end else begin
      send_sync <= {send_sync[1:0], uio_in[1]};
      load_sync <= {load_sync[1:0], uio_in[0]};
    end
  end

  wire send_pressed = send_sync[1] & ~send_sync[2];
  wire load_pressed = load_sync[1] & ~load_sync[2];

  // ---- The frame sender ------------------------------------------------
  reg [2:0]  state;
  reg [10:0] tick;        // clock ticks into the current unit
  reg [6:0]  units_left;  // units left in the current state
  reg [4:0]  bit_count;   // which of the 32 bits we are on
  reg [7:0]  address;     // set by LOAD_ADDR
  reg [7:0]  tx_address;  // snapshots taken at SEND, so the switches can
  reg [7:0]  tx_command;  // change while the frame is still going out

  wire unit_done  = (tick == UNIT_LAST);
  wire state_done = unit_done && (units_left == 7'd1);

  // The bit going out now. Rather than store all 32 bits, work each one out:
  //   bit_count 0-7 address, 8-15 address inverted,
  //            16-23 command, 24-31 command inverted.
  // So bit_count[4] picks the byte, bit_count[3] says "inverted",
  // and bit_count[2:0] picks the bit within the byte.
  wire [7:0] tx_byte = bit_count[4] ? tx_command : tx_address;
  wire       tx_bit  = tx_byte[bit_count[2:0]] ^ bit_count[3];

  always @(posedge clk) begin
    if (!rst_n) begin
      state      <= S_IDLE;
      tick       <= 11'd0;
      units_left <= 7'd0;
      bit_count  <= 5'd0;
      address    <= 8'd0;
      tx_address <= 8'd0;
      tx_command <= 8'd0;
    end else begin

      if (load_pressed)
        address <= ui_in;

      if (state == S_IDLE) begin
        if (send_pressed) begin
          tx_address <= address;
          tx_command <= ui_in;
          bit_count  <= 5'd0;
          tick       <= 11'd0;
          units_left <= LEAD_MARK_UNITS;
          state      <= S_LEAD_MARK;
        end
      end else begin
        tick <= unit_done ? 11'd0 : tick + 11'd1;

        if (!state_done) begin
          if (unit_done)
            units_left <= units_left - 7'd1;
        end else begin
          case (state)
            S_LEAD_MARK: begin
              state      <= S_LEAD_SPACE;
              units_left <= LEAD_SPACE_UNITS;
            end
            S_LEAD_SPACE: begin
              state      <= S_BIT_MARK;
              units_left <= 7'd1;
            end
            S_BIT_MARK: begin
              state      <= S_BIT_SPACE;
              units_left <= tx_bit ? ONE_SPACE_UNITS : ZERO_SPACE_UNITS;
            end
            S_BIT_SPACE: begin
              units_left <= 7'd1;
              if (bit_count == 5'd31) begin
                state <= S_STOP_MARK;
              end else begin
                bit_count <= bit_count + 5'd1;
                state     <= S_BIT_MARK;
              end
            end
            S_STOP_MARK: begin
              state      <= S_GAP;
              units_left <= GAP_UNITS;
            end
            default: begin  // S_GAP, and any state we should never be in
              state      <= S_IDLE;
              units_left <= 7'd0;
            end
          endcase
        end
      end
    end
  end

  // ---- 38 kHz carrier --------------------------------------------------
  reg [4:0] carrier_tick;
  reg       carrier;

  always @(posedge clk) begin
    if (!rst_n) begin
      carrier_tick <= 5'd0;
      carrier      <= 1'b0;
    end else if (carrier_tick == CARRIER_LAST) begin
      carrier_tick <= 5'd0;
      carrier      <= ~carrier;
    end else begin
      carrier_tick <= carrier_tick + 5'd1;
    end
  end

  // ---- Outputs ---------------------------------------------------------
  wire envelope = (state == S_LEAD_MARK) || (state == S_BIT_MARK) || (state == S_STOP_MARK);
  wire busy     = (state != S_IDLE);
  wire ir_out   = envelope & carrier;

  assign uo_out  = {5'b00000, busy, envelope, ir_out};
  assign uio_out = 8'h00;
  assign uio_oe  = 8'h00;

  wire _unused = &{ena, uio_in[7:2], 1'b0};

endmodule
