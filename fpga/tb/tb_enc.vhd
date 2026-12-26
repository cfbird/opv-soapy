-- payload hex in, transmitted bits out (MSB of each byte first), one frame per line
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all; use std.textio.all; use ieee.std_logic_textio.all;
entity tb_enc is generic (fin, fout : string := ""); end entity;
architecture t of tb_enc is
  signal clk, rstn, sv, sr, sl, mv, ml : std_logic := '0'; signal sd, md : std_logic_vector(7 downto 0) := (others=>'0'); signal stop : boolean := false;
begin
  clk <= not clk after 5 ns when not stop;
  dut : entity work.ov_frame_encoder port map (clk=>clk, aresetn=>rstn, s_axis_tdata=>sd, s_axis_tvalid=>sv, s_axis_tready=>sr, s_axis_tlast=>sl,
    m_axis_tdata=>md, m_axis_tvalid=>mv, m_axis_tready=>'1', m_axis_tlast=>ml, frames_encoded=>open, encoder_active=>open, debug_state=>open,
    debug_lfsr=>open, debug_input_byte=>open, debug_rand_byte=>open, debug_rand_active=>open, debug_conv_start=>open, debug_conv_busy=>open, debug_conv_done=>open);
  process
    file fi : text open read_mode is fin; file fo : text open write_mode is fout; variable l, o : line; variable b : std_logic_vector(7 downto 0); variable n : natural;
  begin
    wait for 100 ns; wait until falling_edge(clk); rstn <= '1';
    while not endfile(fi) loop
      readline(fi, l);
      for i in 0 to 133 loop
        hread(l, b); sd <= b; sv <= '1'; sl <= '1' when i = 133 else '0';
        loop wait until rising_edge(clk); exit when sr = '1'; end loop; wait until falling_edge(clk);
      end loop;
      sv <= '0'; sl <= '0'; n := 0;
      while n < 268 loop
        wait until rising_edge(clk);
        if mv = '1' then for k in 7 downto 0 loop write(o, md(k)); end loop; n := n + 1; assert (ml = '1') = (n = 268) report "tlast wrong" severity error; end if;
      end loop;
      writeline(fo, o); wait until falling_edge(clk);
    end loop;
    stop <= true; wait;
  end process;
end architecture;
