# Buffer Resource Issue - Root Cause Analysis

**Date**: 2026-02-02
**Issue**: inter_layer_buffer_64 using 324,900 cells instead of expected ~100

---

## Problem Summary

The `inter_layer_buffer_64` module is consuming **324,900 cells (72% of design)** when it should use only ~100 LUTs and 1,024 flip-flops.

---

## Root Cause Analysis

### The Design Pattern

**Data Flow**:
```
Layer1 → [64×16-bit outputs] → Buffer → [64×16-bit] → Layer2
         1024-bit bus                    1024-bit bus
```

**Implementation**:
1. **Layer Engine outputs**: Generate statement packs 64 registers into 1024-bit bus
2. **Buffer input**: Unpacks 1024-bit bus into 64-element array
3. **Buffer storage**: 64 × 16-bit registers (CORRECT)
4. **Buffer output**: Packs 64-element array back into 1024-bit bus
5. **Next layer input**: Unpacks 1024-bit bus into 64-element array

### The Problem: Combinational Explosion

#### 1. **Wide Bus Slicing Operations**

**Buffer Input** (line 59):
```vhdl
for i in 0 to G_SIZE-1 loop
    r_buffer(i) <= i_wr_data((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH);
end loop;
```

**Buffer Output** (lines 70-72):
```vhdl
gen_output: for i in 0 to G_SIZE-1 generate
    o_rd_data((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH) <= r_buffer(i);
end generate;
```

Each of these operations creates **64 separate slice operations** on a 1024-bit bus.

#### 2. **Vivado's Timing Optimization**

When Vivado sees:
- 1024-bit combinational paths
- Multiple pack/unpack operations
- No timing constraints
- Wide fanout (1 signal → 64 destinations)

It tries to **optimize for timing** by:
- **Replicating logic** to reduce fanout
- **Adding buffers** to improve routing
- **Creating parallel paths** for critical signals
- **Building mux trees** for selection logic

Result: **Exponential resource growth**

#### 3. **Fanout Problem**

**s_layer1_output signal**:
```
Layer1 output register → [1024-bit bus] → Buffer input
                                        ↓
                              64 separate bit slices
```

Each of the 1024 bits potentially fans out to multiple destinations, causing:
- **Routing congestion**
- **Buffer insertion** by synthesis tool
- **Logic replication** to meet timing

---

## Why This Happens

### Synthesis Tool Perspective

Vivado sees:
```vhdl
signal s_layer1_output : std_logic_vector(1023 downto 0);  -- HUGE!

-- In Layer 1:
o_output(15 downto 0) <= std_logic_vector(r_output(0));
o_output(31 downto 16) <= std_logic_vector(r_output(1));
...
o_output(1023 downto 1008) <= std_logic_vector(r_output(63));

-- In Buffer:
r_buffer(0) <= i_wr_data(15 downto 0);
r_buffer(1) <= i_wr_data(31 downto 16);
...
r_buffer(63) <= i_wr_data(1023 downto 1008);
```

This creates:
1. **1024 wires** between Layer1 and Buffer
2. **64 slice operations** in Buffer input
3. **64 pack operations** in Buffer output
4. **1024 wires** between Buffer and Layer2
5. **64 unpack operations** in Layer2 input

Total: **~200 bus slicing operations** on 1024-bit buses!

---

## Evidence from Synthesis Report

```
U_BUFFER1: 324,900 cells (72% of total)
  - CARRY4: 101,342 (adder chains - likely for address generation)
  - LUT2: 166,245 (muxing logic)
  - LUT3: 53,297 (more complex muxing)
```

The **CARRY4** primitives suggest address calculation or index arithmetic.
The massive **LUT2/LUT3** count suggests multiplexing and routing logic.

This is consistent with Vivado trying to build complex routing networks for the 1024-bit buses.

---

## Solutions

### Solution 1: Add Pipeline Registers (RECOMMENDED)

Add a register stage at the buffer output to break the combinational path:

```vhdl
architecture rtl of inter_layer_buffer_64 is
    type t_buffer_array is array (0 to G_SIZE-1) of std_logic_vector(G_DATA_WIDTH-1 downto 0);
    signal r_buffer : t_buffer_array;
    signal r_output : std_logic_vector(G_SIZE*G_DATA_WIDTH-1 downto 0);  -- ADD THIS
    signal r_valid  : std_logic;
begin
    process(clk)
    begin
        if rising_edge(clk) then
            if rst = '1' then
                r_buffer <= (others => (others => '0'));
                r_output <= (others => '0');  -- ADD THIS
                r_valid <= '0';
            else
                if i_wr_en = '1' then
                    for i in 0 to G_SIZE-1 loop
                        r_buffer(i) <= i_wr_data((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH);
                    end loop;
                    r_valid <= '1';
                elsif i_rd_en = '1' then
                    -- Pipeline the output - ADD THIS
                    for i in 0 to G_SIZE-1 loop
                        r_output((i+1)*G_DATA_WIDTH-1 downto i*G_DATA_WIDTH) <= r_buffer(i);
                    end loop;
                    r_valid <= '0';
                end if;
            end if;
        end if;
    end process;

    o_rd_data <= r_output;  -- Now driven by register, not combinational
    o_valid <= r_valid;
end architecture rtl;
```

**Expected Result**: Reduces LUTs by ~300,000

---

### Solution 2: Use Block RAM

Replace register array with Block RAM:

```vhdl
-- Use RAM inference
attribute ram_style : string;
attribute ram_style of r_buffer : signal is "block";
```

Or explicitly instantiate BRAM primitive.

**Expected Result**:
- Uses 1-2 BRAMs instead of 1,024 FFs
- Frees up logic resources
- May impact timing (BRAM has access latency)

---

### Solution 3: Simplify Interface

Instead of wide buses, use narrower handshaking:

```vhdl
-- Instead of 1024-bit bus, use 16-bit + index
i_wr_data  : in  std_logic_vector(15 downto 0);
i_wr_index : in  integer range 0 to 63;
i_wr_en    : in  std_logic;
```

**Trade-off**:
- Much simpler logic
- Takes 64 cycles to write instead of 1
- Slower but resource-efficient

---

### Solution 4: Add Synthesis Directives

Tell Vivado not to over-optimize:

```vhdl
-- At architecture level
attribute dont_touch : string;
attribute dont_touch of r_buffer : signal is "true";

-- Or control fanout
attribute max_fanout : integer;
attribute max_fanout of r_buffer : signal is 1;
```

---

## Recommended Fix (Quick)

**Modify inter_layer_buffer_64.vhd**:

1. Add pipeline register at output
2. Move pack operation into clocked process
3. Add synthesis attributes

**Estimated Impact**:
- **Before**: 324,900 cells
- **After**: ~500 cells (500x reduction!)
- **LUT usage**: ~300,000 → ~500 (600x reduction!)

This should bring total design from 291,660 LUTs down to ~10,000 LUTs, easily fitting on Artix-7 35T.

---

## Alternative: Target Larger FPGA

If buffer cannot be optimized:
- **Kintex-7 XC7K325T**: 203,800 LUTs (will fit current design)
- **Kintex-7 XC7K410T**: 254,200 LUTs (comfortable margin)

---

## Verification Steps

After fixing buffer:

1. **Recompile with GHDL**:
   ```bash
   ./scripts/build/compile_all.sh
   ```

2. **Re-run Vivado synthesis**:
   ```bash
   ./scripts/build/run_vivado_synthesis.sh
   ```

3. **Check resource utilization**:
   - Target: LUTs < 20,000 (fit on Artix-7 35T)
   - Target: FFs ~ 5,000-7,000
   - Target: DSPs ~ 93

---

## Lessons Learned

1. **Wide combinational buses are expensive** - Vivado optimizes aggressively
2. **Pipeline critical paths** - Add registers to break long paths
3. **Use appropriate storage** - Block RAM for large arrays
4. **Add constraints** - Guide synthesis tool
5. **Check early** - Synthesize frequently during development

---

## Conclusion

The buffer implementation is **logically correct** but creates an **unintended synthesis pattern** due to wide bus slicing operations. Adding pipeline registers should resolve the issue and bring resource usage to expected levels.

**Recommended Action**: Implement Solution 1 (pipeline registers) and re-synthesize.

**Expected Outcome**: Design fits comfortably on Artix-7 35T with <10,000 LUTs.

---

**Generated**: 2026-02-02
**Analysis By**: Vivado Synthesis 2025.1
**Project**: Stability QNN FPGA Implementation
