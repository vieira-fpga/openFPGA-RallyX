`timescale 1ns / 1ps
//============================================================================
//  NRX_SPRITE timing -- does the scan fit in horizontal blanking?
//
//  The sprite engine does all its work while the beam is off-screen: it walks
//  the sprite list, then the radar-dot list, then renders into the line
//  buffer, at twice the pixel rate (X2_RISE) while HBLK is asserted. If that does not finish
//  before the picture restarts, sprites drop off the right-hand side.
//
//  So the number that matters is margin: cycles available in blanking versus
//  cycles the scan actually consumes. This drives the real HVGEN raster and
//  the same oHB = (HPOS > 288) that NRX_VIDEO feeds it.
//============================================================================
module tb_nrx_sprite;

  localparam real PIXEL_HZ = 6144000.0;

  reg CLK24M = 0;
  always #20.345 CLK24M = ~CLK24M;  // 24.576 MHz

  // fpga_NRX's TICK[1:0], and the pixel step NRX_VIDEO takes from it
  reg [1:0] PHASE = 0;
  always @(posedge CLK24M) PHASE <= PHASE + 2'd1;
  wire PCLK_EN = (PHASE == 2'd0);

  wire [8:0] HPOSi, VPOSi;
  wire HBLK_hv, VBLK_hv, HSYN, VSYN;
  HVGEN hvgen (
      .HPOS(HPOSi),
      .VPOS(VPOSi),
      .CLK(CLK24M),
      .PCLK_EN(PCLK_EN),
      .iRGB(12'h0),
      .oRGB(),
      .HBLK(HBLK_hv),
      .VBLK(VBLK_hv),
      .HSYN(HSYN),
      .VSYN(VSYN)
  );

  // NRX_VIDEO's view of the raster
  wire [ 8:0] HPOS = HPOSi + 9'd2;
  wire [ 8:0] VPOS = VPOSi + (HPOSi >= 9'd504);
  wire        oHB = (HPOS > 9'd288);

  wire [10:0] SPRAADRS;
  wire [ 3:0] ARAMADRS;
  wire [11:0] SPCHRADR;
  wire [ 7:0] DROMAD;
  wire [ 8:0] SPCOL;

  NRX_SPRITE dut (
      .CLK24M  (CLK24M),
      .PHASE   (PHASE),
      .HBLK    (oHB),
      .HPOS    (HPOS),
      .VPOS    (VPOS),
      .SPRAADRS(SPRAADRS),
      .SPRADATA(16'h0000),
      .ARAMADRS(ARAMADRS),
      .ARAMDATA(8'h00),
      .SPCHRADR(SPCHRADR),
      .SPCHRDAT(8'h00),
      .DROMAD  (DROMAD),
      .DROMDT  (8'hFF),
      .SPCOL   (SPCOL)
  );

  `include "check.vh"

  real t0, t1, x2_hz;
  integer available, consumed, blank_px;
  reg done;

  // Step to the next CLK24M edge the engine acts on.
  task step;
    begin
      while (dut.X2_RISE !== 1'b1) @(negedge CLK24M);
      @(posedge CLK24M);
      #1;
    end
  endtask

  initial begin
    $display("NRX_SPRITE");

    repeat (8) @(posedge CLK24M);

    // ---- the engine's step rate: twice the pixel rate ----
    step;
    t0 = $realtime;
    step;
    t1 = $realtime;
    x2_hz = 1.0e9 / (t1 - t0);
    check_hz("engine step rate (X2_RISE)", x2_hz, PIXEL_HZ * 2.0, 200.0);

    // ---- budget: how wide is blanking? ----
    // Counted mid-pixel, two clocks after the pixel steps, so the count is not
    // sensitive to which side of the oHB transition the sampling edge lands.
    @(posedge oHB);
    blank_px = 0;
    begin : measure
      forever begin
        while (PHASE !== 2'd2) @(posedge CLK24M);
        @(posedge CLK24M);
        if (oHB !== 1'b1) disable measure;
        blank_px = blank_px + 1;
      end
    end
    check_i("blanking width (pixels)", blank_px, 95);
    available = blank_px * 2;  // the engine steps twice per pixel

    // ---- cost: cycles until the scan walks past the end of both lists ----
    @(posedge oHB);
    consumed = 0;
    done     = 1'b0;
    while (oHB === 1'b1 && !done) begin
      step;
      consumed = consumed + 1;
      if (SPRAADRS >= 11'h40) done = 1'b1;
    end

    if (!done) begin
      $display("  FAIL  scan did not reach the end of the list within blanking");
      tb_errors = tb_errors + 1;
    end else if (consumed >= available) begin
      $display("  FAIL  scan used %0d of %0d cycles -- no margin", consumed, available);
      tb_errors = tb_errors + 1;
    end else
      $display(
          "  ok    scan finished in %0d of %0d cycles (%0d spare, %0d%% margin)",
          consumed,
          available,
          available - consumed,
          (100 * (available - consumed)) / available
      );

    // ---- and it must be idle again once the picture restarts ----
    @(negedge oHB);
    step;
    step;
    check_i("SPRAADRS reset for the next line", SPRAADRS, 11'h14);

    report("NRX_SPRITE");
  end

  initial begin
    #10_000_000;  // 10 ms guard
    $display("FAIL  timeout");
    $finish;
  end

endmodule
