# Writes the changed copies: build/taps (generators only) and build/fix (generators + tail-biting)
import os,sys
src="../ref/pluto_msk/src/"; E=open(src+"conv_encoder_k7.vhd").read(); D=open(src+"viterbi_decoder_k7_soft.vhd").read()
def r(s,a,b,n=1):
    assert s.count(a)==n,(s.count(a),a); return s.replace(a,b)
def save(d,e,v):
    os.makedirs("build/"+d,exist_ok=True); open(f"build/{d}/conv_encoder_k7.vhd","w").write(e); open(f"build/{d}/viterbi_decoder_k7_soft.vhd","w").write(v)
# 1. generators 171/133: bit k-1 of the state is the input delayed by k
e=r(E,"                    g1 := curr_bit XOR enc_sr(3) XOR enc_sr(2) XOR enc_sr(1) XOR enc_sr(0);\n","                    -- enc_sr(k-1) is the input delayed by k:  171 = delays 0,1,2,3,6   133 = delays 0,2,3,5,6\n                    g1 := curr_bit XOR enc_sr(0) XOR enc_sr(1) XOR enc_sr(2) XOR enc_sr(5);\n")
e=r(e,"                    g2 := curr_bit XOR enc_sr(5) XOR enc_sr(3) XOR enc_sr(2) XOR enc_sr(0);\n","                    g2 := curr_bit XOR enc_sr(1) XOR enc_sr(2) XOR enc_sr(4) XOR enc_sr(5);\n")
a=D.index('        CONSTANT G1_POLY'); b=D.index("        RETURN g1 & g2;")
d=D[:a]+'''        VARIABLE s : std_logic_vector(5 DOWNTO 0);   -- s(k-1) is the input delayed by k
        VARIABLE g1, g2 : std_logic;
    BEGIN
        s  := std_logic_vector(to_unsigned(curr_state, 6));
        g1 := input_bit XOR s(0) XOR s(1) XOR s(2) XOR s(5);   -- 171 octal, delays 0,1,2,3,6
        g2 := input_bit XOR s(1) XOR s(2) XOR s(4) XOR s(5);   -- 133 octal, delays 0,2,3,5,6
'''+D[b:]
save("taps",e,d)
# 2. tail-biting: the encoder starts in the state it will end in, i.e. the last six input bits
i=e.index("WHEN IDLE =>"); e=e[:i]+r(e[i:],"                        enc_sr <= (OTHERS => '0');\n","                        enc_sr <= input_buffer(5 DOWNTO 0);   -- tail-biting: start state = end state\n")
d=r(d,"        SOFT_WIDTH       : NATURAL := 3        -- Bits per soft symbol (3, 4, or 8)\n","        SOFT_WIDTH       : NATURAL := 3;       -- Bits per soft symbol (3, 4, or 8)\n        WRAP             : NATURAL := 48       -- Extra symbols run before and after the frame (tail-biting)\n")
d=r(d,"    CONSTANT NUM_SYMBOLS : INTEGER := ENCODED_BITS/2;  -- 1072 symbol pairs\n","    CONSTANT NUM_SYMBOLS : INTEGER := ENCODED_BITS/2;  -- 1072 symbol pairs\n    CONSTANT NUM_STEPS   : INTEGER := NUM_SYMBOLS + 2*WRAP;  -- the frame is a ring: go round once, plus WRAP at each end\n")
d=r(d,"DECISION_DEPTH : INTEGER := NUM_SYMBOLS * NUM_STATES","DECISION_DEPTH : INTEGER := NUM_STEPS * NUM_STATES")
d=r(d,"time_step : INTEGER RANGE 0 TO NUM_SYMBOLS","time_step : INTEGER RANGE 0 TO NUM_STEPS"); d=r(d,"tb_time : INTEGER RANGE -1 TO NUM_SYMBOLS","tb_time : INTEGER RANGE -1 TO NUM_STEPS")
d=r(d,"""                        IF state_idx = 0 THEN
                            metrics_current(state_idx) <= (OTHERS => '0');
                        ELSE
                            metrics_current(state_idx) <= to_unsigned(INF_METRIC, METRIC_WIDTH);
                        END IF;
""","                        metrics_current(state_idx) <= (OTHERS => '0');   -- start state unknown: all equal\n")
d=r(d,"    CONSTANT INF_METRIC : INTEGER := 2**(METRIC_WIDTH-1) - 1;\n","")
d=r(d,"IF time_step < NUM_SYMBOLS THEN","IF time_step < NUM_STEPS THEN")
for g in "12": d=r(d,f"g{g}_soft_sr <= (SOFT_WIDTH-1 DOWNTO 0 => '0') & ",f"g{g}_soft_sr <= g{g}_soft_sr(SOFT_WIDTH-1 DOWNTO 0) &   -- rotate, so the frame repeats")
d=r(d,"tb_time <= NUM_SYMBOLS - 1;","tb_time <= NUM_STEPS - 1;"); d=r(d,"dec_rd_addr <= (NUM_SYMBOLS-1) * NUM_STATES","dec_rd_addr <= (NUM_STEPS-1) * NUM_STATES")
d=r(d,"IF tb_time >= 0 THEN","IF tb_time >= WRAP THEN"); d=r(d,"IF tb_time > 0 THEN","IF tb_time > WRAP THEN")
d=r(d,"                        out_buf(tb_time) <= std_logic(to_unsigned(tb_state MOD 2, 1)(0));\n","""                        IF tb_time < NUM_SYMBOLS THEN
                            out_buf(tb_time) <= std_logic(to_unsigned(tb_state MOD 2, 1)(0));
                        ELSIF tb_time < NUM_SYMBOLS + WRAP THEN   -- second pass over the first WRAP symbols
                            out_buf(tb_time - NUM_SYMBOLS) <= std_logic(to_unsigned(tb_state MOD 2, 1)(0));
                        END IF;
""")
# 3. comments that would no longer be true
e=r(e,"--     G1 = input XOR sr[3] XOR sr[2] XOR sr[1] XOR sr[0]\n--     G2 = input XOR sr[5] XOR sr[3] XOR sr[2] XOR sr[0]\n","--     G1 = input XOR sr[0] XOR sr[1] XOR sr[2] XOR sr[5]\n--     G2 = input XOR sr[1] XOR sr[2] XOR sr[4] XOR sr[5]\n--   A single 1 gives G1 = 1111001, G2 = 1011011.\n")
i=e.index("-- TRELLIS TERMINATION NOTE"); j=e.index("-"*102,e.index("-"*102,i)+102)
e=e[:i]+"""-- TAIL-BITING NOTE
"""+"-"*102+"""
--   The shift register starts with the last six input bits of the frame, so the
--   encoder starts and ends in the same state. No tail bits are needed, the frame
--   size does not change, and the bits at the ends of the frame are as well
--   protected as the rest. Same as opv_codec.hpp in opv-cxx-demod.
--
"""+e[j:]
d=r(d,"Set state 0 metric=0, others=INF         ","Set all metrics to 0                     ")
d=r(d,"Process all states for all symbols       \u2502 64\u00d71072","Process all states for all steps         \u2502 65\u00d71168")
i=d.index("--   Traceback: TB_FETCH/TB_USE alternate"); j=d.index("--   Frame period: 40 ms",i)
d=d[:i]+"""--   Steps: 1072 symbols + WRAP (48) more at each end = 1168
--   Traceback: TB_FETCH/TB_USE alternate for 1168 steps = 2336 cycles
--
--   Total, simulated from start to done: 84,462 cycles
--   At 61.44 MHz: ~1.4 ms per frame
"""+d[j:]
i=d.index("-- UNTERMINATED TRELLIS HANDLING"); j=d.index("-"*102,d.index("-"*102,i)+102)
d=d[:i]+"""-- TAIL-BITING
"""+"-"*102+"""
--   The encoder starts and ends each frame in the same, unknown state, so the
--   frame is a ring. All states start with equal metrics, and the decoder goes
--   round the ring once plus WRAP symbols at each end. By the time it reaches
--   the frame proper, both the metrics and the traceback have settled.
--
--   FIND_BEST picks the state with the lowest metric as the traceback start.
--   The WRAP decisions at each end are discarded.
--
"""+d[j:]
d=r(d,"BEGIN\n\n    -- BRAM write process","BEGIN\n\n    ASSERT WRAP <= NUM_SYMBOLS REPORT \"WRAP must not be longer than the frame\" SEVERITY FAILURE;\n\n    -- BRAM write process")
save("fix",e,d)
