--============================================================================
--  roms/syncbus/syncbus.s on T80, with and without the NVC285.
--
--  The test ROM counts passes of one loop per frame, reading RAM and then ROM,
--  and leaves the counts at $9800 and $9802. This bench runs it on two copies
--  of a minimal Rally-X board, one whose /WAIT follows the 285 and one whose
--  /WAIT never moves, and reports both pairs of counts. They are the numbers
--  roms/README.md tells a maintainer to expect on the Pocket.
--
--  The board model is what syncbus.s touches and nothing else: program ROM at
--  $0000, work and video RAM at $8000-$9FFF, IN0 reading as no buttons, and
--  the frame interrupt latch at $A181, set once every 50688 T-states (384 x
--  264 pixels at two pixels per T-state), as fpga_NRX sets it.
--
--  Build the image first: python tools/build_test_rom.py --rom syncbus.
--  If it is missing the bench reports a skip and passes, as tb_t80_exerciser
--  does without its images.
--============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity syncbus_board is
    generic (
        IMAGE   : string;
        SYNCBUS : boolean;
        H2_INIT : std_logic := '0'   -- 2H's phase against the interrupt
    );
    port (
        clk       : in  std_logic;
        reset_n   : in  std_logic;
        count_ram : out integer;
        count_rom : out integer
    );
end entity;

architecture sim of syncbus_board is

    constant FRAME : integer := 50688;

    signal di      : std_logic_vector(7 downto 0);
    signal do      : std_logic_vector(7 downto 0);
    signal a       : std_logic_vector(15 downto 0);
    signal m1_n    : std_logic;
    signal mreq_n  : std_logic;
    signal iorq_n  : std_logic;
    signal rd_n    : std_logic;
    signal wr_n    : std_logic;
    signal rfsh_n  : std_logic;
    signal halt_n  : std_logic;
    signal busak_n : std_logic;
    signal wait_n  : std_logic;
    signal int_n   : std_logic;
    signal h2      : std_logic := H2_INIT;
    signal inte    : std_logic := '0';
    signal intl    : std_logic := '0';
    signal tick    : integer := 0;

    type mem_t is array (0 to 16#9FFF#) of std_logic_vector(7 downto 0);

    impure function load(name : string) return mem_t is
        type charfile is file of character;
        file f : charfile;
        variable status : file_open_status;
        variable ch     : character;
        variable m      : mem_t := (others => x"00");
        variable addr   : integer := 0;
    begin
        file_open(status, f, name, read_mode);
        if status /= open_ok then
            return m;
        end if;
        while not endfile(f) and addr < 16#4000# loop
            read(f, ch);
            m(addr) := std_logic_vector(to_unsigned(character'pos(ch), 8));
            addr := addr + 1;
        end loop;
        file_close(f);
        return m;
    end function;

    signal mem : mem_t := load(IMAGE);

    function word(lo, hi : std_logic_vector(7 downto 0)) return integer is
    begin
        return to_integer(unsigned(hi)) * 256 + to_integer(unsigned(lo));
    end function;

begin

    cpu : entity work.T80s
        generic map (Mode => 0, T2Write => 0, IOWait => 1)
        port map (
            RESET_n => reset_n, CLK => clk, WAIT_n => wait_n,
            INT_n   => int_n, NMI_n => '1', BUSRQ_n => '1',
            DI      => di,
            M1_n    => m1_n, MREQ_n => mreq_n, IORQ_n => iorq_n,
            RD_n    => rd_n, WR_n => wr_n, RFSH_n => rfsh_n,
            HALT_n  => halt_n, BUSAK_n => busak_n,
            A       => a, DO => do
        );

    -- The 285, as fpga_NRX wires it.
    wait_n <= '0' when SYNCBUS and mreq_n = '0' and rfsh_n = '1' and rd_n = '0'
                       and a(15) = '1' and h2 = '1' else '1';

    int_n <= not (intl and inte);

    di <= x"FF" when a(15 downto 12) = x"A" else                  -- IN0: idle
          mem(to_integer(unsigned(a))) when unsigned(a) <= 16#9FFF# else
          x"00";

    board : process(clk)
    begin
        if rising_edge(clk) then
            h2 <= not h2;

            if tick = FRAME - 1 then
                tick <= 0;
                intl <= '1';
            else
                tick <= tick + 1;
            end if;

            if mreq_n = '0' and wr_n = '0' and rfsh_n = '1' then
                if unsigned(a) >= 16#8000# and unsigned(a) <= 16#9FFF# then
                    mem(to_integer(unsigned(a))) <= do;
                elsif a = x"A181" then
                    inte <= do(0);
                    intl <= '0';
                end if;
            end if;
        end if;
    end process;

    count_ram <= word(mem(16#9800#), mem(16#9801#));
    count_rom <= word(mem(16#9802#), mem(16#9803#));

end architecture;


library ieee;
use ieee.std_logic_1164.all;

entity tb_t80_syncbus_rom is
    generic (
        IMAGE : string := "build/test-roms/syncbus.bin"
    );
end entity;

architecture sim of tb_t80_syncbus_rom is

    constant FRAME : integer := 50688;

    signal clk     : std_logic := '0';
    signal reset_n : std_logic := '0';
    signal running : boolean := true;

    signal ram_285, rom_285   : integer;
    signal ram_none, rom_none : integer;
    signal ram_alt, rom_alt   : integer;

    impure function present(name : string) return boolean is
        type charfile is file of character;
        file f : charfile;
        variable status : file_open_status;
    begin
        file_open(status, f, name, read_mode);
        if status /= open_ok then
            return false;
        end if;
        file_close(f);
        return true;
    end function;

    function hex4(n : integer) return string is
        constant digits : string(1 to 16) := "0123456789ABCDEF";
        variable s : string(1 to 4);
        variable v : integer := n;
    begin
        for i in 4 downto 1 loop
            s(i) := digits(v mod 16 + 1);
            v := v / 16;
        end loop;
        return s;
    end function;

begin

    clk <= not clk after 5 ns when running else '0';

    with_285 : entity work.syncbus_board
        generic map (IMAGE => IMAGE, SYNCBUS => true)
        port map (clk => clk, reset_n => reset_n,
                  count_ram => ram_285, count_rom => rom_285);

    -- The same, with 2H a T-state the other way against the frame. The real
    -- board's phase is not known, so the expected counts must hold for both.
    other_phase : entity work.syncbus_board
        generic map (IMAGE => IMAGE, SYNCBUS => true, H2_INIT => '1')
        port map (clk => clk, reset_n => reset_n,
                  count_ram => ram_alt, count_rom => rom_alt);

    without : entity work.syncbus_board
        generic map (IMAGE => IMAGE, SYNCBUS => false)
        port map (clk => clk, reset_n => reset_n,
                  count_ram => ram_none, count_rom => rom_none);

    run : process
        variable errors : integer := 0;
    begin
        report "syncbus.s with and without the NVC285";

        if not present(IMAGE) then
            report "  info  " & IMAGE & " not found; run tools/build_test_rom.py --rom syncbus";
            report "";
            report "PASS  syncbus.s -- SKIPPED, no image";
            running <= false;
            wait;
        end if;

        for i in 0 to 7 loop
            wait until rising_edge(clk);
        end loop;
        reset_n <= '1';

        -- A measurement round is four frames: sync, RAM, sync, ROM. Twelve
        -- frames is two full rounds after the first.
        for f in 1 to 12 loop
            for i in 1 to FRAME loop
                wait until rising_edge(clk);
            end loop;
        end loop;

        report "  info  with the 285:    RAM loop $" & hex4(ram_285) &
               "  ROM loop $" & hex4(rom_285) &
               "  difference $" & hex4(rom_285 - ram_285);
        report "  info  285, other phase: RAM loop $" & hex4(ram_alt) &
               "  ROM loop $" & hex4(rom_alt) &
               "  difference $" & hex4(rom_alt - ram_alt);
        report "  info  without the 285: RAM loop $" & hex4(ram_none) &
               "  ROM loop $" & hex4(rom_none) &
               "  difference $" & hex4(rom_none - ram_none);

        -- Each count is (50688 - overhead) / period, with the overhead the
        -- interrupt and the call around the loop.
        if rom_285 = 0 or ram_285 = 0 or rom_none = 0 or ram_none = 0 then
            report "  FAIL  the ROM never stored its counts";
            errors := errors + 1;
        else
            if rom_none = ram_none then
                report "  ok    without the 285 both loops run the same (33 T-states)";
            else
                report "  FAIL  without the 285 the loops differ";
                errors := errors + 1;
            end if;
            if ram_alt = ram_285 and rom_alt = rom_285 then
                report "  ok    the counts do not depend on 2H's phase";
            else
                report "  FAIL  the counts move with 2H's phase";
                errors := errors + 1;
            end if;
            if FRAME / rom_285 = 33 then
                report "  ok    with the 285 the ROM loop still runs 33 T-states";
            else
                report "  FAIL  with the 285 the ROM loop runs " &
                       integer'image(FRAME / rom_285) & " T-states";
                errors := errors + 1;
            end if;
            if FRAME / ram_285 = 34 then
                report "  ok    with the 285 the RAM loop runs 34 T-states";
            else
                report "  FAIL  with the 285 the RAM loop runs " &
                       integer'image(FRAME / ram_285) & " T-states";
                errors := errors + 1;
            end if;
        end if;

        report "";
        if errors = 0 then
            report "PASS  syncbus.s tells the 285 apart";
        else
            report "FAIL  syncbus.s -- " & integer'image(errors) & " mismatch(es)";
        end if;
        running <= false;
        wait;
    end process;

end architecture;
