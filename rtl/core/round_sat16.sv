// Round to nearest, ties away from zero. Saturate after rounding.
module round_sat16 (
 input wire signed [47:0] value,
 input wire [4:0] shift,
 output reg signed [15:0] result
);
 reg [48:0] magnitude, rounded;
 reg signed [49:0] signed_result;
 always @* begin
   magnitude = value[47] ? -$signed({value[47],value}) : {1'b0,value};
   rounded = magnitude;
   if (shift != 0) rounded = (magnitude + (49'd1 << (shift-1))) >> shift;
   signed_result = value[47] ? -$signed({1'b0,rounded}) : $signed({1'b0,rounded});
   if (signed_result > 32767) result = 16'sh7fff;
   else if (signed_result < -32768) result = 16'sh8000;
   else result = signed_result[15:0];
 end
endmodule
