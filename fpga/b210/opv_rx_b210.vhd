-- The compact receiver on the B210's user registers.
-- write register 2: one test sample (I in the high half);  write register 3: bit 0 restarts the receiver, bit 1 takes samples from register 2 instead of the radio
-- read 1: C5 | flags lost,locked,tracking (50..48) | gain shift (35..32) | frames delivered (31..0);  2: checksums decodes | soft values and estimates;  3: carrier (2^32 = 433.6 kHz)
-- read 128 + 32*page + w: eight bytes of the frame in that page (page = frames mod 4, w = 0..16, first byte lowest)
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all;
entity opv_rx_b210 is
  port (clk, rst : in std_logic; rx_stb : in std_logic; rx_iq : in std_logic_vector(31 downto 0);
        wr_sample, wr_ctrl : in std_logic; wdata : in std_logic_vector(31 downto 0);
        raddr : in std_logic_vector(7 downto 0); rdata : out std_logic_vector(63 downto 0));
end entity;
architecture rtl of opv_rx_b210 is
  signal r, stb, test, lost, trk, lck, ss, es, ef, ea, dd, dg, dp : std_logic := '0'; signal iq : std_logic_vector(31 downto 0) := (others => '0'); signal rc : unsigned(3 downto 0) := (others => '1');
  signal frames : unsigned(31 downto 0); signal ra : unsigned(9 downto 0) := (others => '0'); signal rb : std_logic_vector(7 downto 0); signal car : signed(31 downto 0); signal sh : unsigned(3 downto 0);
  signal s0, s1 : signed(7 downto 0); signal eb : signed(10 downto 0); signal ean : unsigned(15 downto 0); signal ds : unsigned(15 downto 0); signal dh : std_logic_vector(1 downto 0); signal dm, dw : unsigned(13 downto 0);
  signal h1, h2 : std_logic_vector(31 downto 0) := (others => '0'); signal k : unsigned(2 downto 0) := (others => '0'); type d_t is array (1 to 3) of unsigned(2 downto 0); signal kd : d_t := (others => (others => '0')); signal w : std_logic_vector(63 downto 0) := (others => '0');
begin
  core : entity work.rx_core port map (clk => clk, rst => r, stb => stb, xi => signed(iq(31 downto 16)), xq => signed(iq(15 downto 0)), room => open, lost => lost, frames => frames, raddr => ra, rdata => rb, tracking => trk, locked => lck,
    carrier => car, shift => sh, s_stb => ss, s0 => s0, s1 => s1, e_stb => es, e_found => ef, e_apply => ea, e_bin => eb, e_ang => ean, d_done => dd, d_good => dg, d_put => dp, d_start => ds, d_hyp => dh, d_metric => dm, d_weight => dw, behind => open, busy => open);
  process (clk) begin if rising_edge(clk) then
    if rst = '1' or (wr_ctrl = '1' and wdata(0) = '1') then rc <= (others => '1'); elsif rc /= 0 then rc <= rc - 1; end if;
    if rc /= 0 then r <= '1'; else r <= '0'; end if;
    if rst = '1' then test <= '0'; elsif wr_ctrl = '1' then test <= wdata(1); end if;
    if test = '1' then stb <= wr_sample; iq <= wdata; else stb <= rx_stb; iq <= rx_iq; end if;
    -- checksums: turn left by one, then exclusive-or
    if ss = '1' then h1 <= (h1(30 downto 0) & h1(31)) xor (x"5300" & std_logic_vector(s0) & std_logic_vector(s1)); elsif es = '1' then h1 <= (h1(30 downto 0) & h1(31)) xor ("001" & ef & ea & std_logic_vector(eb) & std_logic_vector(ean)); end if;
    if dd = '1' then h2 <= (h2(30 downto 0) & h2(31)) xor (dg & dp & std_logic_vector(dm) & dh & std_logic_vector(dw)); end if;
    if r = '1' then h1 <= (others => '0'); h2 <= (others => '0'); end if;
    -- bytes 0..7 of the chosen word, read round and round
    k <= k + 1; ra <= unsigned(raddr(6 downto 0)) & k; kd(1) <= k; kd(2 to 3) <= kd(1 to 2);
    for i in 0 to 7 loop if kd(2) = i then w(8*i+7 downto 8*i) <= rb; end if; end loop;
    if raddr(7) = '1' then rdata <= w; elsif raddr(1 downto 0) = "01" then rdata <= x"C5" & "00000" & lost & lck & trk & x"000" & std_logic_vector(sh) & std_logic_vector(frames);
    elsif raddr(1 downto 0) = "10" then rdata <= h2 & h1; else rdata <= x"00000000" & std_logic_vector(car); end if;
  end if; end process;
end architecture;
