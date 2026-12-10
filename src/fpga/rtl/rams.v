// Memory primitives for the game. Every port runs on the one game clock, CL
// (CLK24M), and a port's CE says which clocks it acts on, so a RAM the CPU
// owns only moves on the CPU's T-states. Reads are registered: data appears
// one enabled clock after the address.


// Single-port RAM.
module GSPRAM #(
    parameter AW,
    parameter DW
) (
    input                 CL,
    input                 CE,
    input      [(AW-1):0] AD,
    input                 WE,
    input      [(DW-1):0] DI,
    output reg [(DW-1):0] DO
);

  reg [(DW-1):0] core[0:((2**AW)-1)];

  always @(posedge CL) begin
    if (CE) begin
      DO <= core[AD];
      if (WE) core[AD] <= DI;
    end
  end

endmodule


// Dual-port RAM: port 0 reads every clock (the video side), port 1 reads and
// writes on CE1 (the CPU side). Both ports return the old data on a write.
// Quartus builds this as two simple dual-port M10Ks sharing the write port;
// returning the written data instead would put port 1's read in logic.
module GDPRAM #(
    parameter AW,
    parameter DW
) (
    input                 CL,
    input      [(AW-1):0] AD0,
    output reg [(DW-1):0] DO0,

    input                 CE1,
    input      [(AW-1):0] AD1,
    input                 WE1,
    input      [(DW-1):0] DI1,
    output reg [(DW-1):0] DO1
);

  reg [(DW-1):0] core[0:((2**AW)-1)];

  always @(posedge CL) DO0 <= core[AD0];

  always @(posedge CL) begin
    if (CE1) begin
      DO1 <= core[AD1];
      if (WE1) core[AD1] <= DI1;
    end
  end

endmodule


// Sprite line buffer. Port 0 reads on CE0, and on a clock with WE0 also set it
// clears the address instead, returning 0. Port 1 writes on CE1. CE0 and CE1
// must never be high together: the two writes share the one write port of a
// simple dual-port M10K, which is what Quartus infers when only one port reads.
module GLINEBUF #(
    parameter AW,
    parameter DW
) (
    input             CL,
    input             CE0,
    input  [(AW-1):0] AD0,
    input             WE0,
    output [(DW-1):0] DO0,

    input            CE1,
    input [(AW-1):0] AD1,
    input            WE1,
    input [(DW-1):0] DI1
);

  reg [(DW-1):0] core[0:((2**AW)-1)];

  wire we = CE0 ? WE0 : (CE1 & WE1);
  wire [(AW-1):0] wa = CE0 ? AD0 : AD1;
  wire [(DW-1):0] wd = CE0 ? {DW{1'b0}} : DI1;

  always @(posedge CL) if (we) core[wa] <= wd;

  reg [(DW-1):0] q;
  reg            cleared;

  always @(posedge CL) begin
    if (CE0) begin
      q <= core[AD0];
      cleared <= WE0;
    end
  end

  assign DO0 = cleared ? {DW{1'b0}} : q;

endmodule


// ROM loaded at boot: port 1 writes the downloaded image, port 0 reads on CE0.
module DLROM #(
    parameter AW,
    parameter DW
) (
    input                 CL,
    input                 CE0,
    input      [(AW-1):0] AD0,
    output reg [(DW-1):0] DO0,

    input [(AW-1):0] AD1,
    input [(DW-1):0] DI1,
    input            WE1
);

  reg [(DW-1):0] core[0:((2**AW)-1)];

  always @(posedge CL) if (CE0) DO0 <= core[AD0];
  always @(posedge CL) if (WE1) core[AD1] <= DI1;

endmodule
