/*
 * Dino Runner - a tiny VGA endless-runner game for Tiny Tapeout
 * Copyright (c) 2026 Dulanja Wijethunga
 * SPDX-License-Identifier: Apache-2.0
 *
 * 640x480 @ 60 Hz VGA (25.175 MHz clock), output on the TinyVGA Pmod.
 * Jump over the cactuses. Every pixel is computed as the beam scans,
 * so no frame buffer is needed.
 *
 * Inputs:
 *   ui_in[0]   jump / start (push button, active high)
 *   ui_in[1]   night mode (switch)
 *   ui_in[4]   Gamepad Pmod latch  \
 *   ui_in[5]   Gamepad Pmod clock   } optional: A, B or Up to jump
 *   ui_in[6]   Gamepad Pmod data   /
 */

`default_nettype none

module tt_um_dulanja33_dino (
    input  wire [7:0] ui_in,    // Dedicated inputs
    output wire [7:0] uo_out,   // Dedicated outputs
    input  wire [7:0] uio_in,   // IOs: Input path
    output wire [7:0] uio_out,  // IOs: Output path
    output wire [7:0] uio_oe,   // IOs: Enable path (active high: 0=input, 1=output)
    input  wire       ena,      // always 1 when the design is powered, so you can ignore it
    input  wire       clk,      // clock
    input  wire       rst_n     // reset_n - low to reset
);

  // ------------------------------------------------------------------
  // VGA timing
  // ------------------------------------------------------------------
  wire       hsync, vsync, video_active;
  wire [9:0] pix_x, pix_y;

  hvsync_generator hvsync_gen (
      .clk       (clk),
      .reset     (~rst_n),
      .hsync     (hsync),
      .vsync     (vsync),
      .display_on(video_active),
      .hpos      (pix_x),
      .vpos      (pix_y)
  );

  // Registered outputs (TinyVGA Pmod pinout)
  reg [1:0] R, G, B;
  reg       hsync_r, vsync_r;
  assign uo_out  = {hsync_r, B[0], G[0], R[0], vsync_r, B[1], G[1], R[1]};
  assign uio_out = 8'b0;
  assign uio_oe  = 8'b0;


  // ------------------------------------------------------------------
  // Inputs
  // ------------------------------------------------------------------
  wire gp_jump;
  gamepad_jump gamepad (
      .clk       (clk),
      .rst_n     (rst_n),
      .pmod_latch(ui_in[4]),
      .pmod_clk  (ui_in[5]),
      .pmod_data (ui_in[6]),
      .jump      (gp_jump)
  );

  reg [1:0] btn_sync;
  always @(posedge clk) btn_sync <= {btn_sync[0], ui_in[0]};
  wire jump_in = btn_sync[1] | gp_jump;
  wire night   = ui_in[1];

  // Free-running pseudo-random generator
  reg [9:0] lfsr;
  always @(posedge clk) begin
    if (~rst_n) lfsr <= 10'h2A5;
    else        lfsr <= {lfsr[8:0], lfsr[9] ^ lfsr[6]};
  end

  // ------------------------------------------------------------------
  // Game state
  // ------------------------------------------------------------------
  localparam [9:0] GROUND_Y = 10'd416;  // first row of the ground line
  localparam [9:0] CACT_W   = 10'd24;   // cactus width in pixels
  localparam [10:0] SPAWN_X = 11'd664;  // right edge when a cactus appears (640 + 24)

  reg        running, crashed;
  reg        airborne;
  reg  [6:0] dino_y;        // height of the dino above the ground (pixels)
  reg  [5:0] dino_v;        // vertical speed (signed, pixels per frame)
  reg [10:0] cx0, cx1;      // cactus right edges
  reg        act0, act1;    // cactus on screen
  reg        tall0, tall1;  // tall (48 px) or short (32 px) cactus
  reg  [9:0] gap_left;      // distance until the next cactus may spawn
  reg  [6:0] scroll;        // ground scroll position (pattern repeats every 128 px)
  reg  [2:0] frame_cnt;
  reg [11:0] score;         // 3 BCD digits
  reg        jump_prev;
  reg        hit;           // dino touched a cactus during this frame

  wire [3:0] speed = (score[11:8] >= 4'd4) ? 4'd8 : (4'd4 + {2'b00, score[9:8]});

  // One pulse per frame, just after the visible area
  wire frame_tick = (pix_y == 10'd480) && (pix_x == 10'd0);

  // Physics
  wire signed [8:0] next_y = $signed({2'b00, dino_y}) + $signed({{3{dino_v[5]}}, dino_v});

  // BCD increment of the score
  wire [3:0] s0 = score[3:0], s1 = score[7:4], s2 = score[11:8];
  wire [11:0] score_inc =
      (s0 != 4'd9) ? {s2, s1, s0 + 4'd1} :
      (s1 != 4'd9) ? {s2, s1 + 4'd1, 4'd0} :
      (s2 != 4'd9) ? {s2 + 4'd1, 8'd0} : 12'd0;

  // ------------------------------------------------------------------
  // Drawing
  // ------------------------------------------------------------------

  // Dino: 8x8 sprite drawn 4x larger (32x32) at x = 64..95
  wire [9:0] dino_s   = pix_y + {3'd0, dino_y};
  wire       dino_box = (pix_x[9:5] == 5'd2) && (dino_s[9:5] == 5'd12);  // rows 384..415 when on ground
  wire [2:0] dino_row = dino_s[4:2];
  wire [2:0] dino_col = pix_x[4:2];
  wire       legs_alt = frame_cnt[2] & running & ~airborne;
  reg  [7:0] dino_bits;
  always @(*) begin
    case (dino_row)
      3'd0: dino_bits = 8'b0000_1111;
      3'd1: dino_bits = 8'b0000_1011;
      3'd2: dino_bits = 8'b0000_1111;
      3'd3: dino_bits = 8'b1001_1100;
      3'd4: dino_bits = 8'b1111_1110;
      3'd5: dino_bits = 8'b0111_1100;
      3'd6: dino_bits = 8'b0010_0100;
      default: dino_bits = airborne ? 8'b0011_0110 : (legs_alt ? 8'b0010_0110 : 8'b0011_0100);
    endcase
  end
  wire dino_px = dino_box & dino_bits[3'd7 - dino_col];

  // Cactus shape, from its local coordinates
  //   e  = 0..23 across the cactus, gy = height above the ground
  wire [9:0] gy = (GROUND_Y - 10'd1) - pix_y;
  wire above_ground = (pix_y < GROUND_Y);
  wire arms_band  = (gy >= 10'd12) && (gy < 10'd28);
  wire cross_band = (gy >= 10'd12) && (gy < 10'd16);

  function cactus_shape(input [4:0] e, input arms, input joint);
    cactus_shape = (e[4:3] == 2'b01) ||               // trunk
                   (arms && (e < 5'd4 || e >= 5'd20)) ||  // arms
                   joint;                             // arm joint
  endfunction

  wire [10:0] d0 = cx0 - {1'b0, pix_x};
  wire [10:0] d1 = cx1 - {1'b0, pix_x};
  wire in0 = act0 && (cx0 > {1'b0, pix_x}) && (d0 <= {1'b0, CACT_W});
  wire in1 = act1 && (cx1 > {1'b0, pix_x}) && (d1 <= {1'b0, CACT_W});
  wire [4:0] e0 = d0[4:0] - 5'd1;
  wire [4:0] e1 = d1[4:0] - 5'd1;
  wire h0 = above_ground && (gy < (tall0 ? 10'd48 : 10'd32));
  wire h1 = above_ground && (gy < (tall1 ? 10'd48 : 10'd32));
  wire cact0_px = in0 && h0 && cactus_shape(e0, arms_band, cross_band);
  wire cact1_px = in1 && h1 && cactus_shape(e1, arms_band, cross_band);

  // Ground: a line plus scrolling dashes
  wire [6:0] gx = pix_x[6:0] + scroll;
  wire ground_px = (pix_y[9:1] == 9'd208) ||                         // rows 416-417
                   ((pix_y[9:1] == 9'd212) && (gx[5:3] == 3'd0)) ||  // rows 424-425
                   ((pix_y[9:1] == 9'd217) && (gx[6:4] == 3'd3));    // rows 434-435

  // Score: 3 seven-segment digits at x = 576..623, y = 32..52
  wire [3:0] px = pix_x[3:0];
  wire [4:0] py = pix_y[4:0];
  wire score_area = (pix_x[9:6] == 4'd9) && (pix_x[5:4] != 2'd3) && (pix_y[9:5] == 5'd1);
  reg [3:0] digit;
  always @(*) begin
    case (pix_x[5:4])
      2'd0:    digit = s2;
      2'd1:    digit = s1;
      default: digit = s0;
    endcase
  end
  reg [6:0] seg;  // {a, b, c, d, e, f, g}
  always @(*) begin
    case (digit)
      4'd0: seg = 7'b1111110;
      4'd1: seg = 7'b0110000;
      4'd2: seg = 7'b1101101;
      4'd3: seg = 7'b1111001;
      4'd4: seg = 7'b0110011;
      4'd5: seg = 7'b1011011;
      4'd6: seg = 7'b1011111;
      4'd7: seg = 7'b1110000;
      4'd8: seg = 7'b1111111;
      4'd9: seg = 7'b1111011;
      default: seg = 7'b0000000;
    endcase
  end
  wire col_l = (px < 4'd3);
  wire col_r = (px >= 4'd9) && (px < 4'd12);
  wire row_t = (py < 5'd3);
  wire row_m = (py >= 5'd9) && (py < 5'd12);
  wire row_b = (py >= 5'd18) && (py < 5'd21);
  wire upper = (py < 5'd12);
  wire lower = (py >= 5'd9) && (py < 5'd21);
  wire in_w  = (px < 4'd12);
  wire score_px = score_area && (
      (seg[6] && row_t && in_w) || (seg[5] && col_r && upper) ||
      (seg[4] && col_r && lower) || (seg[3] && row_b && in_w) ||
      (seg[2] && col_l && lower) || (seg[1] && col_l && upper) ||
      (seg[0] && row_m && in_w));

  // ------------------------------------------------------------------
  // Game logic, updated once per frame
  // ------------------------------------------------------------------
  wire start_press = jump_in & ~jump_prev;

  always @(posedge clk) begin
    if (~rst_n) begin
      running   <= 1'b0;
      crashed   <= 1'b0;
      airborne  <= 1'b0;
      dino_y    <= 7'd0;
      dino_v    <= 6'd0;
      cx0       <= 11'd0;
      cx1       <= 11'd0;
      act0      <= 1'b0;
      act1      <= 1'b0;
      tall0     <= 1'b0;
      tall1     <= 1'b0;
      gap_left  <= 10'd200;
      scroll    <= 7'd0;
      frame_cnt <= 3'd0;
      score     <= 12'd0;
      jump_prev <= 1'b0;
      hit       <= 1'b0;
    end else if (frame_tick) begin
      jump_prev <= jump_in;
      hit       <= 1'b0;
      frame_cnt <= frame_cnt + 3'd1;

      if (!running) begin
        if (start_press) begin
          // (Re)start the game
          running  <= 1'b1;
          crashed  <= 1'b0;
          airborne <= 1'b0;
          dino_y   <= 7'd0;
          dino_v   <= 6'd0;
          act0     <= 1'b0;
          act1     <= 1'b0;
          gap_left <= 10'd200;
          score    <= 12'd0;
        end
      end else if (hit) begin
        running <= 1'b0;
        crashed <= 1'b1;
      end else begin
        // Dino: jump and gravity
        if (airborne) begin
          if (next_y <= 0) begin
            airborne <= 1'b0;
            dino_y   <= 7'd0;
            dino_v   <= 6'd0;
          end else begin
            dino_y <= next_y[6:0];
            dino_v <= dino_v - 6'd1;
          end
        end else if (jump_in) begin
          airborne <= 1'b1;
          dino_y   <= 7'd13;
          dino_v   <= 6'd12;
        end

        // Cactuses move left and disappear off the left edge
        if (act0) begin
          if (cx0 <= {7'd0, speed}) act0 <= 1'b0;
          else cx0 <= cx0 - {7'd0, speed};
        end
        if (act1) begin
          if (cx1 <= {7'd0, speed}) act1 <= 1'b0;
          else cx1 <= cx1 - {7'd0, speed};
        end

        // Spawn a new cactus after a random gap
        if (gap_left <= {6'd0, speed}) begin
          if (!act0) begin
            act0  <= 1'b1;
            cx0   <= SPAWN_X;
            tall0 <= lfsr[0];
            gap_left <= 10'd288 + {2'b00, lfsr[8:1]};
          end else if (!act1) begin
            act1  <= 1'b1;
            cx1   <= SPAWN_X;
            tall1 <= lfsr[0];
            gap_left <= 10'd288 + {2'b00, lfsr[8:1]};
          end
        end else begin
          gap_left <= gap_left - {6'd0, speed};
        end

        scroll <= scroll + {3'd0, speed};
        if (frame_cnt == 3'd7) score <= score_inc;
      end
    end else if (video_active && dino_px && (cact0_px || cact1_px)) begin
      hit <= 1'b1;  // pixel-perfect collision while drawing
    end
  end

  // ------------------------------------------------------------------
  // Colours (2 bits per channel)
  // ------------------------------------------------------------------
  reg [5:0] color;  // {R, G, B}
  always @(*) begin
    if (dino_px)
      color = crashed ? (night ? 6'b11_11_00 : 6'b11_00_00) : (night ? 6'b11_11_11 : 6'b01_01_01);
    else if (cact0_px || cact1_px)
      color = night ? 6'b00_11_01 : 6'b00_10_00;
    else if (ground_px || score_px)
      color = night ? 6'b10_10_10 : 6'b01_01_01;
    else if (crashed)
      color = night ? 6'b10_00_00 : 6'b11_10_10;
    else
      color = night ? 6'b00_00_01 : 6'b11_11_11;
  end

  always @(posedge clk) begin
    hsync_r <= hsync;
    vsync_r <= vsync;
    if (video_active) {R, G, B} <= color;
    else              {R, G, B} <= 6'b0;
  end

  // List unused signals to keep the linter quiet
  wire _unused = &{ena, uio_in, ui_in[7], ui_in[3:2], dino_s[1:0], gx[2:0], 1'b0};

endmodule


// ----------------------------------------------------------------------
// Minimal Gamepad Pmod reader: only keeps "is A, B or Up pressed?"
// Based on the protocol of gamepad_pmod.v by Pat Deegan (Apache-2.0).
// ----------------------------------------------------------------------
module gamepad_jump (
    input  wire clk,
    input  wire rst_n,
    input  wire pmod_latch,
    input  wire pmod_clk,
    input  wire pmod_data,
    output reg  jump
);
  reg [2:0] latch_s, clk_s;
  reg [1:0] data_s;
  reg [11:0] shift;

  always @(posedge clk) begin
    if (~rst_n) begin
      latch_s <= 3'b0;
      clk_s   <= 3'b0;
      data_s  <= 2'b0;
      shift   <= 12'hFFF;
      jump    <= 1'b0;
    end else begin
      latch_s <= {latch_s[1:0], pmod_latch};
      clk_s   <= {clk_s[1:0], pmod_clk};
      data_s  <= {data_s[0], pmod_data};
      if (clk_s[1] & ~clk_s[2])
        shift <= {shift[10:0], data_s[1]};
      // shift = {b, y, select, start, up, down, left, right, a, x, l, r}
      if (latch_s[1] & ~latch_s[2])
        jump <= (shift != 12'hFFF) && (shift[11] || shift[7] || shift[3]);
    end
  end
endmodule
