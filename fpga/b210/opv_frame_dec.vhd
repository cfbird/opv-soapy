-- Opulent Voice frame decoder for the B210's user registers.
-- Write 268 words of 8 soft values (value n in bits 4n+2..4n, 0 = sure '0', 7 = sure '1', in received order).
-- The frame then decodes by itself; read 17 words of payload (byte 0 in the low byte).  VHDL-93, one clock.
-- Viterbi: ORI's viterbi_decoder_k7_soft with the 171/133 and tail-biting patch.
library ieee; use ieee.std_logic_1164.all; use ieee.numeric_std.all;
entity opv_frame_dec is
  port (clk, rst : in std_logic;
        wr       : in std_logic; wdata : in std_logic_vector(31 downto 0);
        clear    : in std_logic;                       -- forget a partly written frame
        raddr    : in std_logic_vector(4 downto 0); rdata : out std_logic_vector(63 downto 0);
        status   : out std_logic_vector(63 downto 0));  -- A9 | busy(48) | path metric(47..32) | frames done(31..0)
end entity;
architecture rtl of opv_frame_dec is
  constant N : natural := 1072;
  component viterbi_decoder_k7_soft
    generic (PAYLOAD_BITS, ENCODED_BITS, TRACEBACK_DEPTH, SOFT_WIDTH, WRAP : natural);
    port (clk, aresetn, start : in std_logic; busy, done : out std_logic;
          input_soft_g1, input_soft_g2 : in std_logic_vector(3215 downto 0);
          output_bits : out std_logic_vector(1071 downto 0); debug_path_metric : out std_logic_vector(15 downto 0));
  end component;
  type st_t is (LOAD, FILL, DRAIN, RUN, PACK); signal st : st_t := LOAD;
  type sram_t is array (0 to 511) of std_logic_vector(23 downto 0); signal sram : sram_t;
  type oram_t is array (0 to 31) of std_logic_vector(63 downto 0); signal oram : oram_t := (others => (others => '0'));
  signal wptr : unsigned(8 downto 0) := (others => '0'); signal swe : std_logic; signal sdi, sdo : std_logic_vector(23 downto 0);
  signal pos : unsigned(11 downto 0) := (others => '0'); signal row : unsigned(6 downto 0) := (others => '0'); signal col : unsigned(4 downto 0) := (others => '0');
  signal v1, odd1 : std_logic := '0'; signal idx1 : unsigned(2 downto 0) := "000"; signal soft, g1t : std_logic_vector(2 downto 0) := "000";
  signal g1, g2 : std_logic_vector(3215 downto 0) := (others => '0'); signal dcnt : unsigned(1 downto 0) := "00";
  signal start, vdone, rstn : std_logic := '0'; signal obits, osr : std_logic_vector(N-1 downto 0); signal pm : std_logic_vector(15 downto 0);
  signal lfsr : std_logic_vector(7 downto 0) := x"FF"; signal bcnt : unsigned(7 downto 0) := (others => '0'); signal word : std_logic_vector(63 downto 0) := (others => '0');
  signal owe : std_logic := '0'; signal oadr : unsigned(4 downto 0) := (others => '0'); signal frames : unsigned(31 downto 0) := (others => '0');
  signal metric : std_logic_vector(15 downto 0) := (others => '0'); signal busy, rst_q : std_logic := '0';
  function lfsr8(s : std_logic_vector(7 downto 0)) return std_logic_vector is   -- next state (15..8) and output byte (7..0)
    variable l, r : std_logic_vector(7 downto 0);
  begin
    l := s; for i in 7 downto 0 loop r(i) := l(7); l := l(6 downto 0) & (l(7) xor l(6) xor l(4) xor l(2)); end loop; return l & r;
  end function;
begin
  pk : for i in 0 to 7 generate sdi(3*i+2 downto 3*i) <= wdata(4*i+2 downto 4*i); end generate;
  swe <= wr when st = LOAD else '0';
  process (clk) begin if rising_edge(clk) then       -- soft value memory, one word = 8 values
    if swe = '1' then sram(to_integer(wptr)) <= sdi; end if; sdo <= sram(to_integer(pos(11 downto 3))); end if; end process;
  process (sdo, idx1) variable i : natural range 0 to 7; begin i := to_integer(idx1); soft <= sdo(3*i+2 downto 3*i); end process;
  rstn <= not rst_q; busy <= '0' when st = LOAD else '1';
  process (clk)
    variable b, o : std_logic_vector(7 downto 0); variable nx : std_logic_vector(15 downto 0);
  begin if rising_edge(clk) then
    rst_q <= rst; start <= '0'; owe <= '0'; v1 <= '0';
    -- one clock after the address: value (pos mod 8) of a word is sent last first
    if v1 = '1' then
      if odd1 = '0' then g1t <= soft; else g1 <= g1t & g1(3215 downto 3); g2 <= soft & g2(3215 downto 3); end if;
    end if;
    case st is
      when LOAD =>
        pos <= (others => '0'); row <= (others => '0'); col <= (others => '0');
        if clear = '1' then wptr <= (others => '0');
        elsif wr = '1' then if wptr = 267 then wptr <= (others => '0'); st <= FILL; else wptr <= wptr + 1; end if; end if;
      when FILL =>                                    -- coded bit 32*row+col sits at 67*col+row
        v1 <= '1'; odd1 <= col(0); idx1 <= not pos(2 downto 0); col <= col + 1; dcnt <= "00";
        if col = 31 then row <= row + 1; pos <= resize(row, 12) + 1; if row = 66 then st <= DRAIN; end if; else pos <= pos + 67; end if;
      when DRAIN => dcnt <= dcnt + 1; if dcnt = 3 then start <= '1'; st <= RUN; end if;
      when RUN => bcnt <= (others => '0'); lfsr <= x"FF"; if vdone = '1' then osr <= obits; metric <= pm; st <= PACK; end if;
      when PACK =>                                    -- payload byte 0 was coded last, bit 7 first
        for j in 0 to 7 loop b(j) := osr(N-1-j); end loop; osr <= osr(N-9 downto 0) & x"00";
        nx := lfsr8(lfsr); lfsr <= nx(15 downto 8); if bcnt < 134 then o := b xor nx(7 downto 0); else o := x"00"; end if;
        word <= o & word(63 downto 8); oadr <= bcnt(7 downto 3); if bcnt(2 downto 0) = 7 then owe <= '1'; end if;
        bcnt <= bcnt + 1; if bcnt = 135 then st <= LOAD; frames <= frames + 1; end if;
    end case;
    if rst_q = '1' then st <= LOAD; wptr <= (others => '0'); frames <= (others => '0'); end if;
  end if; end process;
  process (clk) begin if rising_edge(clk) then if owe = '1' then oram(to_integer(oadr)) <= word; end if; end if; end process;
  rdata <= oram(to_integer(unsigned(raddr))); status <= x"A9" & "0000000" & busy & metric & std_logic_vector(frames);
  vit : viterbi_decoder_k7_soft generic map (N, 2*N, 35, 3, 48)
    port map (clk => clk, aresetn => rstn, start => start, busy => open, done => vdone, input_soft_g1 => g1, input_soft_g2 => g2, output_bits => obits, debug_path_metric => pm);
end architecture;
