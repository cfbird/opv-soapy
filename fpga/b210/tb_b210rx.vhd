-- Feeds samples through the user registers and reads frames, status and checksums back as the host does.
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all; use std.textio.all;
entity tb_b210rx is generic (FIN : string := "x.i16"); end entity;
architecture t of tb_b210rx is
  signal clk, rst, ws, wc : std_logic := '0'; signal wd : std_logic_vector(31 downto 0) := (others => '0'); signal ra : std_logic_vector(7 downto 0) := x"01"; signal rd : std_logic_vector(63 downto 0); signal stop : boolean := false; type cf is file of character;
begin
  clk <= not clk after 9 ns when not stop else '0';
  dut : entity work.opv_rx_b210 port map (clk, rst, '0', x"00000000", ws, wc, wd, ra, rd);
  process
    file f : cf open read_mode is FIN; variable a, b, c, d : character; variable idle, seen : natural := 0; variable l : line; constant HX : string := "0123456789ABCDEF"; variable by : natural;
    procedure tick(n : natural) is begin for i in 1 to n loop wait until rising_edge(clk); end loop; end procedure;
    function ch(x : character) return std_logic_vector is begin return std_logic_vector(to_unsigned(character'pos(x), 8)); end function;
  begin
    rst <= '1'; tick(5); rst <= '0'; tick(30); wd <= x"00000003"; wc <= '1'; tick(1); wc <= '0'; tick(40);
    while idle < 4000 loop
      if endfile(f) then wd <= (others => '0'); idle := idle + 1; else read(f, a); read(f, b); read(f, c); read(f, d); wd <= ch(b) & ch(a) & ch(d) & ch(c); end if;
      ws <= '1'; tick(1); ws <= '0'; tick(127);
      if to_integer(unsigned(rd(31 downto 0))) /= seen then seen := seen + 1;
        for w in 0 to 16 loop ra <= '1' & std_logic_vector(to_unsigned(seen mod 4, 2)) & std_logic_vector(to_unsigned(w, 5)); tick(20);
          for i in 0 to 7 loop if 8*w+i < 134 then by := to_integer(unsigned(rd(8*i+7 downto 8*i))); write(l, HX(by/16+1)); write(l, HX(by mod 16+1)); end if; end loop; end loop; writeline(output, l); ra <= x"01"; tick(4); end if;
    end loop; tick(200000);
    write(l, string'("status ")); for i in 15 downto 0 loop write(l, HX(to_integer(unsigned(rd(4*i+3 downto 4*i)))+1)); end loop; writeline(output, l); ra <= x"02"; tick(5);
    write(l, string'("checksums ")); for i in 15 downto 0 loop write(l, HX(to_integer(unsigned(rd(4*i+3 downto 4*i)))+1)); end loop; writeline(output, l); stop <= true; wait;
  end process;
end architecture;
