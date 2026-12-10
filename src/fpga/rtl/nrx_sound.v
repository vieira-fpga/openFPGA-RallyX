/**************************************************************
    FPGA New Rally-X (Sound Part)
***************************************************************/
// One voice: steps its phase counter and scales the wave sample on each EN.
module NPSG_VOICE (
    input        clk,
    input        en,
    output [3:0] out,

    input [19:0] freq,
    input [ 3:0] vol,
    input [ 2:0] vn,

    output [7:0] waveaddr,
    input  [3:0] wavedata
);

  reg [19:0] counter = 20'h0;
  reg [ 7:0] outreg0;

  assign waveaddr = {vn, counter[19:15]};
  assign out = outreg0[7:4];

  always @(posedge clk) begin
    if (en) begin
      outreg0 <= ({4'b0000, wavedata} * {4'b0000, vol});
      counter <= counter + freq;
    end
  end

endmodule


// Wave ROM shared by the three voices in turn: reads on RD_EN, and on WR_EN
// takes the byte read and moves on to the next voice's address.
module NPSG_WAV (
    input clk,
    input rd_en,
    input wr_en,
    input [7:0] a0,
    input [7:0] a1,
    input [7:0] a2,

    output reg [3:0] d0,
    output reg [3:0] d1,
    output reg [3:0] d2,

    input  [7:0] ROMAD,
    input  [3:0] ROMDT,
    input    ROMEN
);

  reg  [1:0] ph = 0;

  reg  [7:0] ad = 8'd0;
  wire [3:0] dt;
  DLROM #(8, 4) wrom (
      .CL (clk),
      .CE0(rd_en),
      .AD0(ad),
      .DO0(dt),
      .AD1(ROMAD),
      .DI1(ROMDT),
      .WE1(ROMEN)
  );

  always @(posedge clk) begin
    if (wr_en)
      case (ph)
        0: begin
          d2 <= dt;
          ad <= a0;
          ph <= 1;
        end
        1: begin
          d0 <= dt;
          ad <= a1;
          ph <= 2;
        end
        2: begin
          d1 <= dt;
          ad <= a2;
          ph <= 0;
        end
        default: ;
      endcase
  end

endmodule


module NRX_SOUND (
    input            CLK24M,
    input      [7:0] TICK,    // CLK24M clock count, from fpga_NRX
    input            CPUEN,   // CPU T-state enable
    input            RESET,
    output reg [7:0] SND,

    input  [4:0] AD,
    input  [3:0] DI,
    input    WR,

    input BANG,

    input [15:0] ROMAD,
    input  [7:0] ROMDT,
    input    ROMEN
);

  // The voices step at 96 kHz, CLK24M / 256. The wave ROM runs eight times
  // faster, reading at mid-period and handing over at the end, where the old
  // 768 kHz clock divided from CLK24M rose and fell.
  wire SCLK_EN = (TICK == 8'd127);
  wire WAV_RD_EN = (TICK[4:0] == 5'd15);
  wire WAV_WR_EN = (TICK[4:0] == 5'd31);

  wire [7:0] wa0, wa1, wa2;
  wire [3:0] wd0, wd1, wd2;
  NPSG_WAV waverom (
      .clk  (CLK24M),
      .rd_en(WAV_RD_EN),
      .wr_en(WAV_WR_EN),
      .a0   (wa0),
      .a1   (wa1),
      .a2   (wa2),
      .d0   (wd0),
      .d1   (wd1),
      .d2   (wd2),
      .ROMAD(ROMAD[7:0]),
      .ROMDT(ROMDT[3:0]),
      .ROMEN(ROMEN & (ROMAD[15:8] == 8'h51))
  );

  wire [5:0] bang_out;
  NRX_BANG bang_sound (
      .CLK24M(CLK24M),
      .RESET(RESET),
      .BANG(BANG),
      .OUT(bang_out)
  );

  reg [19:0] f0;
  reg [15:0] fq1, fq2;
  reg [3:0] v0, v1, v2;
  reg [2:0] n0, n1, n2;

  wire [19:0] f1 = {fq1, 4'b0000};
  wire [19:0] f2 = {fq2, 4'b0000};

  wire [3:0] o0, o1, o2;

  NPSG_VOICE voice0 (
      .clk     (CLK24M),
      .en      (SCLK_EN),
      .out     (o0),
      .freq    (f0),
      .vol     (v0),
      .vn      (n0),
      .waveaddr(wa0),
      .wavedata(wd0)
  );
  NPSG_VOICE voice1 (
      .clk     (CLK24M),
      .en      (SCLK_EN),
      .out     (o1),
      .freq    (f1),
      .vol     (v1),
      .vn      (n1),
      .waveaddr(wa1),
      .wavedata(wd1)
  );
  NPSG_VOICE voice2 (
      .clk     (CLK24M),
      .en      (SCLK_EN),
      .out     (o2),
      .freq    (f2),
      .vol     (v2),
      .vn      (n2),
      .waveaddr(wa2),
      .wavedata(wd2)
  );

  always @(posedge CLK24M)
    if (SCLK_EN)
      SND <= {2'b0, bang_out} + {4'b0000, o0} + {4'b0000, o1} + {4'b0000, o2};

  always @(posedge CLK24M) begin
    if (CPUEN & WR)
      case (AD)

        5'h05: n0 <= DI[2:0];
        5'h0A: n1 <= DI[2:0];
        5'h0F: n2 <= DI[2:0];

        5'h10: f0[3:0] <= DI;
        5'h11: f0[7:4] <= DI;
        5'h12: f0[11:8] <= DI;
        5'h13: f0[15:12] <= DI;
        5'h14: f0[19:16] <= DI;
        5'h15: v0 <= DI;

        5'h16: fq1[3:0] <= DI;
        5'h17: fq1[7:4] <= DI;
        5'h18: fq1[11:8] <= DI;
        5'h19: fq1[15:12] <= DI;
        5'h1A: v1 <= DI;

        5'h1B: fq2[3:0] <= DI;
        5'h1C: fq2[7:4] <= DI;
        5'h1D: fq2[11:8] <= DI;
        5'h1E: fq2[15:12] <= DI;
        5'h1F: v2 <= DI;

        default: ;

      endcase
  end

endmodule
