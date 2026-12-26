library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all; use std.textio.all; use ieee.std_logic_textio.all;
entity tb_b210 is generic (fin, fout : string := ""); end entity;
architecture t of tb_b210 is
  signal clk, wr, clear : std_logic := '0'; signal rst : std_logic := '1'; signal wd : std_logic_vector(31 downto 0) := (others => '0'); signal ra : std_logic_vector(4 downto 0) := "00000";
  signal rd, st : std_logic_vector(63 downto 0); signal stop : boolean := false;
begin
  clk <= not clk after 5 ns when not stop;
  dut : entity work.opv_frame_dec port map (clk, rst, wr, wd, clear, ra, rd, st);
  process
    file fi : text open read_mode is fin; file fo : text open write_mode is fout; variable l, o : line; variable s : string(1 to 2144); variable n : natural := 0; variable t0 : time;
    procedure put(i : natural) is begin
      for k in 0 to 7 loop wd(4*k+3 downto 4*k) <= std_logic_vector(to_unsigned(character'pos(s(8*i+k+1)) - 48, 4)); end loop;
      wr <= '1'; wait until falling_edge(clk); wr <= '0'; wait until falling_edge(clk); end procedure;
  begin
    wait for 200 ns; wait until falling_edge(clk); rst <= '0'; for i in 1 to 5 loop wait until falling_edge(clk); end loop;
    while not endfile(fi) loop
      readline(fi, l); read(l, s);
      if n = 1 then for i in 0 to 99 loop put(i); end loop; clear <= '1'; wait until falling_edge(clk); clear <= '0'; end if;   -- an abandoned frame
      for i in 0 to 267 loop put(i); end loop; t0 := now; wait until st(48) = '0'; wait until falling_edge(clk); n := n + 1;
      assert unsigned(st(31 downto 0)) = n and st(63 downto 56) = x"A9" report "bad status" severity error;
      for w in 0 to 16 loop ra <= std_logic_vector(to_unsigned(w, 5)); wait until falling_edge(clk);
        for b in 0 to 7 loop if 8*w+b < 134 then hwrite(o, rd(8*b+7 downto 8*b)); end if; end loop; end loop;
      write(o, string'(" ")); write(o, to_integer(unsigned(st(47 downto 32)))); write(o, string'(" ")); write(o, (now - t0) / 10 ns); writeline(fo, o);
    end loop; stop <= true; wait;
  end process;
end architecture;
