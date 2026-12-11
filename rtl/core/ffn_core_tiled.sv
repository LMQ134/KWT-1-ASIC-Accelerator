// Parameterized output-column lanes, interleaved across up to four input rows.
// Each weight SRAM read feeds four rows; each lane retains four accumulators.
// PAIR=1: host reads of region 4 return two consecutive int16 results per word.
// The pair spans two adjacent lanes at one shared address, so it costs no extra
// cycle: both lane macros are enabled together and both outputs are already live.
module ffn_core_tiled #(parameter DOUBLE_BUFFER=1, parameter LANES=4, parameter PAIR=0, parameter WDBUF=0, parameter WSTREAM=0, parameter MEM_ARB=0, parameter INPUT_PIPE=0, parameter ACC_PIPE=0) (
 input wire clk,rst_n,start, input wire [4:0] shift,
 output wire busy, output reg done, output reg [31:0] cycles,
 input wire h_en,h_we, input wire [2:0] h_region,
 input wire [14:0] h_index, input wire [31:0] h_wdata,
 output reg [31:0] h_rdata,
 output reg [31:0] x_reads,w_reads,cache_reads,cache_writes,
 output reg [9:0] rows_done,
 // W double buffer: wbuf is the bank this task reads, hwbuf the bank the host
 // writes. Hardware keeps them different while busy, so a prefetch of the next
 // task's weights never disturbs the running task.
 input wire wbuf, input wire hwbuf,
 // WSTREAM=1: group_col is the outer loop, so one column slice needs only 64 of
 // the 512 weight vectors. wslice_ready reports how many slices the host has
 // already committed; the cold weight load then overlaps compute instead of
 // preceding it. Requires WDBUF=0 (a single weight bank).
 input wire [5:0] wslice_ready,
 output wire h_ready
);
 localparam LG=$clog2(LANES), GROUPS=256/LANES, YBANKS=(LANES>=8)?1:(8/LANES);
// One Y bank holds 99*GROUPS entries at most; round up to the next macro depth.
localparam YDEPTH=(GROUPS<=4)?512:((GROUPS<=8)?1024:((GROUPS<=16)?2048:4096));
localparam YSELW=$clog2(LANES*YBANKS);
localparam WPW=$clog2(16384/LANES);
 localparam IDLE=0,WAIT_ROW=1,BFETCH=2,BLOAD=3,FEED=4,DRAIN0=5,DRAIN1=6,STORE=7,DRAIN2=8;
 reg [3:0] state;
 reg [2:0] tile_rows;
 reg [6:0] row;
 reg [5:0] group_col,k;
 reg [1:0] feed_row,store_row,rd_row,product_row;
 reg [4:0] shift_q;
 reg active_buf,rd_valid,operand_valid,product_valid;
 reg [1:0] operand_row;
 reg signed [15:0] operand_x;
 assign busy=state!=IDLE;
 wire launch=state==IDLE && start;
 wire [11:0] w_index=k*GROUPS+group_col;
 // Low WPW bits are the per-lane element index, bit WPW is the W bank.
 wire [11:0] w_rd_addr=(w_index & ((1<<WPW)-1)) | ({11'b0,wbuf} << WPW);
 wire [11:0] host_waddr=h_index >> LG;
 wire [11:0] w_wr_addr=(host_waddr & ((1<<WPW)-1)) | ({11'b0,hwbuf} << WPW);
 localparam ROWS=99;
 wire [6:0] write_row=row+store_row;
 // WSTREAM completes one output column slice before starting the next, so Y is
 // stored slice-major and the committed prefix stays address contiguous.
 wire [12:0] y_index=WSTREAM ? (group_col*ROWS+write_row) : (write_row*GROUPS+group_col);
 wire [6:0] host_baddr=h_index >> LG;
 wire [$clog2(YDEPTH)-1:0] host_yaddr=h_index >> LG;
 wire [YSELW-1:0] host_yselect=(h_index & (LANES-1))*YBANKS+(h_index >> (LG+12));
 wire weight_read=state==FEED && feed_row==0;
 wire w_conflict=weight_read && ((LANES==32 && !WDBUF) ? host_waddr[1:0]==w_rd_addr[1:0] : 1'b1);
 assign h_ready=!MEM_ARB || !((h_region==2 && w_conflict) || (h_region==4 && state==STORE));
 wire [15:0] xr[0:1],xh[0:1],wh[0:LANES-1],wr[0:LANES-1],blh[0:LANES-1],bhh[0:LANES-1],blr[0:LANES-1],bhr[0:LANES-1],yh[0:LANES*YBANKS-1];
 wire [15:0] cache_data[0:3];
 // WSTREAM: every column slice needs the whole 99x64 activation, so the 1 KB
 // row cache cannot avoid the re-reads and its fill engine competes with the
 // compute loop for the sole X read port.  Read the X banks directly instead -
 // the FEED loop already issues exactly one X read per cycle, so the fill engine
 // and its per-slice re-priming bubbles disappear at zero area cost.
 reg rd_xbank;
 wire [12:0] xfeed_index=({6'b0,row}+{{11{1'b0}},feed_row})*13'd64+{{7{1'b0}},k};
 wire signed [15:0] mac_x=WSTREAM ? (rd_xbank ? $signed(xr[1]) : $signed(xr[0]))
                                 : $signed(cache_data[{active_buf,rd_row[1]}]);
 wire signed [15:0] outval[0:LANES-1];
 reg fill_active,fill_valid,fill_buf;
 reg [6:0] fill_row;
 reg [7:0] fill_k,fill_k_q,fill_last;
 reg [1:0] row_ready;
 // The row cache may only advance when the column slice is also allowed to
 // start; otherwise a blocked slice would retire the buffer and deadlock.
 wire wait_ok=(WSTREAM ? (group_col<wslice_ready) : row_ready[active_buf]);
 wire consume_row=state==WAIT_ROW && wait_ok;
 // WSTREAM walks the whole row range once per column slice, so the row cache is
 // re-primed from row 0 at every slice boundary.
 // WSTREAM never touches the row cache: X is read straight from the X banks.
 wire fill_start=!WSTREAM && (launch || (DOUBLE_BUFFER && consume_row && row<96) ||
   (!DOUBLE_BUFFER && state==STORE && store_row==tile_rows-1 && group_col==GROUPS-1 && row<96));
 wire [6:0] next_fill_row=launch ? 7'd0 : row+7'd4;
 wire next_fill_buf=launch ? 1'b0 : (DOUBLE_BUFFER ? !active_buf : 1'b0);
 wire [12:0] source_x_index={fill_row,6'b0}+fill_k;
 // A tile is 4-row aligned, so its 256 words never straddle a 4096-word bank.
 wire [15:0] source_data=fill_row[6] ? xr[1] : xr[0];
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin
     fill_active<=0; fill_valid<=0; fill_buf<=0; fill_row<=0;
     fill_k<=0; fill_k_q<=0; fill_last<=0; row_ready<=0;
   end else begin
     fill_valid<=fill_active;
     if(fill_active) begin
       fill_k_q<=fill_k;
       if(fill_k==fill_last) fill_active<=0;
       else fill_k<=fill_k+1;
     end
     if(consume_row) row_ready[active_buf]<=0;
     if(fill_valid && fill_k_q==fill_last) row_ready[fill_buf]<=1;
     if(fill_start) begin
       fill_active<=1; fill_k<=0; fill_row<=next_fill_row; fill_buf<=next_fill_buf;
       fill_last<=next_fill_row==96 ? 8'd191 : 8'd255;
       if(launch) row_ready<=0;
     end
   end
 end
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin rd_valid<=0; operand_valid<=0; product_valid<=0; rd_row<=0; operand_row<=0; product_row<=0; rd_xbank<=0; operand_x<=0; end
   else begin
     rd_valid<=state==FEED; operand_valid<=rd_valid;
     product_valid<=INPUT_PIPE ? operand_valid : rd_valid;
     if(state==FEED) begin rd_row<=feed_row; rd_xbank<=xfeed_index[12]; end
     if(rd_valid) begin operand_row<=rd_row; operand_x<=mac_x; end
     if(INPUT_PIPE ? operand_valid : rd_valid) product_row<=INPUT_PIPE ? operand_row : rd_row;
   end
 end
 reg [2:0] region_q;
 reg [YSELW-1:0] bank_q;
 reg pair_q;
 always @(posedge clk) if(h_en) begin
   region_q<=h_region;
   pair_q<=PAIR && h_region==4;
   case(h_region)
     1: bank_q<=h_index[12];
     4: bank_q<=host_yselect;
     default: bank_q<=h_index & (LANES-1);
   endcase
 end
 always @* begin
   h_rdata=0;
   case(region_q)
     1: h_rdata={16'b0,xh[bank_q[0]]};
     2: h_rdata={16'b0,wh[bank_q]};
     3: h_rdata={bhh[bank_q],blh[bank_q]};
     4: h_rdata=pair_q ? {yh[(bank_q+YBANKS)&(LANES*YBANKS-1)],yh[bank_q]} : {16'b0,yh[bank_q]};
     default: h_rdata=0;
   endcase
 end
 genvar b,l,p;
 generate
 for(b=0;b<2;b=b+1) begin: xbank
   sram16_dp xm(clk,h_en && h_region==1 && h_index[12]==b,h_we,h_index[11:0],h_wdata[15:0],xh[b],
     WSTREAM ? (state==FEED && xfeed_index[12]==b) : (fill_active && source_x_index[12]==b),1'b0,
     WSTREAM ? xfeed_index[11:0] : source_x_index[11:0],16'b0,xr[b]);
 end
 for(b=0;b<2;b=b+1) begin: rowcache
   for(p=0;p<2;p=p+1) begin: part
     if(!WSTREAM && (DOUBLE_BUFFER || b==0)) begin: present
       wire [15:0] unused_read;
       sram16_dp #(.DEPTH(128)) cm(clk,
         fill_valid && fill_buf==b && fill_k_q[7]==p,1'b1,fill_k_q[6:0],source_data,unused_read,
         !WSTREAM && state==FEED && active_buf==b && feed_row[1]==p,1'b0,{feed_row[0],k},16'b0,cache_data[b*2+p]);
     end else begin: absent
       assign cache_data[b*2+p]=16'b0;
     end
   end
 end
 for(l=0;l<LANES;l=l+1) begin: lane
   reg signed [31:0] product;
   reg signed [37:0] accumulator[0:3];
   reg signed [15:0] operand_w;
   // ACC_PIPE splits the 38-bit accumulate into a 16-bit low half and a 22-bit
   // high half with the carry forwarded through a register.  The four
   // accumulators are selected every four cycles, so stage two lands three
   // cycles before that accumulator is read again: no bubble, no bypass, and
   // the cycle count is unchanged.  Without it the read of a 38-bit
   // accumulator and the ripple to its MSB are one path.
   reg [21:0] acc_hi_q,prod_hi_q;
   reg [15:0] acc_lo_q;
   reg acc_carry_q;
   reg [1:0] acc_row_q;
   reg acc_pl_valid;
   integer r;
   wire signed [37:0] product_ext={{6{product[31]}},product};
   wire signed [37:0] acc_sel=accumulator[product_row];
   wire [16:0] acc_lo_sum={1'b0,acc_sel[15:0]}+{1'b0,product_ext[15:0]};
   wire [22:0] acc_hi_sum={1'b0,acc_hi_q}+{1'b0,prod_hi_q}+{22'd0,acc_carry_q};
   always @(posedge clk or negedge rst_n) begin
     if(!rst_n) begin
       product<=0; operand_w<=0; acc_pl_valid<=0; acc_row_q<=0;
       acc_hi_q<=0; prod_hi_q<=0; acc_lo_q<=0; acc_carry_q<=0;
       for(r=0;r<4;r=r+1) accumulator[r]<=0;
     end else begin
       if(rd_valid) operand_w<=$signed(wr[l]);
       if(INPUT_PIPE ? operand_valid : rd_valid) product<=(INPUT_PIPE ? operand_x : mac_x)*(INPUT_PIPE ? operand_w : $signed(wr[l]));
       acc_pl_valid<=ACC_PIPE && product_valid;
       if(ACC_PIPE) begin
         if(product_valid) begin
           acc_row_q<=product_row;
           acc_hi_q<=acc_sel[37:16]; prod_hi_q<=product_ext[37:16];
           acc_lo_q<=acc_lo_sum[15:0]; acc_carry_q<=acc_lo_sum[16];
         end
         if(state==BLOAD) for(r=0;r<4;r=r+1) accumulator[r]<={{6{bhr[l][15]}},bhr[l],blr[l]};
         else if(acc_pl_valid) accumulator[acc_row_q]<={acc_hi_sum[21:0],acc_lo_q};
       end else begin
         if(state==BLOAD) for(r=0;r<4;r=r+1) accumulator[r]<={{6{bhr[l][15]}},bhr[l],blr[l]};
         else if(product_valid) accumulator[product_row]<=accumulator[product_row]+product_ext;
       end
     end
   end
   sram16_weight #(.LANES(LANES),.WDBUF(WDBUF)) wm(clk,h_en && h_region==2 && (h_index & (LANES-1))==l,h_we,w_wr_addr,h_wdata[15:0],wh[l],
     weight_read,1'b0,w_rd_addr,16'b0,wr[l]);
   sram16_dp #(.DEPTH(128)) blo(clk,h_en && h_region==3 &&  (h_index & (LANES-1))==l,h_we,host_baddr,h_wdata[15:0],blh[l],
     state==BFETCH,1'b0,{1'b0,group_col},16'b0,blr[l]);
   sram16_dp #(.DEPTH(128)) bhi(clk,h_en && h_region==3 &&  (h_index & (LANES-1))==l,h_we,host_baddr,h_wdata[31:16],bhh[l],
     state==BFETCH,1'b0,{1'b0,group_col},16'b0,bhr[l]);
   wire signed [47:0] quant_acc={{10{accumulator[store_row][37]}},accumulator[store_row]};
   round_sat16 quant(quant_acc,shift_q,outval[l]);
   wire ysel_lo=(h_index & (LANES-1))==l;
   wire ysel_hi=((h_index & (LANES-1))|1)==l;
   wire ysel=(PAIR && h_region==4) ? (ysel_lo||ysel_hi) : ysel_lo;
   for(p=0;p<YBANKS;p=p+1) begin: ybank
     wire [15:0] unused_read;
     sram16_dp #(.DEPTH(YDEPTH)) ym(clk,h_en && h_region==4 && ysel && (h_index >> (LG+12))==p,1'b0,host_yaddr,16'b0,yh[l*YBANKS+p],
       state==STORE && (y_index >> 12)==p,1'b1,y_index[$clog2(YDEPTH)-1:0],outval[l],unused_read);
   end
 end
 endgenerate
 always @(posedge clk or negedge rst_n) begin
   if(!rst_n) begin
     state<=IDLE; row<=0; tile_rows<=4; group_col<=0; k<=0; feed_row<=0; store_row<=0;
     active_buf<=0; done<=0; cycles<=0; shift_q<=0;
     x_reads<=0; w_reads<=0; cache_reads<=0; cache_writes<=0; rows_done<=0;
   end else begin
     done<=0;
     if(busy) cycles<=cycles+1;
     if(WSTREAM ? (state==FEED) : fill_active) x_reads<=x_reads+1;
     if(weight_read) w_reads<=w_reads+LANES;
     if(!WSTREAM && state==FEED) cache_reads<=cache_reads+1;
     if(fill_valid) cache_writes<=cache_writes+1;
     case(state)
       IDLE: if(start) begin
         row<=0; tile_rows<=4; group_col<=0; k<=0; feed_row<=0; store_row<=0; active_buf<=0; shift_q<=shift;
         cycles<=0; x_reads<=0; w_reads<=0; cache_reads<=0; cache_writes<=0; rows_done<=0; state<=WAIT_ROW;
       end
       WAIT_ROW: if(wait_ok) state<=BFETCH;
       BFETCH: state<=BLOAD;
       BLOAD: begin k<=0; feed_row<=0; state<=FEED; end
       FEED: begin
         if(feed_row==tile_rows-1) begin
           feed_row<=0;
           if(k==63) state<=DRAIN0; else k<=k+1;
         end else feed_row<=feed_row+1;
       end
       DRAIN0: state<=DRAIN1;
       DRAIN1: begin store_row<=0; state<=(INPUT_PIPE||ACC_PIPE) ? DRAIN2 : STORE; end
       DRAIN2: begin store_row<=0; state<=STORE; end
       STORE: if(store_row==tile_rows-1) begin
         store_row<=0;
         if(WSTREAM) begin
           // Slice-major: advance rows first, then the column slice.
           rows_done<=group_col*ROWS+row+tile_rows;
           if(row==96) begin
             row<=0; tile_rows<=4; active_buf<=0;
             if(group_col==GROUPS-1) begin group_col<=0; state<=IDLE; done<=1; end
             else begin group_col<=group_col+1; state<=WAIT_ROW; end
           end else begin
             row<=row+4; tile_rows<=row==92 ? 3 : 4; active_buf<=DOUBLE_BUFFER ? !active_buf : 1'b0; state<=WAIT_ROW;
           end
         end else if(group_col==GROUPS-1) begin
           group_col<=0;
           rows_done<=row+tile_rows;
           if(row==96) begin state<=IDLE; done<=1; end
           else begin row<=row+4; tile_rows<=row==92 ? 3 : 4; active_buf<=DOUBLE_BUFFER ? !active_buf : 1'b0; state<=WAIT_ROW; end
         end else begin group_col<=group_col+1; state<=BFETCH; end
       end else store_row<=store_row+1;
       default: state<=IDLE;
     endcase
   end
 end
endmodule
