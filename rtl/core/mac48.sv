module mac48 (
 input wire clk, rst_n, clear, enable,
 input wire signed [15:0] x, w,
 input wire signed [31:0] bias,
 output reg signed [47:0] acc
);
 wire signed [31:0] product = x * w;
 always @(posedge clk or negedge rst_n)
   if (!rst_n) acc <= 0;
   else if (clear) acc <= {{16{bias[31]}},bias};
   else if (enable) acc <= acc + {{16{product[31]}},product};
endmodule
