-- Compact Opulent Voice receiver, part 2: acquisition.  Collects 20 ms (8672 samples), squares them, looks for the two tone lines with
-- two 2048-point FFTs, and gives carrier offset (bin) and symbol timing (angle).  Then waits for 'again'.  Same numbers as fix.cpp.
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all; use work.rx_rom.all;
entity rx_acq is
  port (clk, rst : in std_logic;
        y_stb : in std_logic; yi, yq : in signed(11 downto 0); xmag : in unsigned(16 downto 0);
        busy : out std_logic;                          -- still working on a sample
        full : out std_logic;                          -- block complete: takes no more samples until 'again'
        ready : out std_logic;                         -- result valid
        again : in std_logic;
        found : out std_logic; bin : out signed(10 downto 0); angle : out unsigned(15 downto 0); mag : out unsigned(29 downto 0));
end entity;
architecture rtl of rx_acq is
  type st_t is (COLLECT, Q0, Q1, Q2, Q3, Q4, Q5, Q6, Q7, Q8, Q9, Q10, Q11, Q12, Q13, Q14, ZERO, FSTART, FRUN, FFLUSH, PRUN, PFLUSH, Z0, Z1, Z2, N0, N1, CORD, TEST, DONE);
  signal st : st_t := COLLECT;
  signal an : unsigned(13 downto 0) := (others => '0'); signal magr : unsigned(29 downto 0) := (others => '0');
  signal vr, vi : signed(12 downto 0) := (others => '0'); signal qr, qi : signed(17 downto 0) := (others => '0');
  signal ma, mb : signed(17 downto 0) := (others => '0'); signal p, t1 : signed(35 downto 0) := (others => '0'); signal e : unsigned(47 downto 0) := (others => '0');
  signal cc, ss : signed(17 downto 0) := (others => '0'); signal ar, ai, br, bi : signed(18 downto 0) := (others => '0'); signal aur, aui, adr, adi : signed(20 downto 0) := (others => '0');
  signal m : unsigned(11 downto 0) := (others => '0');
  type ram_t is array (0 to 2047) of std_logic_vector(35 downto 0);
  shared variable ramu, ramd : ram_t;
  signal ada, adb : unsigned(10 downto 0) := (others => '0'); signal weu, wed : std_logic := '0'; signal web : std_logic := '0';
  signal dib, dua, dub, dda, ddb, qa, qb, dwu, dwd : std_logic_vector(35 downto 0) := (others => '0');
  signal wa : unsigned(9 downto 0) := (others => '0'); signal rc, rs : signed(11 downto 0) := (others => '0');
  signal k : unsigned(10 downto 0) := (others => '0'); signal stage : unsigned(3 downto 0) := (others => '0'); signal ph, arr : std_logic := '0'; signal fl : unsigned(3 downto 0) := (others => '0');
  type ad_t is array (1 to 5) of unsigned(10 downto 0); signal di, dj : ad_t := (others => (others => '0')); signal dv : std_logic_vector(1 to 5) := (others => '0');
  signal x1, x2, x3, x4 : signed(17 downto 0) := (others => '0'); signal w1, w2, w3, w4 : signed(17 downto 0) := (others => '0');       -- multiplier inputs
  signal m1, m2, m3, m4 : signed(35 downto 0) := (others => '0');
  signal c0r, c0i, c1r, c1i : signed(17 downto 0) := (others => '0'); signal bbr, bbi : signed(18 downto 0) := (others => '0'); signal ur, ui, lr, li : signed(17 downto 0) := (others => '0');
  signal pk : signed(10 downto 0) := (others => '0'); type pk_t is array (1 to 4) of signed(10 downto 0); signal dk : pk_t := (others => (others => '0')); signal pv : std_logic_vector(1 to 4) := (others => '0');
  signal pu, pd, bpu, bpd : unsigned(35 downto 0) := (others => '0'); signal best : unsigned(36 downto 0) := (others => '0'); signal bestv, slow, fast : std_logic := '0';
  signal su1, su2, sd1, sd2, bu, bd : std_logic_vector(35 downto 0) := (others => '0'); signal bb : signed(10 downto 0) := (others => '0');
  signal cx, cy : signed(29 downto 0) := (others => '0'); signal ang : unsigned(15 downto 0) := (others => '0'); signal it : unsigned(5 downto 0) := (others => '0');
  type at_t is array (0 to 13) of integer range 0 to 8192; constant ATN : at_t := (8192, 4836, 2555, 1297, 651, 326, 163, 81, 41, 20, 10, 5, 3, 1);
  function rnd(x : signed; n : natural) return signed is variable t : signed(x'length downto 0); begin t := resize(x, x'length + 1) + to_signed(2**(n-1), x'length + 1); return shift_right(t, n); end function;
  function rev(x : unsigned(10 downto 0)) return unsigned is variable r : unsigned(10 downto 0); begin for i in 0 to 10 loop r(i) := x(10 - i); end loop; return r; end function;
  function c8(i : unsigned(2 downto 0)) return signed is begin case to_integer(i) is when 0 => return to_signed(2047, 18); when 1 | 7 => return to_signed(1447, 18); when 2 | 6 => return to_signed(0, 18); when 4 => return to_signed(-2047, 18); when others => return to_signed(-1447, 18); end case; end function;
begin
  -- two memories with two ports each
  process (clk) begin if rising_edge(clk) then if weu = '1' then ramu(to_integer(ada)) := dwu; end if; dua <= ramu(to_integer(ada)); end if; end process;
  process (clk) begin if rising_edge(clk) then if weu = '1' and web = '1' then ramu(to_integer(adb)) := dib; end if; dub <= ramu(to_integer(adb)); end if; end process;
  process (clk) begin if rising_edge(clk) then if wed = '1' then ramd(to_integer(ada)) := dwd; end if; dda <= ramd(to_integer(ada)); end if; end process;
  process (clk) begin if rising_edge(clk) then if wed = '1' and web = '1' then ramd(to_integer(adb)) := dib; end if; ddb <= ramd(to_integer(adb)); end if; end process;
  qa <= dua when arr = '0' else dda; qb <= dub when arr = '0' else ddb;
  process (clk) begin if rising_edge(clk) then rs <= to_signed(SINE(to_integer(wa)), 12); rc <= to_signed(SINE(to_integer(wa + 256)), 12); if slow = '1' then p <= ma * mb; end if; if fast = '1' then m1 <= x1 * w1; m2 <= x2 * w2; m3 <= x3 * w3; m4 <= x4 * w4; end if; end if; end process;
  slow <= '0' when st = COLLECT or st = DONE or st = ZERO or fast = '1' else '1'; fast <= '1' when st = FRUN or st = FFLUSH or st = PRUN or st = PFLUSH or st = Z0 or st = FSTART else '0';
  -- what the four fast multipliers see
  process (st, qb, rc, rs, dua, dda, bu, bd) begin
    if st = PRUN or st = PFLUSH then x1 <= signed(dua(35 downto 18)); w1 <= signed(dua(35 downto 18)); x2 <= signed(dua(17 downto 0)); w2 <= signed(dua(17 downto 0));
      x3 <= signed(dda(35 downto 18)); w3 <= signed(dda(35 downto 18)); x4 <= signed(dda(17 downto 0)); w4 <= signed(dda(17 downto 0));
    elsif st = Z0 then x1 <= signed(bd(35 downto 18)); w1 <= signed(bu(35 downto 18)); x2 <= signed(bd(17 downto 0)); w2 <= signed(bu(17 downto 0));      -- B * conj(A)
      x3 <= signed(bd(17 downto 0)); w3 <= signed(bu(35 downto 18)); x4 <= signed(bd(35 downto 18)); w4 <= signed(bu(17 downto 0));
    else x1 <= signed(qb(35 downto 18)); w1 <= resize(rc, 18); x2 <= signed(qb(17 downto 0)); w2 <= resize(rs, 18); x3 <= signed(qb(17 downto 0)); w3 <= resize(rc, 18); x4 <= signed(qb(35 downto 18)); w4 <= resize(rs, 18); end if;
  end process;
  busy <= '0' when (st = COLLECT or st = DONE or an = 8672) and y_stb = '0' else '1'; full <= '1' when an = 8672 else '0'; ready <= '1' when st = DONE else '0';
  mag <= magr; bin <= bb; angle <= ang;
  process (clk)
    variable lo, i, j : unsigned(10 downto 0); variable kk : unsigned(10 downto 0); variable pp : unsigned(36 downto 0); variable x, y, dx, dy : signed(29 downto 0); variable et : unsigned(23 downto 0); variable sm : unsigned(35 downto 0);
  begin if rising_edge(clk) then
    weu <= '0'; wed <= '0'; web <= '0'; dv <= '0' & dv(1 to 4); di(2 to 5) <= di(1 to 4); dj(2 to 5) <= dj(1 to 4); pv <= '0' & pv(1 to 3); dk(2 to 4) <= dk(1 to 3);
    if y_stb = '1' and an /= 8672 then magr <= magr + xmag; end if;
    case st is
      when COLLECT => if y_stb = '1' then vr <= vr + yi; vi <= vi + yq; an <= an + 1; if an(0) = '1' then st <= Q0; end if; end if;
      when Q0 => ma <= resize(vr, 18); mb <= resize(vr, 18); st <= Q1;
      when Q1 => ma <= resize(vi, 18); mb <= resize(vi, 18); st <= Q2;
      when Q2 => t1 <= p; ma <= resize(vr, 18); mb <= resize(vi, 18); st <= Q3;
      when Q3 => qr <= resize(rnd(t1 - p, 8), 18); st <= Q4;
      when Q4 => qi <= resize(rnd(p, 7), 18); vr <= (others => '0'); vi <= (others => '0'); st <= Q5;
      when Q5 => ma <= qr; mb <= qr; cc <= c8(m(2 downto 0)); ss <= c8(m(2 downto 0) - 2); st <= Q6;                              -- sin(x) = cos(x - 1/4 turn)
      when Q6 => ma <= qi; mb <= qi; st <= Q7;
      when Q7 => e <= e + unsigned(p); ma <= qr; mb <= cc; st <= Q8;
      when Q8 => e <= e + unsigned(p); ma <= qi; mb <= ss; st <= Q9;
      when Q9 => t1 <= p; ma <= qi; mb <= cc; st <= Q10;
      when Q10 => ar <= resize(rnd(t1 + p, 11), 19); br <= resize(rnd(t1 - p, 11), 19); ma <= qr; mb <= ss; st <= Q11;
      when Q11 => t1 <= p; st <= Q12;
      when Q12 => ai <= resize(rnd(t1 - p, 11), 19); bi <= resize(rnd(t1 + p, 11), 19); st <= Q13;
      when Q13 => aur <= aur + ar; aui <= aui + ai; adr <= adr + br; adi <= adi + bi; m <= m + 1; if m(1 downto 0) = 3 then st <= Q14; elsif an = 8672 then st <= ZERO; else st <= COLLECT; end if;
      when Q14 => dwu <= std_logic_vector(resize(rnd(aur, 3), 18)) & std_logic_vector(resize(rnd(aui, 3), 18)); dwd <= std_logic_vector(resize(rnd(adr, 3), 18)) & std_logic_vector(resize(rnd(adi, 3), 18));
        aur <= (others => '0'); aui <= (others => '0'); adr <= (others => '0'); adi <= (others => '0'); kk := k; ada <= rev(kk); weu <= '1'; wed <= '1'; k <= k + 1; if an = 8672 then st <= ZERO; else st <= COLLECT; end if;
      when ZERO => ada <= rev(k); dwu <= (others => '0'); dwd <= (others => '0'); weu <= '1'; wed <= '1'; k <= k + 1; if k = 2047 then st <= FSTART; stage <= (others => '0'); arr <= '0'; end if;
      when FSTART => k <= (others => '0'); ph <= '0'; st <= FRUN;
      -- one butterfly every two clocks: read in one, write an earlier result in the other
      when FRUN | FFLUSH => ph <= not ph; fl <= fl + 1;
        if ph = '0' then
          lo := k and (shift_left(to_unsigned(1, 11), to_integer(stage)) - 1); i := shift_left(k - lo, 1) or lo; j := i + shift_left(to_unsigned(1, 11), to_integer(stage));
          if st = FRUN then ada <= i; adb <= j; wa <= resize(shift_right(shift_left(resize(lo, 12), 10 - to_integer(stage)), 1), 10); di(1) <= i; dj(1) <= j; dv(1) <= '1'; k <= k + 1; if k = 1023 then st <= FFLUSH; fl <= (others => '0'); end if; end if;
        elsif dv(5) = '1' then ada <= di(5); adb <= dj(5); dwu <= std_logic_vector(ur) & std_logic_vector(ui); dwd <= std_logic_vector(ur) & std_logic_vector(ui); dib <= std_logic_vector(lr) & std_logic_vector(li); web <= '1'; weu <= not arr; wed <= arr; end if;
        if st = FFLUSH and fl = 9 then if stage = 10 then stage <= (others => '0'); if arr = '1' then st <= PRUN; pk <= to_signed(-378, 11); bestv <= '0'; best <= (others => '0'); else arr <= '1'; st <= FSTART; end if; else stage <= stage + 1; st <= FSTART; end if; end if;
      when PRUN => ada <= unsigned(pk); dk(1) <= pk; pv(1) <= '1'; pk <= pk + 1; if pk = 378 then st <= PFLUSH; fl <= (others => '0'); end if;
      when PFLUSH => fl <= fl + 1; if fl = 7 then st <= Z0; end if;
      when Z0 => st <= Z1;                                                            -- products of the best bin's lines
      when Z1 => cx <= resize(rnd(m1 + m2, 8), 30); cy <= resize(rnd(m3 - m4, 8), 30); it <= (others => '0'); st <= N0;
      when Z2 => st <= N0;
      when N0 => if cx > 131071 or cx < -131072 or cy > 131071 or cy < -131072 then cx <= shift_right(cx, 1); cy <= shift_right(cy, 1); else st <= N1; end if;
      when N1 => if it < 40 and cx < 65536 and cx >= -65536 and cy < 65536 and cy >= -65536 then cx <= shift_left(cx, 1); cy <= shift_left(cy, 1); it <= it + 1;
                 else it <= (others => '0'); if cx < 0 then cx <= -cx; cy <= -cy; ang <= x"8000"; else ang <= x"0000"; end if; st <= CORD; end if;
      when CORD => x := cx; y := cy; dx := shift_right(y, to_integer(it(3 downto 0))); dy := shift_right(x, to_integer(it(3 downto 0)));
        if y >= 0 then cx <= x + dx; cy <= y - dy; ang <= ang + ATN(to_integer(it(3 downto 0))); else cx <= x - dx; cy <= y + dy; ang <= ang - ATN(to_integer(it(3 downto 0))); end if;
        it <= it + 1; if it = 13 then st <= TEST; end if;
      when TEST => et := e(47 downto 24); if bpu < bpd then sm := bpu; else sm := bpd; end if;
        if et >= 64 and (best & "0000") >= resize(et * to_unsigned(22, 5), 41) and (sm & "0000") >= resize(et * to_unsigned(5, 5), 40) then found <= '1'; else found <= '0'; end if; st <= DONE;
      when DONE => if again = '1' then st <= COLLECT; an <= (others => '0'); magr <= (others => '0'); e <= (others => '0'); m <= (others => '0'); k <= (others => '0'); end if;
    end case;
    -- butterfly pipeline: products registered above, then rounding, then sum and difference, each halved
    if fast = '1' then
    c0r <= signed(qa(35 downto 18)); c0i <= signed(qa(17 downto 0)); c1r <= c0r; c1i <= c0i;
    bbr <= resize(rnd(m1 + m2, 11), 19); bbi <= resize(rnd(m3 - m4, 11), 19);
    ur <= resize(rnd(resize(c1r, 20) + bbr, 1), 18); ui <= resize(rnd(resize(c1i, 20) + bbi, 1), 18); lr <= resize(rnd(resize(c1r, 20) - bbr, 1), 18); li <= resize(rnd(resize(c1i, 20) - bbi, 1), 18);
    -- peak search pipeline
    su1 <= dua; sd1 <= dda; su2 <= su1; sd2 <= sd1; pu <= unsigned(m1 + m2); pd <= unsigned(m3 + m4);
    pp := resize(pu, 37) + pd; if pv(4) = '1' and (bestv = '0' or pp > best) then best <= pp; bestv <= '1'; bb <= dk(4); bu <= su2; bd <= sd2; bpu <= pu; bpd <= pd; end if;
    end if;
    if rst = '1' then st <= COLLECT; an <= (others => '0'); magr <= (others => '0'); e <= (others => '0'); m <= (others => '0'); k <= (others => '0'); vr <= (others => '0'); vi <= (others => '0');
      aur <= (others => '0'); aui <= (others => '0'); adr <= (others => '0'); adi <= (others => '0'); end if;
  end if; end process;
end architecture;
