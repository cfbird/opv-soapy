-- 2144 soft values (digits 0..7) in, payload hex and path metric out, one frame per line
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all; use std.textio.all; use ieee.std_logic_textio.all;
entity tb_dec is generic (fin, fout : string := ""); end entity;
architecture t of tb_dec is
  signal clk, rstn, sv, sl, bv, bl, mv, ml : std_logic := '0'; signal sd, md : std_logic_vector(7 downto 0) := (others=>'0');
  signal bd : std_logic_vector(2 downto 0) := "000"; signal pm : std_logic_vector(15 downto 0); signal sr, br : std_logic; signal stop : boolean := false;
begin
  clk <= not clk after 5 ns when not stop;
  dut : entity work.ov_frame_decoder_soft port map (clk=>clk, aresetn=>rstn, s_axis_tdata=>sd, s_axis_tvalid=>sv, s_axis_tready=>sr, s_axis_tlast=>sl,
    s_axis_soft_bit_tdata=>bd, s_axis_soft_bit_tvalid=>bv, s_axis_soft_bit_tready=>br, s_axis_soft_bit_tlast=>bl,
    m_axis_tdata=>md, m_axis_tvalid=>mv, m_axis_tready=>'1', m_axis_tlast=>ml, frames_decoded=>open, decoder_active=>open, debug_state=>open,
    debug_viterbi_start=>open, debug_viterbi_busy=>open, debug_viterbi_done=>open, debug_path_metric=>pm);
  process
    file fi : text open read_mode is fin; file fo : text open write_mode is fout; variable l, o : line; variable c : character; variable n : natural; variable t0 : time;
    variable s : string(1 to 2144);
  begin
    wait for 100 ns; wait until falling_edge(clk); rstn <= '1';
    while not endfile(fi) loop
      readline(fi, l); read(l, s); t0 := now;
      for i in 0 to 267 loop                          -- hard bytes, as the sync detector sends them
        for k in 0 to 7 loop sd(7-k) <= '1' when s(i*8+k+1) >= '4' else '0'; end loop;
        sv <= '1'; sl <= '1' when i = 267 else '0';
        loop wait until rising_edge(clk); exit when sr = '1'; end loop; wait until falling_edge(clk);
      end loop;
      sv <= '0'; sl <= '0';
      for i in 1 to 2144 loop
        bd <= std_logic_vector(to_unsigned(character'pos(s(i)) - 48, 3)); bv <= '1'; bl <= '1' when i = 2144 else '0';
        loop wait until rising_edge(clk); exit when br = '1'; end loop; wait until falling_edge(clk);
      end loop;
      bv <= '0'; bl <= '0'; n := 0;
      while n < 134 loop
        wait until rising_edge(clk);
        if mv = '1' then hwrite(o, md); n := n + 1; assert (ml = '1') = (n = 134) report "tlast wrong" severity error; end if;
      end loop;
      write(o, string'(" ")); write(o, to_integer(unsigned(pm))); write(o, string'(" ")); write(o, (now - t0) / 10 ns); writeline(fo, o);
      wait until falling_edge(clk); wait until falling_edge(clk);
    end loop;
    stop <= true; wait;
  end process;
end architecture;
