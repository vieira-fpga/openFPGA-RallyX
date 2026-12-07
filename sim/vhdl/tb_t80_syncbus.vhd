--============================================================================
--  T80 under the NVC285 sync bus controller's wait states.
--
--  The 285 pulls the Z80's /WAIT low when a read of $8000-$FFFF lands its T2
--  in a T-state where 2H is high, the video's half of the shared bus. A real
--  Z80 samples /WAIT at T2 and inserts one wait T-state; by then 2H is low, so
--  it never waits twice. fpga_NRX drives T80's WAIT_n the same way, so this
--  checks that T80 answers it like a Z80: exactly one extra T-state per
--  waited read, none for ROM reads, writes or refresh, and the right data.
--
--  Method: as tb_t80_timing, M1-to-M1 gaps against the published T-states.
--  The bench also watches every RAM read and notes whether its T2 had 2H high.
--  Each gap must equal the published count plus the waited reads inside it.
--
--  The second half times the loop roms/syncbus/syncbus.s is built on, then
--  holds 2H for one clock to put the loop on the other phase, and checks it
--  settles back on 34 T-states within a pass either way.
--============================================================================
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tb_t80_syncbus is
end entity;

architecture sim of tb_t80_syncbus is

    signal clk     : std_logic := '0';
    signal reset_n : std_logic := '0';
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
    signal h2      : std_logic := '0';
    signal slip    : boolean := false;   -- hold 2H for one clock

    signal running : boolean := true;

    type mem_t is array (0 to 65535) of std_logic_vector(7 downto 0);

    function init return mem_t is
        variable m : mem_t := (others => x"00");
        procedure put(variable mm : inout mem_t; addr : integer;
                      bytes : std_logic_vector) is
            variable n : integer := bytes'length / 8;
            variable v : std_logic_vector(bytes'length - 1 downto 0) := bytes;
        begin
            for i in 0 to n - 1 loop
                mm(addr + i) := v(v'left - 8*i downto v'left - 8*i - 7);
            end loop;
        end procedure;
    begin
        --              bytes                    instruction        published T
        put(m, 16#00#, x"210080");            -- LD HL,$8000              10
        put(m, 16#03#, x"3100A0");            -- LD SP,$A000              10
        put(m, 16#06#, x"7E");                -- LD A,(HL)                 7
        put(m, 16#07#, x"7E");                -- LD A,(HL)                 7
        put(m, 16#08#, x"3A0098");            -- LD A,($9800)             13
        put(m, 16#0B#, x"00");                -- NOP                       4
        put(m, 16#0C#, x"7E");                -- LD A,(HL)                 7
        put(m, 16#0D#, x"320198");            -- LD ($9801),A             13
        put(m, 16#10#, x"77");                -- LD (HL),A                 7
        put(m, 16#11#, x"C5");                -- PUSH BC                  11
        put(m, 16#12#, x"C1");                -- POP BC                   10
        put(m, 16#13#, x"3A0001");            -- LD A,($0100)             13
        put(m, 16#16#, x"7E");                -- LD A,(HL)                 7
        put(m, 16#17#, x"E3");                -- EX (SP),HL               19
        put(m, 16#18#, x"E3");                -- EX (SP),HL               19
        put(m, 16#19#, x"3E07");              -- LD A,7                    7
        put(m, 16#1B#, x"7E");                -- LD A,(HL)                 7
        put(m, 16#1C#, x"7E");                -- LD A,(HL)                 7
        put(m, 16#1D#, x"0A");                -- LD A,(BC)  BC=0, ROM      7
        put(m, 16#1E#, x"00");                -- NOP                       4
        -- the syncbus.s loop, entered on one phase, then on the other
        put(m, 16#1F#, x"0E00");              -- LD C,0                    7
        put(m, 16#21#, x"7E");                -- loop1: LD A,(HL)          7
        put(m, 16#22#, x"13");                --        INC DE             6
        put(m, 16#23#, x"CB41");              --        BIT 0,C            8
        put(m, 16#25#, x"28FA");              --        JR Z,loop1        12
        m(16#8000#) := x"5A";
        m(16#9800#) := x"A5";
        return m;
    end function;

    signal mem : mem_t := init;

    type name_t  is array (0 to 20) of string(1 to 13);
    type ticks_t is array (0 to 20) of integer;

    constant NAMES : name_t := (
        "LD HL,nn     ", "LD SP,nn     ", "LD A,(HL)    ",
        "LD A,(HL)    ", "LD A,(nn)    ", "NOP          ",
        "LD A,(HL)    ", "LD (nn),A    ", "LD (HL),A    ",
        "PUSH BC      ", "POP BC       ", "LD A,(nn) ROM",
        "LD A,(HL)    ", "EX (SP),HL   ", "EX (SP),HL   ",
        "LD A,n       ", "LD A,(HL)    ", "LD A,(HL)    ",
        "LD A,(BC) ROM", "NOP          ", "LD C,n       "
    );
    constant EXPECT : ticks_t := (
        10, 10, 7, 7, 13, 4, 7, 13, 7, 11, 10, 13, 7, 19, 19, 7, 7, 7, 7, 4, 7
    );

    signal errors : integer := 0;

begin

    clk <= not clk after 5 ns when running else '0';

    -- The 285: 2H toggles every T-state, and a RAM-side read asks for a wait
    -- while 2H is high.
    h2_proc : process(clk)
    begin
        if rising_edge(clk) and not slip then
            h2 <= not h2;
        end if;
    end process;

    wait_n <= '0' when mreq_n = '0' and rfsh_n = '1' and rd_n = '0'
                       and a(15) = '1' and h2 = '1' else '1';

    cpu : entity work.T80s
        generic map (Mode => 0, T2Write => 0, IOWait => 1)
        port map (
            RESET_n => reset_n, CLK => clk, WAIT_n => wait_n,
            INT_n   => '1', NMI_n => '1', BUSRQ_n => '1',
            DI      => di,
            M1_n    => m1_n, MREQ_n => mreq_n, IORQ_n => iorq_n,
            RD_n    => rd_n, WR_n => wr_n, RFSH_n => rfsh_n,
            HALT_n  => halt_n, BUSAK_n => busak_n,
            A       => a, DO => do
        );

    di <= mem(to_integer(unsigned(a)));

    write_proc : process(clk)
    begin
        if rising_edge(clk) then
            if mreq_n = '0' and wr_n = '0' then
                mem(to_integer(unsigned(a))) <= do;
            end if;
        end if;
    end process;

    measure : process
        variable cycles   : integer := 0;
        variable last_m1  : integer := -1;
        variable idx      : integer := 0;
        variable m1_prev  : std_logic := '1';
        variable rd_prev  : std_logic := '1';
        variable waits    : integer := 0;   -- waited reads since the last M1
        variable waited   : integer := 0;   -- RAM reads that waited, overall
        variable straight : integer := 0;   -- RAM reads that did not
        variable delta    : integer;
        variable loop_m1  : integer := 0;   -- M1s inside the timed loop
        variable passes   : integer := 0;
        variable last_jr  : integer := -1;
        variable period   : integer;
        variable phase2   : boolean := false;
    begin
        report "T80 under NVC285 wait states";

        reset_n <= '0';
        for i in 0 to 7 loop
            wait until rising_edge(clk);
        end loop;
        reset_n <= '1';

        loop
            wait until rising_edge(clk);
            cycles := cycles + 1;

            -- First clock edge of a RAM read with RD low: the end of T2, where
            -- T80 samples WAIT_n. h2 still holds the level it had during T2.
            if mreq_n = '0' and rfsh_n = '1' and rd_n = '0' and a(15) = '1'
               and rd_prev = '1' then
                if h2 = '1' then
                    waits := waits + 1;
                    waited := waited + 1;
                else
                    straight := straight + 1;
                end if;
            end if;
            rd_prev := rd_n;

            if m1_prev = '1' and m1_n = '0' then
                if idx <= NAMES'high and last_m1 >= 0 then
                    delta := cycles - last_m1;
                    if delta = EXPECT(idx) + waits then
                        report "  ok    " & NAMES(idx) & " = " & integer'image(delta) &
                               " T-states (" & integer'image(waits) & " wait)";
                    else
                        report "  FAIL  " & NAMES(idx) & " = " & integer'image(delta) &
                               " T-states, expected " & integer'image(EXPECT(idx)) &
                               " + " & integer'image(waits) & " wait";
                        errors <= errors + 1;
                    end if;
                    idx := idx + 1;
                elsif idx > NAMES'high then
                    -- inside the loop: time it from one LD A,(HL) to the next.
                    -- The first pass after entry or after the slip may run
                    -- 33 while it finds its phase; every other pass is 34.
                    if a = x"0021" then
                        if last_jr >= 0 then
                            period := cycles - last_jr;
                            passes := passes + 1;
                            if passes = 1 or passes = 6 then
                                report "  info  loop pass " & integer'image(passes) &
                                       " = " & integer'image(period) &
                                       " T-states, settling";
                            elsif period = 34 then
                                report "  ok    loop pass " & integer'image(passes) &
                                       " = 34 T-states";
                            else
                                report "  FAIL  loop pass " & integer'image(passes) &
                                       " = " & integer'image(period) &
                                       " T-states, expected 34";
                                errors <= errors + 1;
                            end if;
                        end if;
                        last_jr := cycles;
                    end if;
                end if;
                waits := 0;
                last_m1 := cycles;
            end if;
            m1_prev := m1_n;

            -- After five passes, hold 2H for one clock: the loop now meets the
            -- 285 one T-state out of the phase it settled on.
            -- slip is set here and seen by h2_proc on the next edge only.
            if slip then
                slip <= false;
            elsif passes = 5 and not phase2 then
                report "  info  slipping 2H one T-state against the loop";
                slip <= true;
                phase2 := true;
            end if;

            exit when passes >= 10;
            exit when cycles > 4000;
        end loop;

        if waited = 0 or straight = 0 then
            report "  FAIL  only one phase exercised: " & integer'image(waited) &
                   " waited, " & integer'image(straight) & " straight";
            errors <= errors + 1;
        else
            report "  ok    RAM reads: " & integer'image(waited) & " waited, " &
                   integer'image(straight) & " did not";
        end if;

        if mem(16#9801#) = x"5A" then
            report "  ok    a waited read returned the right byte ($5A)";
        else
            report "  FAIL  LD A,(HL) after a wait stored the wrong byte";
            errors <= errors + 1;
        end if;

        wait for 1 ns;
        report "";
        if idx <= NAMES'high or passes < 10 then
            report "FAIL  T80 sync bus waits -- the program did not finish";
        elsif errors = 0 then
            report "PASS  T80 takes one wait state per 285 request, as a Z80 does";
        else
            report "FAIL  T80 sync bus waits -- " & integer'image(errors) &
                   " mismatch(es)";
        end if;

        running <= false;
        wait;
    end process;

end architecture;
