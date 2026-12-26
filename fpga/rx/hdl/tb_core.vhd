-- Reads 16-bit IQ (binary), logs soft values (S), estimates (E), decodes (F) and frames (hex), for comparison with fix.cpp dump=7.
-- PACE 0: next sample when the receiver has caught up (fast).  PACE n: one sample every n clocks, as on the radio; must end with lost = 0.
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all; use std.textio.all;
entity tb_core is generic (FIN : string := "x.i16"; FOUT : string := "x.log"; PACE : natural := 0); end entity;
architecture t of tb_core is
  signal clk, rst, stb, room, lost, trk, lck, s_stb, e_stb, e_found, e_apply, d_done, d_good, d_put, behind, busy : std_logic := '0'; signal stop : boolean := false; signal rst0 : std_logic := '1';
  signal xi, xq : signed(15 downto 0) := (others => '0'); signal frames : unsigned(31 downto 0); signal ra : unsigned(9 downto 0) := (others => '0'); signal rd : std_logic_vector(7 downto 0);
  signal car : signed(31 downto 0); signal shf : unsigned(3 downto 0); signal s0, s1 : signed(7 downto 0); signal e_bin : signed(10 downto 0); signal e_ang : unsigned(15 downto 0);
  signal d_start : unsigned(15 downto 0); signal d_hyp : std_logic_vector(1 downto 0); signal d_metric, d_weight : unsigned(13 downto 0); signal cyc : natural := 0;
  type cf is file of character; signal nsamp : natural := 0; signal maxf : natural := 0;
begin
  clk <= not clk after 9 ns when not stop else '0';
  dut : entity work.rx_core port map (clk, rst0, stb, xi, xq, room, lost, frames, ra, rd, trk, lck, car, shf, s_stb, s0, s1, e_stb, e_found, e_apply, e_bin, e_ang, d_done, d_good, d_put, d_start, d_hyp, d_metric, d_weight, behind, busy);
  process
    file f : cf open read_mode is FIN; variable a, b, c, d : character; variable idle : natural := 0; variable w : natural := 0;
    impure function s16(l, h : character) return signed is begin return signed(to_unsigned(character'pos(h), 8) & to_unsigned(character'pos(l), 8)); end function;
  begin
    for i in 1 to 5 loop wait until rising_edge(clk); end loop; rst0 <= '0'; for i in 1 to 5 loop wait until rising_edge(clk); end loop;
    while idle < 4000 loop
      if endfile(f) then xi <= (others => '0'); xq <= (others => '0'); idle := idle + 1; else read(f, a); read(f, b); read(f, c); read(f, d); xi <= s16(a, b); xq <= s16(c, d); end if;
      stb <= '1'; wait until rising_edge(clk); stb <= '0'; nsamp <= nsamp + 1;
      if PACE = 0 then w := 0; for i in 1 to 6 loop wait until rising_edge(clk); end loop; while busy = '1' or behind = '1' or room = '0' loop wait until rising_edge(clk); w := w + 1; end loop; if w > maxf and w < 2000 then maxf <= w; end if;
      else for i in 2 to PACE loop wait until rising_edge(clk); end loop; end if;
    end loop;
    if PACE /= 0 then for i in 1 to 200000 loop wait until rising_edge(clk); end loop; end if;
    report "samples " & integer'image(nsamp) & ", clocks " & integer'image(cyc) & ", lost " & std_logic'image(lost) & ", longest sample " & integer'image(maxf) & " clocks" severity note; stop <= true; wait;
  end process;
  process
    file o : text open write_mode is FOUT; variable l : line; constant HX : string := "0123456789ABCDEF"; variable n : natural;
  begin
    wait until rising_edge(clk) or stop; if stop then wait; end if; cyc <= cyc + 1;
    if s_stb = '1' then write(l, string'("S ")); write(l, to_integer(s0)); write(l, string'(" ")); write(l, to_integer(s1)); writeline(o, l); end if;
    if e_stb = '1' then write(l, string'("E ")); write(l, std_logic'pos(e_found) - 2); write(l, string'(" ")); write(l, to_integer(e_bin)); write(l, string'(" ")); write(l, to_integer(e_ang)); write(l, string'(" ")); write(l, std_logic'pos(e_apply) - 2); writeline(o, l); end if;
    if d_done = '1' then write(l, string'("F ")); write(l, to_integer(d_start)); write(l, string'(" ")); write(l, to_integer(unsigned(d_hyp))); write(l, string'(" ")); write(l, to_integer(d_metric)); write(l, string'(" ")); write(l, to_integer(d_weight)); write(l, string'(" ")); write(l, std_logic'pos(d_good) - 2); writeline(o, l); end if;
  end process;
  process                                              -- read each new frame through the output port
    file o : text open write_mode is FOUT & ".hex"; variable l : line; constant HX : string := "0123456789ABCDEF"; variable seen : unsigned(31 downto 0) := (others => '0');
  begin
    wait until rising_edge(clk) or stop; if stop then wait; end if;
    if rst0 = '0' and frames /= seen then seen := seen + 1;
      for i in 0 to 133 loop ra <= seen(1 downto 0) & to_unsigned(i, 8); wait until rising_edge(clk); wait until rising_edge(clk); wait until rising_edge(clk);
        write(l, HX(to_integer(unsigned(rd(7 downto 4))) + 1)); write(l, HX(to_integer(unsigned(rd(3 downto 0))) + 1)); end loop; writeline(o, l); end if;
  end process;
end architecture;
