`timescale 1ns/1ps
module tb_numeric;
 reg signed [47:0] value;
 reg [4:0] shift;
 wire signed [15:0] result;
 round_sat16 dut(value,shift,result);
 reg [47:0] values[0:4095];
 reg [31:0] shifts[0:4095];
 reg [15:0] expected[0:4095];
 integer i;
 initial begin
   $readmemh("build/numeric_value.hex",values);
   $readmemh("build/numeric_shift.hex",shifts);
   $readmemh("build/numeric_expected.hex",expected);
   for(i=0;i<4096;i=i+1) begin
     value=values[i]; shift=shifts[i][4:0]; #1;
     if(result!==expected[i]) $fatal(1,"round/saturate mismatch case=%0d value=%d shift=%0d actual=%d expected=%h",i,value,shift,result,expected[i]);
   end
   $display("PASS numeric=4096 all_shifts=0..31"); $finish;
 end
endmodule
