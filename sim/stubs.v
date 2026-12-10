`timescale 1ns / 1ps
//============================================================================
//  Simulation-only stand-ins for things Icarus cannot elaborate.
//  Never listed in ap_core.qsf; simulation only.
//
//  T80s is VHDL, which Icarus cannot read, so the Verilog benches get this
//  inert stand-in -- see the CPU note in sim/README.
//============================================================================

// Inert Z80. Holds every bus strobe inactive so the surrounding glue is quiet;
// the CPU testbench measures the enable feeding CEN, not the core.
module T80s #(
    parameter T2Write = 1
) (
    input         RESET_n,
    input         CLK,
    input         CEN,
    input         OUT0,
    input         WAIT_n,
    input         INT_n,
    input         NMI_n,
    input         BUSRQ_n,
    input  [ 7:0] DI,
    output        M1_n,
    output        MREQ_n,
    output        IORQ_n,
    output        RD_n,
    output        WR_n,
    output        RFSH_n,
    output        HALT_n,
    output        BUSAK_n,
    output [15:0] A,
    output [ 7:0] DO
);

  assign M1_n    = 1'b1;
  assign MREQ_n  = 1'b1;
  assign IORQ_n  = 1'b1;
  assign RD_n    = 1'b1;
  assign WR_n    = 1'b1;
  assign RFSH_n  = 1'b1;
  assign HALT_n  = 1'b1;
  assign BUSAK_n = 1'b1;
  assign A       = 16'h0000;
  assign DO      = 8'h00;

endmodule
