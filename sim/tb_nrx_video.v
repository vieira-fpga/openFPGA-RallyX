`timescale 1ns / 1ps
//============================================================================
//  NRX_VIDEO timing -- the pixel rate the whole raster hangs off.
//
//  The board runs pixels at 18.432 MHz / 3 = 6.144 MHz. Here that is one
//  24.576 MHz clock in four: PCLK_EN, picked out of fpga_NRX's TICK counter.
//  PCLK_EN is what HVGEN counts, so if this rate is wrong every number in
//  tb_hvgen is wrong too.
//
//  POUT latches two clocks after PCLK_EN. The colour PROM it reads through
//  takes a clock to answer, and that offset is what keeps each pixel's
//  background colour paired with the sprite colour it was mixed with. Moving it
//  shifts sprites against the background by a pixel, and nothing else fails.
//============================================================================
module tb_nrx_video;

  localparam real PIXEL_HZ = 6144000.0;

  reg CLK24M = 0;
  always #20.345 CLK24M = ~CLK24M;  // 24.576 MHz

  reg [1:0] PHASE = 2'd0;
  always @(posedge CLK24M) PHASE <= PHASE + 2'd1;

  reg [8:0] HPOSi = 0, VPOSi = 0;
  wire PCLK_EN;
  wire [7:0] POUT, CPUDO;
  wire CPUDT;

  NRX_VIDEO dut (
      .CLK24M(CLK24M),
      .PHASE(PHASE),
      .HPOSi(HPOSi),
      .VPOSi(VPOSi),
      .PCLK_EN(PCLK_EN),
      .POUT(POUT),
      .CPUEN(1'b0),
      .CPUADDR(16'h0),
      .CPUDI(8'h0),
      .CPUDO(CPUDO),
      .CPUME(1'b0),
      .CPUWE(1'b0),
      .CPUDT(CPUDT),
      .ROMAD(16'h0),
      .ROMDT(8'h0),
      .ROMEN(1'b0),
      .hs_address(16'h0),
      .hs_data_in(8'h0),
      .hs_data_out(),
      .hs_write(1'b0),
      .hs_access(1'b0)
  );

  `include "check.vh"

  real t0, t1, pclk_hz;
  integer width, offset, latched;

  // Step to the CLK24M edge PCLK_EN is high for.
  task pixel;
    begin
      while (PCLK_EN !== 1'b1) @(negedge CLK24M);
      @(posedge CLK24M);
      #1;
    end
  endtask

  initial begin
    $display("NRX_VIDEO");

    repeat (4) @(posedge CLK24M);

    // ---- PCLK_EN = master / 4 = the board's pixel rate ----
    pixel;
    t0 = $realtime;
    pixel;
    t1 = $realtime;
    pclk_hz = 1.0e9 / (t1 - t0);
    check_hz("pixel rate (PCLK_EN)", pclk_hz, PIXEL_HZ, 100.0);

    width = 0;
    while (PCLK_EN !== 1'b1) @(negedge CLK24M);
    while (PCLK_EN === 1'b1) begin
      width = width + 1;
      @(negedge CLK24M);
    end
    check_i("PCLK_EN width in CLK24M clocks", width, 1);

    // ---- POUT latches two clocks after the pixel steps ----
    // count CLK24M edges from the pixel step to the edge POUT_EN is high for
    pixel;
    offset  = 0;
    latched = 0;
    while (!latched) begin
      @(negedge CLK24M);
      latched = (dut.POUT_EN === 1'b1);
      @(posedge CLK24M);
      offset = offset + 1;
    end
    check_i("POUT latch, clocks after the pixel step", offset, 2);

    report("NRX_VIDEO");
  end

  initial begin
    #10_000_000;  // 10 ms guard
    $display("FAIL  timeout");
    $finish;
  end

endmodule
