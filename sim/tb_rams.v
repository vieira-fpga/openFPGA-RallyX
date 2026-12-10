`timescale 1ns / 1ps
//============================================================================
//  rams.v timing -- read latency and clock enables of the memory primitives.
//
//  Every read port here is registered: data lands exactly one enabled clock
//  after the address, never combinationally and never two clocks late. The
//  video pipeline is built around that single cycle -- NRX_VIDEO's
//  HPOS = HPOSi + 2 and core_top's H_OFF = 1 are both compensating for fetch
//  latency -- so if a primitive ever changed to unregistered or
//  extra-registered output, the picture would shift and nothing else would
//  complain.
//
//  Every port shares one clock and acts only on clocks its enable is high, so
//  a port the CPU owns moves on the CPU's T-states and holds in between.
//============================================================================
module tb_rams;

  reg CLK = 0;
  always #10 CLK = ~CLK;  // 50 MHz, arbitrary -- latency is in cycles

  `include "check.vh"

  // ---------------- DLROM: downloadable ROM, read port + write port ----------
  reg  [7:0] rom_ad = 0;
  reg        rom_ce = 1;
  wire [7:0] rom_do;
  reg [7:0] rom_wad = 0, rom_wdt = 0;
  reg rom_we = 0;
  DLROM #(8, 8) rom (
      .CL (CLK),
      .CE0(rom_ce),
      .AD0(rom_ad),
      .DO0(rom_do),
      .AD1(rom_wad),
      .DI1(rom_wdt),
      .WE1(rom_we)
  );

  // ---------------- GSPRAM: single-port work RAM -----------------------------
  reg [7:0] sp_ad = 0, sp_di = 0;
  reg        sp_we = 0;
  reg        sp_ce = 1;
  wire [7:0] sp_do;
  GSPRAM #(8, 8) spram (
      .CL(CLK),
      .CE(sp_ce),
      .AD(sp_ad),
      .WE(sp_we),
      .DI(sp_di),
      .DO(sp_do)
  );

  // ---------------- GDPRAM: dual-port video RAM ------------------------------
  reg  [7:0] dp_ad0 = 0;
  wire [7:0] dp_do0;
  reg [7:0] dp_ad1 = 0, dp_di1 = 0;
  reg        dp_we1 = 0;
  reg        dp_ce1 = 1;
  wire [7:0] dp_do1;
  GDPRAM #(8, 8) dpram (
      .CL (CLK),
      .AD0(dp_ad0),
      .DO0(dp_do0),
      .CE1(dp_ce1),
      .AD1(dp_ad1),
      .WE1(dp_we1),
      .DI1(dp_di1),
      .DO1(dp_do1)
  );

  // ---------------- GLINEBUF: the sprite line buffer -------------------------
  reg  [9:0] lb_ad0 = 0;
  reg        lb_we0 = 0;
  reg        lb_ce0 = 1;
  wire [8:0] lb_do0;
  reg  [9:0] lb_ad1 = 0;
  reg        lb_we1 = 0;
  reg        lb_ce1 = 1;
  reg  [8:0] lb_di1 = 0;
  GLINEBUF #(10, 9) lbuf (
      .CL (CLK),
      .CE0(lb_ce0),
      .AD0(lb_ad0),
      .WE0(lb_we0),
      .DO0(lb_do0),
      .CE1(lb_ce1),
      .AD1(lb_ad1),
      .WE1(lb_we1),
      .DI1(lb_di1)
  );

  integer i;

  initial begin
    $display("rams.v");

    // ---- DLROM: load through the write port, read back on the read port ----
    for (i = 0; i < 8; i = i + 1) begin
      @(negedge CLK);
      rom_wad = i[7:0];
      rom_wdt = 8'hA0 + i[7:0];
      rom_we  = 1;
    end
    @(negedge CLK);
    rom_we = 0;

    // latency proper: settle on one address, switch to another, and confirm
    // the output still holds the OLD value until a clock edge has passed
    @(negedge CLK);
    rom_ad = 8'd0;
    @(posedge CLK);
    @(negedge CLK);
    check_i("DLROM data at address 0", rom_do, 8'hA0);

    @(negedge CLK);
    rom_ad = 8'd3;  // new address, no clock yet
    #1;
    check_i("DLROM holds old data before the clock", rom_do, 8'hA0);
    @(posedge CLK);
    @(negedge CLK);
    check_i("DLROM data one clock later", rom_do, 8'hA3);

    // with CE0 low the read port ignores the clock
    @(negedge CLK);
    rom_ce = 0;
    rom_ad = 8'd5;
    repeat (3) @(posedge CLK);
    @(negedge CLK);
    check_i("DLROM holds while CE0 is low", rom_do, 8'hA3);
    rom_ce = 1;
    @(posedge CLK);
    @(negedge CLK);
    check_i("DLROM reads on the next enabled clock", rom_do, 8'hA5);

    // ---- GSPRAM: registered read, and read-before-write on a collision ----
    @(negedge CLK);
    sp_ad = 8'd10;
    sp_di = 8'h5A;
    sp_we = 1;
    @(posedge CLK);
    @(negedge CLK);
    sp_we = 0;
    @(negedge CLK);
    sp_ad = 8'd10;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GSPRAM stored value", sp_do, 8'h5A);

    @(negedge CLK);
    sp_ad = 8'd10;
    sp_di = 8'h77;
    sp_we = 1;
    @(posedge CLK);
    @(negedge CLK);
    sp_we = 0;
    check_i("GSPRAM read-during-write returns old data", sp_do, 8'h5A);
    @(negedge CLK);
    sp_ad = 8'd10;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GSPRAM write did land", sp_do, 8'h77);

    // a write with CE low never lands
    @(negedge CLK);
    sp_ce = 0;
    sp_di = 8'h11;
    sp_we = 1;
    repeat (3) @(posedge CLK);
    @(negedge CLK);
    sp_we = 0;
    sp_ce = 1;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GSPRAM ignores a write while CE is low", sp_do, 8'h77);

    // ---- GDPRAM: port 1 writes on CE1, port 0 reads every clock ----
    @(negedge CLK);
    dp_ad1 = 8'd20;
    dp_di1 = 8'h3C;
    dp_we1 = 1;
    @(posedge CLK);
    @(negedge CLK);
    dp_we1 = 0;
    dp_ad0 = 8'd20;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GDPRAM port 1 reads back the data it wrote", dp_do1, 8'h3C);
    check_i("GDPRAM cross-port read", dp_do0, 8'h3C);

    @(negedge CLK);
    dp_ce1 = 0;
    dp_di1 = 8'hC3;
    dp_we1 = 1;
    repeat (3) @(posedge CLK);
    @(negedge CLK);
    dp_we1 = 0;
    dp_ce1 = 1;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GDPRAM ignores a port 1 write while CE1 is low", dp_do0, 8'h3C);

    // ---- GLINEBUF: write on port 1, read (and clear) on port 0 ----
    // The two ports share one write port, so CE0 and CE1 take turns here as
    // they do in the sprite engine.
    @(negedge CLK);
    lb_ce0 = 0;
    lb_ad1 = 10'd100;
    lb_di1 = 9'h155;
    lb_we1 = 1;
    @(posedge CLK);
    @(negedge CLK);
    lb_we1 = 0;
    lb_ce1 = 0;

    lb_ce0 = 1;
    lb_ad0 = 10'd100;
    lb_we0 = 0;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GLINEBUF read-back", lb_do0, 9'h155);

    // reading with WE0 asserted returns 0 and writes zero back: the line
    // buffer self-clears
    lb_we0 = 1;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GLINEBUF returns 0 on the clearing read", lb_do0, 9'h0);
    lb_we0 = 0;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GLINEBUF self-cleared after read", lb_do0, 9'h0);

    // port 1 writes only on CE1
    lb_ce0 = 0;
    lb_di1 = 9'h0AA;
    lb_we1 = 1;
    repeat (3) @(posedge CLK);
    @(negedge CLK);
    lb_we1 = 0;
    lb_ce0 = 1;
    @(posedge CLK);
    @(negedge CLK);
    check_i("GLINEBUF ignores a port 1 write while CE1 is low", lb_do0, 9'h0);

    report("rams.v");
  end

  initial begin
    #200_000;
    $display("FAIL  timeout");
    $finish;
  end

endmodule
