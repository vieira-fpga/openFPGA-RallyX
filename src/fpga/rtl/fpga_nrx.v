/**************************************************************
    FPGA New Rally-X (Main part)
***************************************************************/
module fpga_NRX (
    input RESET,  // RESET
    input CLK24M, // Clock 24.576MHz

    input [8:0] HP,  // VIDEO H-POSITION input
    input [8:0] VP,  // VIDEO V-POSITION input
    output PCLK_EN,  // high for the CLK24M clock HP/VP and POUT step on
    output [7:0] POUT,  // PIXEL Color output

    output [7:0] SND,  // Sound (unsigned PCM)

    input [7:0] DSW,   // DipSW
    input [7:0] CTR1,  // Controler (Negative logic)
    input [7:0] CTR2,

    output [1:0] LAMP,  // Lamp output

    input  [15:0]  ROMAD,  // Downloaded ROM image, on CLK24M
    input   [7:0] ROMDT,
    input    ROMEN,

    input pause,

    input  [15:0] hs_address,
    input  [7:0] hs_data_in,
    output [7:0] hs_data_out,
    input    hs_write,
    input    hs_access
);


  //--------------------------------------------------
  //  Timing
  //--------------------------------------------------
  // Everything runs on CLK24M. TICK counts its clocks, and each slower part of
  // the board acts only on the clocks its enable picks out of it: the CPU on
  // one in 8 (3.072 MHz), the pixel on one in 4 (6.144 MHz), the sound on one
  // in 256 (96 kHz). The counter starts at 0 and never resets, so those parts
  // keep the same phase against each other from power-up on.
  reg [7:0] TICK = 8'd0;
  always @(posedge CLK24M) TICK <= TICK + 8'd1;

  wire CCLK_EN = (TICK[2:0] == 3'd3);  // one Z80 T-state


  //--------------------------------------------------
  //  CPU
  //--------------------------------------------------
  // memory access signals
  wire rd, wr, me, ie, rf, m1;
  wire [15:0] ad;
  wire [7:0] odt, viddata;

  wire       mx = rf & (~me);
  wire       mr = mx & (~rd);
  wire       mw = mx & (~wr);

  // interrupt signal/vector generator & other latches
  reg        inte = 1'b0;
  reg        intl = 1'b0;
  reg  [7:0] intv = 8'h0;

  reg        bang = 1'b0;

  reg        lp0r = 1'b0;
  reg        lp1r = 1'b0;
  assign LAMP = {lp1r, lp0r};

  wire vblk = (VP == 224) & (HP <= 8);

  wire lat_Wce = (ad[15:4] == 12'hA18) & mw;

  wire bngw = (lat_Wce & (ad[3:0] == 4'h0));
  wire iewr = (lat_Wce & (ad[3:0] == 4'h1));
  wire flip = (lat_Wce & (ad[3:0] == 4'h3));
  wire lp0w = (lat_Wce & (ad[3:0] == 4'h4));
  wire lp1w = (lat_Wce & (ad[3:0] == 4'h5));
  wire iowr = ((~wr) & (~ie) & m1);

  always @(posedge CLK24M) begin
    if (CCLK_EN) begin
      if (iowr) intv <= odt;
      if (vblk) intl <= 1'b1;
      if (iewr) begin
        inte <= odt[0];
        intl <= 1'b0;
      end
      if (bngw) bang <= odt[0];
      if (lp0w) lp0r <= odt[0];
      if (lp1w) lp1r <= odt[0];
    end
  end

  wire irq_n = ~(intl & inte);


  // NVC285, the Z80 sync bus controller. The CPU shares the RAM and I/O bus
  // ($8000-$FFFF) with the video in alternate T-states: 2H low is the CPU's,
  // 2H high the video's. A read whose T2 lands in a video T-state gets one wait
  // state, so its data is always sampled from the 285's latch. Writes and ROM
  // reads never wait. h2 is 2H as the CPU sees it, one T-state per level.
  // docs/game/sync-buss-controller-board/ has the schematic reading.
  reg  h2 = 1'b0;
  always @(posedge CLK24M) if (CCLK_EN) h2 <= ~h2;

  wire       wreq = mr & ad[15] & h2;


  // address decoders
  wire       rom_Rce = ((ad[15:14] == 2'b00) & mr);  // $0000-$3FFF(R)
  wire       ram_Rce = ((ad[15:11] == 5'b1001_1) & mr);  // $9800-$9FFF(R)
  wire       ram_Wce = ((ad[15:11] == 5'b1001_1) & mw);  // $9800-$9FFF(W)
  wire       inp_Rce = ((ad[15:12] == 4'b1010) & mr);  // $A000-$AFFF(R)
  wire       snd_Wce = ((ad[15:8] == 8'b1010_0001) & mw);  // $A100-$A1FF(W)
  wire       vid_Rce;


  wire [7:0] romdata;
  DLROM #(14, 8) cpurom (
      .CL (CLK24M),
      .CE0(CCLK_EN),
      .AD0(ad[13:0]),
      .DO0(romdata),
      .AD1(ROMAD[13:0]),
      .DI1(ROMDT),
      .WE1(ROMEN & (ROMAD[15:14] == 2'b00))
  );

  // Work RAM (2KB)
  wire [7:0] ramdata;
  GSPRAM #(11, 8) workram (
      .CL(CLK24M),
      .CE(CCLK_EN),
      .AD(ad[10:0]),
      .WE(ram_Wce),
      .DI(odt),
      .DO(ramdata)
  );


  // Controler/DipSW input
  wire [7:0] in0data = CTR1;
  wire [7:0] in1data = CTR2;
  wire [7:0] in2data = DSW;
  wire [7:0] inpdata = ad[8] ? in2data : ad[7] ? in1data : in0data;


  // databus selector
  wire [7:0] romd = rom_Rce ? romdata : 8'h00;
  wire [7:0] ramd = ram_Rce ? ramdata : 8'h00;
  wire [7:0] vidd = vid_Rce ? viddata : 8'h00;
  wire [7:0] inpd = inp_Rce ? inpdata : 8'h00;
  wire [7:0] irqv = ((~m1) & (~ie)) ? intv : 8'h00;

  wire [7:0] idt = romd | ramd | irqv | vidd | inpd;


  // T2Write(0): WR_n asserts in T3, the bus timing this board's RAM glue expects.
  // OUT0(0): OUT (C),0 drives 0, as the NMOS Z80 on the Namco board does.
  // WAIT_n: pause stands in for the board's freeze switch (DIP 8), which grounds
  // the same /WAIT line the 285 drives.
  T80s #(
      .T2Write(0)
  ) z80 (
      .RESET_n(~RESET),
      .CLK(CLK24M),
      .CEN(CCLK_EN),
      .OUT0(1'b0),
      .WAIT_n(~(pause | wreq)),
      .INT_n(irq_n),
      .NMI_n(1'b1),
      .BUSRQ_n(1'b1),
      .DI(idt),
      .M1_n(m1),
      .MREQ_n(me),
      .IORQ_n(ie),
      .RD_n(rd),
      .WR_n(wr),
      .RFSH_n(rf),
      .HALT_n(),
      .BUSAK_n(),
      .A(ad),
      .DO(odt)
  );


  //--------------------------------------------------
  //  VIDEO
  //--------------------------------------------------
  NRX_VIDEO video (
      .CLK24M(CLK24M),
      .PHASE(TICK[1:0]),
      .HPOSi(HP),
      .VPOSi(VP),
      .PCLK_EN(PCLK_EN),
      .POUT(POUT),
      .CPUEN(CCLK_EN),
      .CPUADDR(ad),
      .CPUDI(odt),
      .CPUDO(viddata),
      .CPUME(mx),
      .CPUWE(mw),
      .CPUDT(vid_Rce),

      .ROMAD(ROMAD),
      .ROMDT(ROMDT),
      .ROMEN(ROMEN),

      .hs_address(hs_address),
      .hs_data_in(hs_data_in),
      .hs_data_out(hs_data_out),
      .hs_write(hs_write),
      .hs_access(hs_access)
  );

  //--------------------------------------------------
  //  SOUND
  //--------------------------------------------------
  NRX_SOUND sound (
      .CLK24M(CLK24M),
      .TICK(TICK),
      .CPUEN(CCLK_EN),
      .RESET(RESET),
      .SND(SND),
      .AD(ad[4:0]),
      .DI(odt[3:0]),
      .WR(snd_Wce),
      .BANG(bang),

      .ROMAD(ROMAD),
      .ROMDT(ROMDT),
      .ROMEN(ROMEN)
  );

endmodule
