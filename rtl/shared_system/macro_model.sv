// Test-only functional model; formal server runs use licensed RAMSP models.
module RAMSP4096X16(output reg [15:0] Q,input wire CLK,CEN,GWEN,
 input wire [15:0] WEN,input wire [11:0] A,input wire [15:0] D,
 input wire [2:0] EMA,input wire [1:0] EMAW,input wire RET1N);
 reg [15:0] memory[0:4095];
 integer k;
 always @(posedge CLK)if(!CEN)begin
  if(GWEN)Q<=memory[A];
  else for(k=0;k<16;k=k+1)if(!WEN[k])memory[A][k]<=D[k];
 end
endmodule

module RAMSP128X16(output reg [15:0] Q,input wire CLK,CEN,GWEN,
 input wire [15:0] WEN,input wire [6:0] A,input wire [15:0] D,
 input wire [2:0] EMA,input wire [1:0] EMAW,input wire RET1N);
 reg [15:0] memory[0:127];
 integer k;
 always @(posedge CLK)if(!CEN)begin
  if(GWEN)Q<=memory[A];
  else for(k=0;k<16;k=k+1)if(!WEN[k])memory[A][k]<=D[k];
 end
endmodule

module RAMSP1024X16(output reg [15:0] Q,input wire CLK,CEN,GWEN,
 input wire [15:0] WEN,input wire [9:0] A,input wire [15:0] D,
 input wire [2:0] EMA,input wire [1:0] EMAW,input wire RET1N);
 reg [15:0] memory[0:1023];
 integer k;
 always @(posedge CLK)if(!CEN)begin
  if(GWEN)Q<=memory[A];
  else for(k=0;k<16;k=k+1)if(!WEN[k])memory[A][k]<=D[k];
 end
endmodule
