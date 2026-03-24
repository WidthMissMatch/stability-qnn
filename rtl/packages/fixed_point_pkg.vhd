--------------------------------------------------------------------------------
-- Package Name: fixed_point_pkg
-- Description:  Fixed-point utilities for Q4.11 format
--               - 16-bit total width
--               - 4 integer bits (including sign)
--               - 11 fractional bits
--               - Range: -8.0 to +7.999511719
--               - Resolution: 2^-11 = 0.000488281
--
-- Revision History:
--   v1.0 - Initial creation for QNN implementations
--------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;

package fixed_point_pkg is

    -- Q4.11 format constants
    constant C_DATA_WIDTH    : positive := 16;
    constant C_FRAC_BITS     : positive := 11;
    constant C_INT_BITS      : positive := 4;
    constant C_ACCUM_WIDTH   : positive := 64;  -- Q16.47 for accumulator
    constant C_ACCUM_FRAC    : positive := 47;

    -- Fixed-point type definition
    subtype t_fixed_point is signed(C_DATA_WIDTH-1 downto 0);
    subtype t_accumulator is signed(C_ACCUM_WIDTH-1 downto 0);

    -- Array types for vectors and matrices
    type t_fixed_array is array (natural range <>) of t_fixed_point;
    type t_accum_array is array (natural range <>) of t_accumulator;

    -- Conversion functions
    function real_to_fixed(r : real) return t_fixed_point;
    function fixed_to_real(f : t_fixed_point) return real;
    function slv_to_fixed(slv : std_logic_vector) return t_fixed_point;
    function fixed_to_slv(f : t_fixed_point) return std_logic_vector;

    -- Saturation functions
    function saturate_accum_to_fixed(a : t_accumulator) return t_fixed_point;
    function saturate_signed(s : signed; width : positive) return signed;

    -- ReLU activation
    function relu(x : t_fixed_point) return t_fixed_point;
    function relu_accum(x : t_accumulator) return t_accumulator;

    -- Sigmoid approximation (piecewise linear)
    function sigmoid_approx(x : t_fixed_point) return t_fixed_point;

    -- Utility functions
    function max_fixed(a, b : t_fixed_point) return t_fixed_point;
    function min_fixed(a, b : t_fixed_point) return t_fixed_point;
    function abs_fixed(a : t_fixed_point) return t_fixed_point;

end package fixed_point_pkg;

package body fixed_point_pkg is

    --------------------------------------------------------------------------------
    -- Convert real to Q4.11 fixed-point
    --------------------------------------------------------------------------------
    function real_to_fixed(r : real) return t_fixed_point is
        variable v_scaled : real;
        variable v_int    : integer;
        variable v_result : t_fixed_point;
    begin
        -- Scale by 2^11
        v_scaled := r * real(2**C_FRAC_BITS);

        -- Round to nearest integer
        if v_scaled >= 0.0 then
            v_int := integer(floor(v_scaled + 0.5));
        else
            v_int := integer(ceil(v_scaled - 0.5));
        end if;

        -- Saturate to 16-bit range
        if v_int > 32767 then
            v_int := 32767;
        elsif v_int < -32768 then
            v_int := -32768;
        end if;

        v_result := to_signed(v_int, C_DATA_WIDTH);
        return v_result;
    end function;

    --------------------------------------------------------------------------------
    -- Convert Q4.11 fixed-point to real
    --------------------------------------------------------------------------------
    function fixed_to_real(f : t_fixed_point) return real is
        variable v_int  : integer;
        variable v_real : real;
    begin
        v_int := to_integer(f);
        v_real := real(v_int) / real(2**C_FRAC_BITS);
        return v_real;
    end function;

    --------------------------------------------------------------------------------
    -- Convert std_logic_vector to fixed-point
    --------------------------------------------------------------------------------
    function slv_to_fixed(slv : std_logic_vector) return t_fixed_point is
    begin
        return signed(slv);
    end function;

    --------------------------------------------------------------------------------
    -- Convert fixed-point to std_logic_vector
    --------------------------------------------------------------------------------
    function fixed_to_slv(f : t_fixed_point) return std_logic_vector is
    begin
        return std_logic_vector(f);
    end function;

    --------------------------------------------------------------------------------
    -- Saturate 64-bit accumulator to 16-bit Q4.11
    -- Accumulator is Q16.47, output is Q4.11
    --------------------------------------------------------------------------------
    function saturate_accum_to_fixed(a : t_accumulator) return t_fixed_point is
        variable v_shifted : signed(63 downto 0);
        variable v_result  : t_fixed_point;
        constant C_SHIFT   : integer := C_ACCUM_FRAC - C_FRAC_BITS;  -- 47-11=36
    begin
        -- Shift right to align decimal points (divide by 2^36)
        v_shifted := shift_right(a, C_SHIFT);

        -- Saturate to 16-bit range
        if v_shifted > 32767 then
            v_result := to_signed(32767, C_DATA_WIDTH);
        elsif v_shifted < -32768 then
            v_result := to_signed(-32768, C_DATA_WIDTH);
        else
            v_result := resize(v_shifted, C_DATA_WIDTH);
        end if;

        return v_result;
    end function;

    --------------------------------------------------------------------------------
    -- Generic saturation function
    --------------------------------------------------------------------------------
    function saturate_signed(s : signed; width : positive) return signed is
        variable v_result : signed(width-1 downto 0);
        variable v_max    : signed(width-1 downto 0);
        variable v_min    : signed(width-1 downto 0);
    begin
        v_max := to_signed(2**(width-1) - 1, width);
        v_min := to_signed(-2**(width-1), width);

        if s > resize(v_max, s'length) then
            v_result := v_max;
        elsif s < resize(v_min, s'length) then
            v_result := v_min;
        else
            v_result := resize(s, width);
        end if;

        return v_result;
    end function;

    --------------------------------------------------------------------------------
    -- ReLU activation: max(0, x)
    --------------------------------------------------------------------------------
    function relu(x : t_fixed_point) return t_fixed_point is
    begin
        if x < 0 then
            return to_signed(0, C_DATA_WIDTH);
        else
            return x;
        end if;
    end function;

    --------------------------------------------------------------------------------
    -- ReLU for accumulator
    --------------------------------------------------------------------------------
    function relu_accum(x : t_accumulator) return t_accumulator is
    begin
        if x < 0 then
            return to_signed(0, C_ACCUM_WIDTH);
        else
            return x;
        end if;
    end function;

    --------------------------------------------------------------------------------
    -- Sigmoid approximation using piecewise linear function
    -- Output range: 0 to 1 (in Q4.11 format)
    -- Approximation:
    --   x < -4: 0
    --   -4 <= x < -2: 0.125 + 0.0625*x
    --   -2 <= x < 2: 0.5 + 0.125*x
    --   2 <= x < 4: 0.875 + 0.0625*x
    --   x >= 4: 1
    --------------------------------------------------------------------------------
    function sigmoid_approx(x : t_fixed_point) return t_fixed_point is
        variable v_result : t_fixed_point;
        constant C_NEG4   : t_fixed_point := real_to_fixed(-4.0);
        constant C_NEG2   : t_fixed_point := real_to_fixed(-2.0);
        constant C_POS2   : t_fixed_point := real_to_fixed(2.0);
        constant C_POS4   : t_fixed_point := real_to_fixed(4.0);
        constant C_ZERO   : t_fixed_point := real_to_fixed(0.0);
        constant C_ONE    : t_fixed_point := real_to_fixed(1.0);
        constant C_HALF   : t_fixed_point := real_to_fixed(0.5);
        variable v_temp   : signed(63 downto 0);  -- Fixed: 64 bits for multiplication result
    begin
        if x < C_NEG4 then
            v_result := C_ZERO;
        elsif x < C_NEG2 then
            -- 0.125 + 0.0625*x
            v_temp := resize(x, 32) * to_signed(128, 32);  -- 0.0625 in Q4.11 = 128
            v_result := saturate_signed(
                real_to_fixed(0.125) + resize(shift_right(v_temp, C_FRAC_BITS), 16),
                C_DATA_WIDTH
            );
        elsif x < C_POS2 then
            -- 0.5 + 0.125*x
            v_temp := resize(x, 32) * to_signed(256, 32);  -- 0.125 in Q4.11 = 256
            v_result := saturate_signed(
                C_HALF + resize(shift_right(v_temp, C_FRAC_BITS), 16),
                C_DATA_WIDTH
            );
        elsif x < C_POS4 then
            -- 0.875 + 0.0625*x
            v_temp := resize(x, 32) * to_signed(128, 32);  -- 0.0625 in Q4.11 = 128
            v_result := saturate_signed(
                real_to_fixed(0.875) + resize(shift_right(v_temp, C_FRAC_BITS), 16),
                C_DATA_WIDTH
            );
        else
            v_result := C_ONE;
        end if;

        return v_result;
    end function;

    --------------------------------------------------------------------------------
    -- Max function
    --------------------------------------------------------------------------------
    function max_fixed(a, b : t_fixed_point) return t_fixed_point is
    begin
        if a > b then
            return a;
        else
            return b;
        end if;
    end function;

    --------------------------------------------------------------------------------
    -- Min function
    --------------------------------------------------------------------------------
    function min_fixed(a, b : t_fixed_point) return t_fixed_point is
    begin
        if a < b then
            return a;
        else
            return b;
        end if;
    end function;

    --------------------------------------------------------------------------------
    -- Absolute value
    --------------------------------------------------------------------------------
    function abs_fixed(a : t_fixed_point) return t_fixed_point is
    begin
        if a < 0 then
            return -a;
        else
            return a;
        end if;
    end function;

end package body fixed_point_pkg;
