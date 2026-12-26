-- Compact Opulent Voice receiver: IQ at 8 samples per symbol (433.6 kS/s) in, 134-byte frames out.  Needs about 128 clocks per sample.
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all;
entity rx_core is
  port (clk, rst : in std_logic;
        stb : in std_logic; xi, xq : in signed(15 downto 0); room : out std_logic;                       -- room: may take a sample (for tests; a radio cannot wait)
        lost : out std_logic;                                                                            -- a sample came too soon since reset
        frames : out unsigned(31 downto 0); raddr : in unsigned(9 downto 0); rdata : out std_logic_vector(7 downto 0);
        tracking, locked : out std_logic; carrier : out signed(31 downto 0); shift : out unsigned(3 downto 0);
        -- for tests
        s_stb : out std_logic; s0, s1 : out signed(7 downto 0); e_stb, e_found, e_apply : out std_logic; e_bin : out signed(10 downto 0); e_ang : out unsigned(15 downto 0);
        d_done, d_good, d_put : out std_logic; d_start : out unsigned(15 downto 0); d_hyp : out std_logic_vector(1 downto 0); d_metric, d_weight : out unsigned(13 downto 0); behind, busy : out std_logic);
end entity;
architecture rtl of rx_core is
  constant GAP0 : natural := 1 + 8*128;                -- samples from the end of a block to its use (fix.cpp: lat = 128)
  type st_t is (IDLE, GO, RUN, E0, E1, E2, E3, E4); signal st : st_t := IDLE;
  type ff_t is array (0 to 15) of std_logic_vector(31 downto 0); signal ff : ff_t; signal fw, fr : unsigned(4 downto 0) := (others => '0'); signal fo : std_logic_vector(31 downto 0) := (others => '0');
  signal start, dbusy, ystb, abusy, afull, ardy, again, afound, apply, sstb, trk, lck, rel, ov, sgo : std_logic := '0';
  signal yi, yq : signed(11 downto 0); signal xm : unsigned(16 downto 0); signal here : unsigned(30 downto 0); signal freq : signed(32 downto 0); signal so0, so1 : signed(7 downto 0);
  signal bin : signed(10 downto 0); signal ang : unsigned(15 downto 0); signal mag : unsigned(29 downto 0);
  signal gap : unsigned(10 downto 0) := (others => '0'); signal ainc : signed(31 downto 0) := (others => '0'); signal bnd, dt : unsigned(30 downto 0) := (others => '0'); signal atn : unsigned(31 downto 0) := (others => '0');
  signal df : signed(33 downto 0) := (others => '0'); signal far : std_logic := '0'; signal sh, shn : unsigned(3 downto 0) := to_unsigned(6, 4);
begin
  dem : entity work.rx_demod port map (clk => clk, rst => rst, start => start, xi => signed(fo(31 downto 16)), xq => signed(fo(15 downto 0)), sh => sh, busy => dbusy, y_stb => ystb, yi => yi, yq => yq, xmag => xm,
    apply => apply, a_inc => ainc, a_tn => atn, o_here => here, o_freq => freq, s_stb => sstb, s0 => so0, s1 => so1);
  acq : entity work.rx_acq port map (clk => clk, rst => rst, y_stb => ystb, yi => yi, yq => yq, xmag => xm, busy => abusy, full => afull, ready => ardy, again => again, found => afound, bin => bin, angle => ang, mag => mag);
  sgo <= sstb and trk;
  frm : entity work.rx_frame port map (clk => clk, rst => rst, s_stb => sgo, s0 => so0, s1 => so1, rls => rel, locked => lck, behind => behind, overflow => ov, frames => frames, raddr => raddr, rdata => rdata,
    d_done => d_done, d_good => d_good, d_put => d_put, d_start => d_start, d_hyp => d_hyp, d_metric => d_metric, d_weight => d_weight);
  tracking <= trk; locked <= lck; carrier <= resize(freq, 32); shift <= sh; s_stb <= sgo; s0 <= so0; s1 <= so1; e_found <= afound; e_bin <= bin; e_ang <= ang;
  busy <= '0' when st = IDLE and fw = fr and stb = '0' else '1';
  room <= '1' when fw - fr < 8 else '0';
  process (clk) begin if rising_edge(clk) then if stb = '1' then ff(to_integer(fw(3 downto 0))) <= std_logic_vector(xi) & std_logic_vector(xq); end if; end if; end process;
  fo <= ff(to_integer(fr(3 downto 0)));
  process (clk)
    variable d : unsigned(30 downto 0); variable a : signed(33 downto 0); variable n : natural range 0 to 14;
  begin if rising_edge(clk) then
    start <= '0'; again <= '0'; apply <= '0'; rel <= '0'; e_stb <= '0';
    if stb = '1' then if fw - fr = 16 then lost <= '1'; else fw <= fw + 1; end if; end if;
    if ov = '1' then lost <= '1'; end if;
    case st is
      when IDLE => if fw /= fr then start <= '1'; st <= GO; end if;
      when GO => st <= RUN;
      -- a sample is done when demodulator and acquisition have both finished with it
      when RUN => if start = '0' and dbusy = '0' and abusy = '0' then fr <= fr + 1;
          if gap /= 0 then gap <= gap - 1; if gap = 1 then st <= E0; else st <= IDLE; end if; elsif afull = '1' then gap <= to_unsigned(GAP0, 11); st <= IDLE; else st <= IDLE; end if; end if;
      -- use the estimate: compare with the running loops, and start afresh if there was no signal before or it is another one
      when E0 => if ardy = '1' then ainc <= shift_left(resize(bin, 32), 17); bnd <= (ang & "000" & x"000") + to_unsigned(268435456, 31);
            n := 0; for i in 16 to 29 loop if mag(i) = '1' then n := i - 15; end if; end loop; shn <= to_unsigned(n, 4); st <= E1; end if;
      when E1 => dt <= bnd - here; df <= resize(ainc, 34) - resize(freq, 34); st <= E2;
      when E2 => if dt(30) = '1' then dt <= (not dt) + 1; end if; if df < 0 then df <= -df; end if; st <= E3;
      when E3 => if lck = '1' then if df > 1981053 or dt > 536870912 then far <= '1'; else far <= '0'; end if; else if df > 594316 or dt > 357913941 then far <= '1'; else far <= '0'; end if; end if; st <= E4;
        if bnd = 0 then atn <= x"80000000"; else atn <= '0' & bnd; end if;
      when E4 => again <= '1'; e_stb <= '1'; e_apply <= '0';
        if afound = '1' and (trk = '0' or far = '1') then apply <= '1'; e_apply <= '1'; trk <= '1'; rel <= '1'; elsif afound = '0' and trk = '1' then trk <= '0'; rel <= '1'; end if;
        if lck = '0' or (afound = '1' and (trk = '0' or far = '1')) or (afound = '0' and trk = '1') or resize(shn, 5) > resize(sh, 5) + 1 or resize(sh, 5) > resize(shn, 5) + 1 then sh <= shn; end if; st <= IDLE;
    end case;
    if rst = '1' then st <= IDLE; fw <= (others => '0'); fr <= (others => '0'); gap <= (others => '0'); trk <= '0'; sh <= to_unsigned(6, 4); lost <= '0'; end if;
  end if; end process;
end architecture;
