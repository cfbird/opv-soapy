-- Compact Opulent Voice receiver, part 3: sync search, frame memory, tail-biting Viterbi decoder, derandomizer, output buffer.
-- Soft values queue up in a 4096-symbol ring, so a decode (about 84,000 clocks) never delays the demodulator.  Same results as fix.cpp.
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all;
entity rx_frame is
  port (clk, rst : in std_logic;
        s_stb : in std_logic; s0, s1 : in signed(7 downto 0);
        rls     : in std_logic;                        -- signal lost or new: forget lock and candidates once the symbols so far are dealt with
        locked : out std_logic; behind : out std_logic; overflow : out std_logic;
        frames : out unsigned(31 downto 0);            -- frames delivered; the newest is in page frames mod 4
        raddr : in unsigned(9 downto 0); rdata : out std_logic_vector(7 downto 0);
        d_done, d_good, d_put : out std_logic; d_start : out unsigned(15 downto 0); d_hyp : out std_logic_vector(1 downto 0); d_metric, d_weight : out unsigned(13 downto 0));
end entity;
architecture rtl of rx_frame is
  constant SYNC : std_logic_vector(23 downto 0) := x"02B8DB";
  type st_t is (WAITS, SY, SYE, T1, T2, T3, D0, D1, DJ, S0A, S0B, S0C, DIVI, DIVR, V0, V1, V2, V3, V4, V5, V6, ACS, VW, TB0, TB1, TB2, CHK, CHK2, FINI);
  signal st : st_t := WAITS;
  type ring_t is array (0 to 4095) of std_logic_vector(15 downto 0); signal ring : ring_t; attribute ram_style : string; attribute ram_style of ring : signal is "block";
  signal wp, ns, nx, relp : unsigned(15 downto 0) := (others => '0'); signal rel, lock : std_logic := '0'; signal since : unsigned(4 downto 0) := (others => '0');
  signal ra : unsigned(11 downto 0) := (others => '0'); signal rd : std_logic_vector(15 downto 0) := (others => '0');
  signal cnt : unsigned(11 downto 0) := (others => '0'); signal v1a, v2a : std_logic := '0'; signal b1a, b2a : std_logic := '0';
  signal c0, c1 : signed(12 downto 0) := (others => '0'); signal a0, a1, am : unsigned(12 downto 0) := (others => '0'); signal nxs : std_logic := '0';
  type cf_t is array (0 to 15) of std_logic_vector(17 downto 0); signal cf : cf_t; signal cr : unsigned(3 downto 0) := (others => '0'); signal cn : unsigned(4 downto 0) := (others => '0');
  signal hyp, dh : std_logic_vector(1 downto 0) := "00"; signal ds : unsigned(15 downto 0) := (others => '0'); signal trk : std_logic := '0';     -- trk: decoding the expected frame
  signal sum : unsigned(18 downto 0) := (others => '0'); signal num : unsigned(26 downto 0) := (others => '0'); signal rm : unsigned(19 downto 0) := (others => '0'); signal qq : unsigned(26 downto 0) := (others => '0'); signal dc : unsigned(4 downto 0) := (others => '0');
  signal rr : signed(17 downto 0) := (others => '0'); signal xx : signed(8 downto 0) := (others => '0'); signal pr : signed(26 downto 0) := (others => '0');
  signal row : unsigned(6 downto 0) := (others => '0'); signal col : unsigned(4 downto 0) := (others => '0'); signal pos : unsigned(11 downto 0) := (others => '0');
  signal q0, q1 : unsigned(2 downto 0) := (others => '0'); type bm_t is array (0 to 3) of unsigned(3 downto 0); signal bm : bm_t := (others => (others => '0'));
  signal t : unsigned(10 downto 0) := (others => '0'); signal s : unsigned(5 downto 0) := (others => '0'); signal first, page : std_logic := '0';
  type pm_t is array (0 to 63) of unsigned(13 downto 0); signal pml, pmh : pm_t; attribute ram_style of pml : signal is "distributed"; attribute ram_style of pmh : signal is "distributed";
  signal wm : unsigned(13 downto 0); signal wd, wel, weh : std_logic; signal dsr : std_logic_vector(63 downto 0) := (others => '0');
  type dr_t is array (0 to 2047) of std_logic_vector(63 downto 0); signal dr : dr_t; attribute ram_style of dr : signal is "block"; signal drq : std_logic_vector(63 downto 0) := (others => '0'); signal drwe : std_logic := '0';
  signal bestm, metric, weight : unsigned(13 downto 0) := (others => '0'); signal bests, ts : unsigned(5 downto 0) := (others => '0');
  signal by : std_logic_vector(7 downto 0) := (others => '0'); signal bn : unsigned(2 downto 0) := (others => '0'); signal bc : unsigned(7 downto 0) := (others => '0'); signal lfsr : std_logic_vector(7 downto 0) := x"FF";
  type or_t is array (0 to 1023) of std_logic_vector(7 downto 0); signal oram : or_t; signal owe : std_logic := '0'; signal oad : unsigned(9 downto 0) := (others => '0'); signal odi : std_logic_vector(7 downto 0) := (others => '0');
  signal fcnt : unsigned(31 downto 0) := (others => '0'); signal good, put : std_logic := '0'; signal miss : unsigned(1 downto 0) := "00"; signal lhs, rhs : signed(23 downto 0) := (others => '0');
  function lfsr8(x : std_logic_vector(7 downto 0)) return std_logic_vector is variable l, r : std_logic_vector(7 downto 0);        -- next state and output byte
  begin l := x; for i in 7 downto 0 loop r(i) := l(7); l := l(6 downto 0) & (l(7) xor l(6) xor l(4) xor l(2)); end loop; return l & r; end function;
  function quant(p : signed(26 downto 0)) return unsigned is variable n : signed(27 downto 0);                                      -- (4 - x*R/2^14), 0..7
  begin n := shift_right(to_signed(65536, 28) - p, 14); if n < 0 then return "000"; elsif n > 7 then return "111"; else return unsigned(n(2 downto 0)); end if; end function;
  function off(q : unsigned(2 downto 0)) return unsigned is begin case to_integer(q) is when 0 | 7 => return to_unsigned(7, 3); when 1 | 6 => return to_unsigned(5, 3); when 2 | 5 => return to_unsigned(3, 3); when others => return to_unsigned(1, 3); end case; end function;
begin
  process (clk) begin if rising_edge(clk) then if s_stb = '1' then ring(to_integer(wp(11 downto 0))) <= std_logic_vector(s1) & std_logic_vector(s0); end if; rd <= ring(to_integer(ra)); end if; end process;
  process (clk) begin if rising_edge(clk) then if drwe = '1' then dr(to_integer(t)) <= dsr; end if; drq <= dr(to_integer(t)); end if; end process;
  process (clk) begin if rising_edge(clk) then if owe = '1' then oram(to_integer(oad)) <= odi; end if; rdata <= oram(to_integer(raddr)); end if; end process;
  process (clk) begin if rising_edge(clk) then if st = V3 or st = V4 then pr <= xx * rr; end if; end if; end process;
  -- one state per clock: both predecessors, add, compare, select.  Predecessor j = 1 expects the opposite of both bits.
  process (pml, pmh, s, page, first, bm)
    variable l, h, x, y : unsigned(13 downto 0); variable g1, g2 : std_logic; variable b : unsigned(3 downto 0); variable a : natural range 0 to 63;
  begin
    a := to_integer(page & s(5 downto 1)); l := pml(a); h := pmh(a); if first = '1' then l := (others => '0'); h := (others => '0'); end if;
    g1 := s(0) xor s(1) xor s(2) xor s(3); g2 := s(0) xor s(2) xor s(3) xor s(5);
    if g1 = '0' and g2 = '0' then b := bm(0); elsif g1 = '0' then b := bm(1); elsif g2 = '0' then b := bm(2); else b := bm(3); end if;
    x := l + b; y := h + (14 - b); if y < x then wm <= y; wd <= '1'; else wm <= x; wd <= '0'; end if;
  end process;
  wel <= '1' when st = ACS and s(5) = '0' else '0'; weh <= '1' when st = ACS and s(5) = '1' else '0';
  process (clk) begin if rising_edge(clk) then if wel = '1' then pml(to_integer((not page) & s(4 downto 0))) <= wm; end if; if weh = '1' then pmh(to_integer((not page) & s(4 downto 0))) <= wm; end if; end if; end process;
  locked <= lock; behind <= '0' when st = WAITS and ns = wp and rel = '0' else '1'; frames <= fcnt; overflow <= '1' when wp - ns > 1600 else '0';
  d_good <= good; d_put <= put; d_start <= ds; d_hyp <= dh; d_metric <= metric; d_weight <= weight;
  process (clk)
    variable x0, x1 : signed(7 downto 0); variable x : signed(8 downto 0); variable c : signed(12 downto 0); variable u : unsigned(19 downto 0); variable nl : std_logic_vector(15 downto 0); variable hit, par : std_logic; variable age : signed(15 downto 0); variable cc : std_logic_vector(17 downto 0); variable b : std_logic_vector(7 downto 0);
  begin if rising_edge(clk) then
    v1a <= '0'; v2a <= v1a; b2a <= b1a; drwe <= '0'; owe <= '0'; d_done <= '0';
    if s_stb = '1' then wp <= wp + 1; end if;
    if rls = '1' then rel <= '1'; relp <= wp; end if;
    x0 := signed(rd(7 downto 0)); x1 := signed(rd(15 downto 8));
    case st is
      when WAITS => if rel = '1' and ns = relp then rel <= '0'; lock <= '0'; cn <= (others => '0'); since <= (others => '0');
        elsif ns /= wp then ns <= ns + 1; if since < 24 then since <= since + 1; end if; cnt <= (others => '0'); c0 <= (others => '0'); c1 <= (others => '0'); a0 <= (others => '0'); a1 <= (others => '0');
          if since >= 23 then st <= SY; else st <= D0; end if; end if;
      -- both streams against the sync word, 24 symbols ending at ns
      when SY => ra <= resize(ns - 24 + cnt, 12); v1a <= '1'; b1a <= SYNC(23 - to_integer(cnt(4 downto 0))); cnt <= cnt + 1; if cnt = 23 then st <= SYE; end if;
      when SYE => if v1a = '0' and v2a = '0' then st <= T1; end if;
      when T1 => if a1 > a0 then am <= a1; else am <= a0; end if; st <= T2;
      when T2 | T3 => if st = T2 then c := c0; par := '0'; else c := c1; par := '1'; end if; hit := '0'; age := signed(ns - nx);
        if am /= 0 and resize(unsigned(abs(c)) & "00", 16) >= resize(am, 16) + shift_left(resize(am, 16), 1) and (lock = '0' or age >= -200) then hit := '1'; end if;
        if hit = '1' and cn < 16 then cf(to_integer(cr + cn(3 downto 0))) <= std_logic_vector(ns) & par & c(12); cn <= cn + 1; end if;
        if lock = '1' and ns = nx and ((st = T2 and hyp(1) = '0') or (st = T3 and hyp(1) = '1')) then if hyp(0) = '1' then c := -c; end if;
          if am /= 0 and shift_left(resize(c, 20), 6) >= signed(resize(am * to_unsigned(45, 6), 20)) then nxs <= '1'; else nxs <= '0'; end if; end if;
        if st = T2 then st <= T3; else st <= D0; end if;
      -- is a frame complete?
      when D0 => if lock = '1' then if ns = nx + 2144 then ds <= nx; dh <= hyp; trk <= '1'; st <= DJ; else st <= WAITS; end if; else st <= D1; end if;
      when D1 => cc := cf(to_integer(cr)); age := signed(ns - unsigned(cc(17 downto 2)));
        if lock = '0' and cn /= 0 and age >= 2144 then ds <= unsigned(cc(17 downto 2)); dh <= cc(1 downto 0); trk <= '0'; cr <= cr + 1; cn <= cn - 1; st <= DJ; else st <= WAITS; end if;
      -- sum of magnitudes, then the scale factor 7504*2^14 / sum
      when DJ => sum <= (others => '0'); cnt <= (others => '0'); st <= S0A;
      when S0A => ra <= resize(ds + cnt, 12); v1a <= '1'; cnt <= cnt + 1; if cnt = 2143 then st <= S0B; end if;
      when S0B => if v1a = '0' and v2a = '0' then st <= S0C; end if;
      when S0C => if sum < 2144 then sum <= to_unsigned(2144, 19); end if; num <= to_unsigned(122945536, 27); rm <= (others => '0'); qq <= (others => '0'); dc <= (others => '0'); st <= DIVI;
      when DIVI => u := rm(18 downto 0) & num(26); if u >= sum then u := u - sum; qq <= qq(25 downto 0) & '1'; else qq <= qq(25 downto 0) & '0'; end if; rm <= u; num <= num(25 downto 0) & '0'; dc <= dc + 1; if dc = 26 then st <= DIVR; end if;
      when DIVR => rr <= signed(resize(qq, 18)); t <= (others => '0'); first <= '1'; page <= '0'; row <= to_unsigned(64, 7); col <= (others => '0'); pos <= to_unsigned(64, 12); weight <= (others => '0'); st <= V0;
      -- coded bit 32*row+col sits at (67*col+row) with the last three bits inverted
      when V0 | V1 => ra <= resize(ds, 12) + (pos xor "000000000111"); col <= col + 1; if col = 31 then if row = 66 then row <= (others => '0'); pos <= (others => '0'); else row <= row + 1; pos <= resize(row, 12) + 1; end if; else pos <= pos + 67; end if;
        if st = V0 then st <= V1; else st <= V2; end if;
        -- (the first value of the pair is fetched in V2, the second in V3)
      when V2 | V3 => if dh(1) = '0' then x := resize(x0, 9); else x := resize(x1, 9); end if; if dh(0) = '1' then x := -x; end if; xx <= x; if st = V2 then st <= V3; else st <= V4; end if;
      when V4 => q0 <= quant(pr); st <= V5;
      when V5 => q1 <= quant(pr); st <= V6;
      when V6 => bm(0) <= resize(q0, 4) + q1; bm(1) <= resize(q0, 4) + (7 - q1); bm(2) <= (7 - resize(q0, 4)) + q1; bm(3) <= (7 - resize(q0, 4)) + (7 - q1);
        if t >= 48 and t < 1120 then weight <= weight + off(q0) + off(q1); end if; s <= (others => '0'); st <= ACS;
      when ACS => dsr <= wd & dsr(63 downto 1); if s = 0 or wm < bestm then bestm <= wm; bests <= s; end if; s <= s + 1; if s = 63 then drwe <= '1'; st <= VW; end if;
      when VW => first <= '0'; page <= not page; if t = 1167 then st <= TB0; metric <= bestm; ts <= bests; bn <= (others => '0'); bc <= (others => '0'); lfsr <= x"FF"; else t <= t + 1; st <= V0; end if;
      -- trace back; the last coded bit is bit 0 of byte 0
      when TB0 => st <= TB1;
      when TB1 => st <= TB2;
      when TB2 => ts <= drq(to_integer(ts)) & ts(5 downto 1);
        if t < 1120 then b := ts(0) & by(7 downto 1); by <= b; bn <= bn + 1;
          if bn = 7 then nl := lfsr8(lfsr); lfsr <= nl(15 downto 8); odi <= b xor nl(7 downto 0); oad <= unsigned(std_logic_vector(fcnt(1 downto 0) + 1)) & bc; owe <= '1'; bc <= bc + 1; end if; end if;
        if t = 48 then st <= CHK; else t <= t - 1; st <= TB0; end if;
      when CHK => lhs <= shift_left(to_signed(15008, 24) - signed(resize(metric & '0', 24)), 8); rhs <= signed(resize(weight * to_unsigned(223, 8), 24)); st <= CHK2;
      when CHK2 => if lhs >= rhs then good <= '1'; put <= '1'; else good <= '0'; put <= trk and nxs; end if; st <= FINI;
        -- a frame shifted by 8, 16, 24, 128, 136 or 144 symbols also passes: three times without a sync word means searching again
        if trk = '0' or nxs = '1' then miss <= "00"; else miss <= miss + 1; if miss = 2 then put <= '0'; end if; end if;
      when FINI => d_done <= '1';
        if put = '1' then fcnt <= fcnt + 1; lock <= '1'; hyp <= dh; nx <= ds + 2168; cn <= (others => '0'); st <= WAITS;
        elsif trk = '1' then lock <= '0'; st <= D1; else st <= D1; end if;
    end case;
    if v2a = '1' then
      if st = SY or st = SYE then if b2a = '1' then c0 <= c0 - x0; c1 <= c1 - x1; else c0 <= c0 + x0; c1 <= c1 + x1; end if; a0 <= a0 + unsigned(abs(x0)); a1 <= a1 + unsigned(abs(x1));
      else if dh(1) = '0' then sum <= sum + unsigned(abs(x0)); else sum <= sum + unsigned(abs(x1)); end if; end if; end if;
    if rst = '1' then st <= WAITS; wp <= (others => '0'); ns <= (others => '0'); rel <= '0'; lock <= '0'; cn <= (others => '0'); cr <= (others => '0'); since <= (others => '0'); fcnt <= (others => '0'); nxs <= '0'; end if;
  end if; end process;
end architecture;
