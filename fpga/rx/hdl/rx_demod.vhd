-- Compact Opulent Voice receiver, part 1: gain, carrier removal, interpolation, tone correlators, timing and carrier loops.
-- One sample in; now and then one pair of soft values out.  One multiplier, one sine table, one divider.  Same numbers as fix.cpp.
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all; use work.rx_rom.all;
entity rx_demod is
  port (clk, rst : in std_logic;
        start : in std_logic; xi, xq : in signed(15 downto 0); sh : in unsigned(3 downto 0); busy : out std_logic;
        y_stb : out std_logic; yi, yq : out signed(11 downto 0); xmag : out unsigned(16 downto 0);           -- for the acquisition
        apply : in std_logic; a_inc : in signed(31 downto 0); a_tn : in unsigned(31 downto 0);                -- new carrier and timing
        o_here : out unsigned(30 downto 0); o_freq : out signed(32 downto 0);                                 -- present timing and carrier
        s_stb : out std_logic; s0, s1 : out signed(7 downto 0));
end entity;
architecture rtl of rx_demod is
  constant ONE : unsigned(31 downto 0) := x"10000000";                 -- one sample
  type st_t is (IDLE, G, R0, R1, R2, R3, R4, R5, R6, R7, R8, MIXD, LP, I0, I1, I2, I3, C0, C1, C2, C3, C4, C5, C6, H0,
                P0, P1, P2, P3, P4, P5, P6, P7, P8, P9, P10, P11, P12, P13, P14, P15, DV, P16, P17, ROT1, ROT2, K0, K1, K2, K3, K4, S0S, S1S, S2S, HE, HS, FIN);
  signal st, rret, dret : st_t := IDLE;
  subtype h_t is signed(14 downto 0); subtype w_t is signed(15 downto 0);
  signal x_i, x_q : signed(15 downto 0) := (others => '0');
  signal ra : unsigned(9 downto 0) := (others => '0'); signal rd, sreg, creg : signed(11 downto 0) := (others => '0');
  signal ma, mb : signed(15 downto 0) := (others => '0'); signal p : signed(31 downto 0) := (others => '0');
  signal ar, ai, rr, ri : w_t := (others => '0'); signal rk : unsigned(9 downto 0) := (others => '0'); signal ac_r, ac_i : signed(32 downto 0) := (others => '0');
  signal phi, th1, th2 : unsigned(31 downto 0) := (others => '0'); signal inc : signed(31 downto 0) := (others => '0');
  signal zr, zi, zpr, zpi, qr, qi : signed(13 downto 0) := (others => '0');
  signal tn : unsigned(31 downto 0) := ONE; signal pt : unsigned(3 downto 0) := (others => '0'); signal lo : unsigned(4 downto 0) := (others => '0');
  signal t1 : signed(31 downto 0) := (others => '0'); signal a1r, a1i, a2r, a2i : signed(27 downto 0) := (others => '0');
  type h3_t is array (0 to 2) of h_t; signal h1r, h1i, h2r, h2i : h3_t := (others => (others => '0'));
  signal e1r, e1i, e2r, e2i : h_t := (others => '0'); signal y1r, y1i, y2r, y2i, er, ei, lr, li, r1r, r1i, r2r, r2i, yr, yy : w_t := (others => '0');
  signal ac1, ac2 : unsigned(31 downto 0) := (others => '0'); signal sel1, neg, odd : std_logic := '0';
  signal pe, pl : unsigned(21 downto 0) := (others => '0'); signal den : unsigned(22 downto 0) := (others => '0'); signal rem_q : unsigned(23 downto 0) := (others => '0');
  signal quo : unsigned(12 downto 0) := (others => '0'); signal dcnt : unsigned(3 downto 0) := (others => '0');
  signal terr : signed(13 downto 0) := (others => '0'); signal tf : signed(19 downto 0) := (others => '0'); signal adj : signed(27 downto 0) := (others => '0');
  signal ce : signed(11 downto 0) := (others => '0'); signal f1, f2 : signed(28 downto 0) := (others => '0'); signal mx, mn : unsigned(15 downto 0) := (others => '0');
  signal xp, yp : w_t := (others => '0'); signal aa, bb : signed(16 downto 0) := (others => '0'); signal n0, n1, n0p, n1p : signed(17 downto 0) := (others => '0');
  signal skip : unsigned(1 downto 0) := "00";
  function gain(x : signed(15 downto 0); s : unsigned(3 downto 0)) return signed is variable t : signed(22 downto 0);
  begin t := shift_right(x & "0000000", to_integer(s)); if t > 2047 then return to_signed(2047, 12); elsif t < -2047 then return to_signed(-2047, 12); else return resize(t, 12); end if; end function;
  function rs11(x : signed) return signed is variable t : signed(x'length downto 0); begin t := resize(x, x'length + 1) + 1024; return shift_right(t, 11); end function;
  function softv(a, b : signed(17 downto 0)) return signed is variable x, y, m : unsigned(17 downto 0); variable t : signed(18 downto 0);
  begin x := unsigned(abs(a)); y := unsigned(abs(b)); if x < y then m := x; else m := y; end if; t := signed('0' & m); if (a(17) xor b(17)) = '1' then t := -t; end if;
    t := shift_right(t + 32, 6); if t > 127 then return to_signed(127, 8); elsif t < -127 then return to_signed(-127, 8); else return resize(t, 8); end if; end function;
begin
  process (clk) begin if rising_edge(clk) then rd <= to_signed(SINE(to_integer(ra)), 12); if st /= IDLE then p <= ma * mb; end if; end if; end process;
  busy <= '0' when st = IDLE and start = '0' else '1';
  o_here <= resize(tn - (pt & x"0000000"), 31); o_freq <= resize(inc, 33) + shift_right(resize(f1, 33) + resize(f2, 33), 4);
  process (clk)
    variable v : signed(32 downto 0); variable u : unsigned(23 downto 0); variable w : signed(20 downto 0); variable c : signed(11 downto 0); variable g1, g2 : signed(11 downto 0);
  begin if rising_edge(clk) then
    y_stb <= '0'; s_stb <= '0';
    case st is
      when IDLE => if start = '1' then x_i <= xi; x_q <= xq; st <= G; end if;
        if apply = '1' then inc <= a_inc; tn <= a_tn; pt <= (others => '0'); lo <= (others => '0'); a1r <= (others => '0'); a1i <= (others => '0'); a2r <= (others => '0'); a2i <= (others => '0');
          tf <= (others => '0'); adj <= (others => '0'); f1 <= (others => '0'); f2 <= (others => '0'); skip <= "11"; end if;
      when G => g1 := gain(x_i, sh); g2 := gain(x_q, sh); yi <= g1; yq <= g2; xmag <= resize(unsigned(abs(resize(x_i, 17))), 17) + resize(unsigned(abs(resize(x_q, 17))), 17); y_stb <= '1';
        ar <= resize(g1, 16); ai <= resize(g2, 16); rk <= phi(31 downto 22); rret <= MIXD; st <= R0;
      -- (rr, ri) = (ar, ai) turned back by rk/1024 of a turn
      when R0 => ra <= rk; st <= R1;
      when R1 => ra <= rk + 256; st <= R2;
      when R2 => sreg <= rd; ma <= ar; mb <= resize(rd, 16); st <= R3;
      when R3 => creg <= rd; ma <= ar; mb <= resize(rd, 16); st <= R4;
      when R4 => ac_i <= -resize(p, 33); ma <= ai; mb <= resize(sreg, 16); st <= R5;
      when R5 => ac_r <= resize(p, 33); ma <= ai; mb <= resize(creg, 16); st <= R6;
      when R6 => ac_r <= ac_r + p; st <= R7;
      when R7 => ac_i <= ac_i + p; st <= R8;
      when R8 => rr <= resize(rs11(ac_r), 16); ri <= resize(rs11(ac_i), 16); st <= rret;
      when MIXD => zr <= resize(rr, 14); zi <= resize(ri, 14); st <= LP;
      when LP => if tn <= ONE then st <= I0; else st <= FIN; end if;
      -- straight line between the last sample (0) and this one (256)
      when I0 => ma <= signed(resize(tn(28 downto 20), 16)); mb <= resize(zr, 16) - resize(zpr, 16); st <= I1;
      when I1 => mb <= resize(zi, 16) - resize(zpi, 16); ra <= lo & "00000"; st <= I2;
      when I2 => qr <= zpr + resize(shift_right(p, 8), 14); ra <= (lo & "00000") + 256; st <= I3;
      when I3 => qi <= zpi + resize(shift_right(p, 8), 14); sreg <= rd; st <= C0;
      when C0 => creg <= rd; ma <= resize(qr, 16); mb <= resize(rd, 16); st <= C1;
      when C1 => ma <= resize(qi, 16); mb <= resize(sreg, 16); st <= C2;
      when C2 => t1 <= p; ma <= resize(qi, 16); mb <= resize(creg, 16); st <= C3;
      when C3 => a1r <= a1r + resize(t1, 28) + resize(p, 28); a2r <= a2r + resize(t1, 28) - resize(p, 28); ma <= resize(qr, 16); mb <= resize(sreg, 16); st <= C4;
      when C4 => t1 <= p; st <= C5;
      when C5 => a1i <= a1i + resize(t1, 28) - resize(p, 28); a2i <= a2i + resize(t1, 28) + resize(p, 28); lo <= lo + 1; pt <= pt + 1; tn <= tn + ONE; st <= C6;
      when C6 => if pt = 4 or pt = 8 then h1r(2) <= resize(rs11(a1r), 15); h1i(2) <= resize(rs11(a1i), 15); h2r(2) <= resize(rs11(a2r), 15); h2i(2) <= resize(rs11(a2i), 15);
          a1r <= (others => '0'); a1i <= (others => '0'); a2r <= (others => '0'); a2i <= (others => '0'); st <= H0; else st <= LP; end if;
      -- a half symbol is complete.  At pt = 4 symbol k and both its neighbouring halves are known.
      when H0 => y1r <= resize(h1r(0), 16) + h1r(1); y1i <= resize(h1i(0), 16) + h1i(1); y2r <= resize(h2r(0), 16) + h2r(1); y2i <= resize(h2i(0), 16) + h2i(1);
        if pt = 8 then st <= HS; elsif skip /= 0 then skip <= skip - 1; st <= HE; else st <= P0; end if;
      when P0 => ma <= y1r; mb <= y1r; st <= P1;
      when P1 => ma <= y1i; mb <= y1i; st <= P2;
      when P2 => ac1 <= unsigned(p); ma <= y2r; mb <= y2r; st <= P3;
      when P3 => ac1 <= ac1 + unsigned(p); ma <= y2i; mb <= y2i; st <= P4;
      when P4 => ac2 <= unsigned(p); st <= P5;
      when P5 => ac2 <= ac2 + unsigned(p); st <= P6;
      when P6 => if ac1 > ac2 then sel1 <= '1'; else sel1 <= '0'; end if; st <= P7;
      when P7 => if sel1 = '1' then er <= resize(e1r, 16) + h1r(0); ei <= resize(e1i, 16) + h1i(0); lr <= resize(h1r(1), 16) + h1r(2); li <= resize(h1i(1), 16) + h1i(2);
                 else er <= resize(e2r, 16) + h2r(0); ei <= resize(e2i, 16) + h2i(0); lr <= resize(h2r(1), 16) + h2r(2); li <= resize(h2i(1), 16) + h2i(2); end if; st <= P8;
      when P8 => ma <= er; mb <= er; st <= P9;
      when P9 => ma <= ei; mb <= ei; st <= P10;
      when P10 => ac1 <= unsigned(p); ma <= lr; mb <= lr; st <= P11;
      when P11 => ac1 <= ac1 + unsigned(p); ma <= li; mb <= li; st <= P12;
      when P12 => ac2 <= unsigned(p); st <= P13;
      when P13 => ac2 <= ac2 + unsigned(p); st <= P14;
      when P14 => pe <= ac1(31 downto 10); pl <= ac2(31 downto 10); st <= P15;
      when P15 => den <= resize(pe, 23) + pl; if pl < pe then neg <= '1'; rem_q <= resize(pe - pl, 24); else neg <= '0'; rem_q <= resize(pl - pe, 24); end if;
        quo <= (others => '0'); dcnt <= to_unsigned(13, 4); dret <= P16; st <= DV;
      -- quo = rem_q / den, first bit is the units
      when DV => u := rem_q; if u >= den and den /= 0 then u := u - den; quo <= quo(11 downto 0) & '1'; else quo <= quo(11 downto 0) & '0'; end if; rem_q <= u(22 downto 0) & '0';
        dcnt <= dcnt - 1; if dcnt = 1 then st <= dret; end if;
      when P16 => if neg = '1' then terr <= -signed(resize(quo, 14)); else terr <= signed(resize(quo, 14)); end if; st <= P17;
      when P17 => w := resize(tf, 21) + resize(terr, 21) + shift_left(resize(terr, 21), 1); if w > 214748 then w := to_signed(214748, 21); elsif w < -214748 then w := to_signed(-214748, 21); end if;
        tf <= resize(w, 20); adj <= shift_left(resize(terr, 28), 11) + shift_left(resize(terr, 28), 7) + resize(w, 28);
        ar <= y1r; ai <= y1i; rk <= th1(31 downto 22); rret <= ROT1; st <= R0;
      when ROT1 => r1r <= rr; r1i <= ri; ar <= y2r; ai <= y2i; rk <= th2(31 downto 22); rret <= ROT2; st <= R0;
      when ROT2 => r2r <= rr; r2i <= ri; if sel1 = '1' then yr <= r1r; yy <= r1i; else yr <= rr; yy <= ri; end if; st <= K0;
      when K0 => if abs(yr) > abs(yy) then mx <= unsigned(abs(yr)); mn <= unsigned(abs(yy)); else mx <= unsigned(abs(yy)); mn <= unsigned(abs(yr)); end if; st <= K1;
      when K1 => den <= resize(mx, 23) + mn(15 downto 2) + mn(15 downto 3); rem_q <= resize(unsigned(abs(yr)), 24); quo <= (others => '0'); dcnt <= to_unsigned(11, 4); dret <= K2; st <= DV;
      when K2 => c := signed(resize(quo, 12)); if (yr(15) xor yy(15)) = '0' then c := -c; end if; ce <= c; st <= K3;
      when K3 => v := shift_left(resize(ce, 33), 7); if sel1 = '1' then v := v + f1; else v := v + f2; end if; if v > 134217728 then v := to_signed(134217728, 33); elsif v < -134217728 then v := to_signed(-134217728, 33); end if;
        if sel1 = '1' then f1 <= resize(v, 29); th1 <= th1 + unsigned(shift_left(resize(ce, 32), 12)) + unsigned(shift_left(resize(ce, 32), 11));
        else f2 <= resize(v, 29); th2 <= th2 + unsigned(shift_left(resize(ce, 32), 12)) + unsigned(shift_left(resize(ce, 32), 11)); end if; st <= K4;
      when K4 => th1 <= th1 + unsigned(resize(f1, 32)); th2 <= th2 + unsigned(resize(f2, 32)); st <= S0S;
      when S0S => aa <= resize(xp, 17) + r1i; bb <= resize(yp, 17) + r2i; xp <= r1i; yp <= r2i; st <= S1S;
      when S1S => if odd = '1' then n0 <= resize(aa, 18) + bb; n1 <= resize(aa, 18) - bb; else n0 <= resize(aa, 18) - bb; n1 <= resize(aa, 18) + bb; end if; odd <= not odd; st <= S2S;
      when S2S => s0 <= softv(n0, n0p); s1 <= softv(n1, n1p); n0p <= n0; n1p <= n1; s_stb <= '1'; st <= HE;
      when HE => e1r <= h1r(1); e1i <= h1i(1); e2r <= h2r(1); e2i <= h2i(1); st <= HS;
      when HS => h1r(0 to 1) <= h1r(1 to 2); h1i(0 to 1) <= h1i(1 to 2); h2r(0 to 1) <= h2r(1 to 2); h2i(0 to 1) <= h2i(1 to 2);
        if pt = 8 then pt <= (others => '0'); tn <= tn + unsigned(resize(adj, 32)); adj <= (others => '0'); end if; st <= LP;
      when FIN => tn <= tn - ONE; zpr <= zr; zpi <= zi; phi <= phi + unsigned(inc); st <= IDLE;
    end case;
    if rst = '1' then st <= IDLE; phi <= (others => '0'); inc <= (others => '0'); tn <= ONE; pt <= (others => '0'); lo <= (others => '0'); th1 <= (others => '0'); th2 <= (others => '0'); f1 <= (others => '0'); f2 <= (others => '0');
      tf <= (others => '0'); adj <= (others => '0'); skip <= "00"; odd <= '0'; xp <= (others => '0'); yp <= (others => '0'); n0p <= (others => '0'); n1p <= (others => '0'); zpr <= (others => '0'); zpi <= (others => '0');
      a1r <= (others => '0'); a1i <= (others => '0'); a2r <= (others => '0'); a2i <= (others => '0'); h1r <= (others => (others => '0')); h1i <= (others => (others => '0')); h2r <= (others => (others => '0')); h2i <= (others => (others => '0'));
      e1r <= (others => '0'); e1i <= (others => '0'); e2r <= (others => '0'); e2i <= (others => '0'); end if;
  end if; end process;
end architecture;
