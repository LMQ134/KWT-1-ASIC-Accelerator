// Synchronous read -> registered multiply -> 48-bit accumulate.
// CACHE_X reuses a row; DOUBLE_BUFFER prefetches the next row concurrently.
module ffn_core #(parameter CACHE_X=1, parameter DOUBLE_BUFFER=1) (
 input wire clk, rst_n, start, input wire [4:0] shift,
 output wire busy, output reg done, output reg [31:0] cycles,
 input wire h_en,h_we, input wire [2:0] h_region,
 input wire [14:0] h_index, input wire [31:0] h_wdata,
 output reg [31:0] h_rdata,
 output reg [31:0] x_reads,w_reads,cache_reads,cache_writes
);
 localparam IDLE=0, WAIT_ROW=1, BFETCH=2, BLOAD=3, FEED=4, DRAIN0=5, DRAIN1=6, STORE=7;
 reg [2:0] state;
 reg [6:0] row;
 reg [5:0] group_col,k;
 reg [4:0] shift_q;
 reg active_buf;
 wire launch=(state==IDLE && start);
 assign busy=(state!=IDLE);
 wire [12:0] direct_x_index={row,6'b0}+k;
 wire [11:0] w_index={k,6'b0}+group_col;
 wire [12:0] y_index={row,6'b0}+group_col;
 wire [15:0] xr[0:1],xh[0:1];
 wire [15:0] wh[0:3],wr[0:3],blh[0:3],bhh[0:3],blr[0:3],bhr[0:3];
 wire [15:0] yh[0:7];
 wire signed [47:0] acc[0:3];
 wire signed [15:0] outval[0:3];
 wire [15:0] cache_data[0:1];
 reg fill_active,fill_valid,fill_buf;
 reg [6:0] fill_row;
 reg [5:0] fill_k,fill_k_q;
 reg [1:0] row_ready;
 wire consume_row=CACHE_X && state==WAIT_ROW && row_ready[active_buf];
 wire fill_start=CACHE_X && (launch ||
   (DOUBLE_BUFFER && consume_row && row<98) ||
   (!DOUBLE_BUFFER && state==STORE && group_col==63 && row<98));
 wire [6:0] next_fill_row=launch ? 7'd0 : row+7'd1;
 wire next_fill_buf=launch ? 1'b0 : (DOUBLE_BUFFER ? !active_buf : 1'b0);
 wire [12:0] source_x_index=CACHE_X ? ({fill_row,6'b0}+fill_k) : direct_x_index;
 wire source_read=CACHE_X ? fill_active : state==FEED;
 wire [15:0] source_data=source_x_index[12] ? xr[1] : xr[0];
 wire signed [15:0] mac_x=CACHE_X ? cache_data[active_buf] : source_data;

 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin
     fill_active<=0; fill_valid<=0; fill_buf<=0; fill_row<=0;
     fill_k<=0; fill_k_q<=0; row_ready<=0;
   end else begin
     fill_valid<=fill_active;
     if(fill_active) begin
       fill_k_q<=fill_k;
       if(fill_k==63) fill_active<=0;
       else fill_k<=fill_k+1;
     end
     if(consume_row) row_ready[active_buf]<=0;
     if(fill_valid && fill_k_q==63) row_ready[fill_buf]<=1;
     if(fill_start) begin
       fill_active<=1; fill_k<=0; fill_row<=next_fill_row; fill_buf<=next_fill_buf;
       if(launch) row_ready<=0;
     end
   end
 end
 reg rd_valid,product_valid;
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin rd_valid<=0; product_valid<=0; end
   else begin rd_valid<=state==FEED; product_valid<=rd_valid; end
 end
 reg [2:0] region_q,bank_q;
 always @(posedge clk) if(h_en) begin
   region_q<=h_region;
   case(h_region)
     1: bank_q<={2'b0,h_index[12]};
     4: bank_q<={h_index[1:0],h_index[14]};
     default: bank_q<={1'b0,h_index[1:0]};
   endcase
 end
 always @* begin
   h_rdata=0;
   case(region_q)
     1: h_rdata={16'b0,xh[bank_q[0]]};
     2: h_rdata={16'b0,wh[bank_q[1:0]]};
     3: h_rdata={bhh[bank_q[1:0]],blh[bank_q[1:0]]};
     4: h_rdata={16'b0,yh[bank_q]};
     default: h_rdata=0;
   endcase
 end
 genvar b,l,p;
 generate
 for(b=0;b<2;b=b+1) begin: xbank
   sram16_dp xm(clk,h_en && h_region==1 && h_index[12]==b,h_we,h_index[11:0],h_wdata[15:0],xh[b],
     source_read && source_x_index[12]==b,1'b0,source_x_index[11:0],16'b0,xr[b]);
 end
 for(b=0;b<2;b=b+1) begin: rowcache
   if(CACHE_X && (DOUBLE_BUFFER || b==0)) begin: present
     wire [15:0] unused_read;
     sram16_dp #(.DEPTH(128)) cm(clk,
       fill_valid && fill_buf==b,1'b1,{1'b0,fill_k_q},source_data,unused_read,
       state==FEED && active_buf==b,1'b0,{1'b0,k},16'b0,cache_data[b]);
   end else begin: absent
     assign cache_data[b]=16'b0;
   end
 end
 for(l=0;l<4;l=l+1) begin: lane
   reg signed [31:0] product;
   reg signed [47:0] accumulator;
   assign acc[l]=accumulator;
   always @(posedge clk or negedge rst_n) begin
     if(!rst_n) begin product<=0; accumulator<=0; end
     else begin
       if(rd_valid) product<=mac_x*$signed(wr[l]);
       if(state==BLOAD) accumulator<={{16{bhr[l][15]}},bhr[l],blr[l]};
       else if(product_valid) accumulator<=accumulator+{{16{product[31]}},product};
     end
   end
   sram16_dp wm(clk,h_en && h_region==2 && h_index[1:0]==l,h_we,h_index[13:2],h_wdata[15:0],wh[l],
     state==FEED,1'b0,w_index,16'b0,wr[l]);
   sram16_dp #(.DEPTH(128)) blo(clk,h_en && h_region==3 && h_index[1:0]==l,h_we,{1'b0,h_index[7:2]},h_wdata[15:0],blh[l],
     state==BFETCH,1'b0,{1'b0,group_col},16'b0,blr[l]);
   sram16_dp #(.DEPTH(128)) bhi(clk,h_en && h_region==3 && h_index[1:0]==l,h_we,{1'b0,h_index[7:2]},h_wdata[31:16],bhh[l],
     state==BFETCH,1'b0,{1'b0,group_col},16'b0,bhr[l]);
   round_sat16 quant(acc[l],shift_q,outval[l]);
   for(p=0;p<2;p=p+1) begin: ybank
     wire [15:0] unused_read;
     sram16_dp ym(clk,h_en && h_region==4 && h_index[1:0]==l && h_index[14]==p,1'b0,h_index[13:2],16'b0,yh[l*2+p],
       state==STORE && y_index[12]==p,1'b1,y_index[11:0],outval[l],unused_read);
   end
 end
 endgenerate
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin
     state<=IDLE; row<=0; group_col<=0; k<=0; active_buf<=0;
     done<=0; cycles<=0; shift_q<=0;
     x_reads<=0; w_reads<=0; cache_reads<=0; cache_writes<=0;
   end else begin
     done<=0;
     if(busy) cycles<=cycles+1;
     if(source_read) x_reads<=x_reads+1;
     if(state==FEED) begin
       w_reads<=w_reads+4;
       if(CACHE_X) cache_reads<=cache_reads+1;
     end
     if(CACHE_X && fill_valid) cache_writes<=cache_writes+1;
     case(state)
       IDLE: if(start) begin
         row<=0; group_col<=0; k<=0; active_buf<=0; shift_q<=shift;
         cycles<=0; x_reads<=0; w_reads<=0; cache_reads<=0; cache_writes<=0;
         state<=CACHE_X ? WAIT_ROW : BFETCH;
       end
       WAIT_ROW: if(row_ready[active_buf]) state<=BFETCH;
       BFETCH: state<=BLOAD;
       BLOAD: begin k<=0; state<=FEED; end
       FEED: if(k==63) state<=DRAIN0; else k<=k+1;
       DRAIN0: state<=DRAIN1;
       DRAIN1: state<=STORE;
       STORE: begin
         if(group_col==63) begin
           group_col<=0;
           if(row==98) begin state<=IDLE; done<=1; end
           else begin
             row<=row+1;
             if(CACHE_X) begin
               active_buf<=DOUBLE_BUFFER ? !active_buf : 1'b0;
               state<=WAIT_ROW;
             end else state<=BFETCH;
           end
         end else begin group_col<=group_col+1; state<=BFETCH; end
       end
       default: state<=IDLE;
     endcase
   end
 end
endmodule
