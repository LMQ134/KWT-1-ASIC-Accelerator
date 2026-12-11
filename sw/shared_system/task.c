#include <stdint.h>
#include "bench_data.h"
__attribute__((section(".report"),used)) volatile uint32_t bench_report[12];
#define BASE 0xa0000000u
#define NICE(OP,A,B,R) __asm__ volatile(".insn r 0x7b,7," #OP ",%0,%1,%2":"=r"(R):"r"(A),"r"(B):"memory")
static uint32_t cycle(void){uint32_t v;__asm__ volatile("csrr %0,mcycle":"=r"(v)::"memory");return v;}
#ifndef SHARED_COPY_BLOCK_WORDS
#define SHARED_COPY_BLOCK_WORDS 1
#endif
#define COPY4(O) \
 "lw t0," #O "+0(%0)\n\t" "lw t1," #O "+4(%0)\n\t" \
 "lw t2," #O "+8(%0)\n\t" "lw t3," #O "+12(%0)\n\t" \
 "sw t0," #O "+0(%1)\n\t" "sw t1," #O "+4(%1)\n\t" \
 "sw t2," #O "+8(%1)\n\t" "sw t3," #O "+12(%1)\n\t"
static void load(volatile uint32_t *dst,const uint32_t *src,unsigned n){
#if SHARED_COPY_BLOCK_WORDS >= 4
 // Keep the same cold-load traffic, but separate load/use dependencies and
 // amortize pointer updates and branches. No accelerator or TCM bypass.
 for(;n>=SHARED_COPY_BLOCK_WORDS;n-=SHARED_COPY_BLOCK_WORDS){
  __asm__ volatile(COPY4(0)
#if SHARED_COPY_BLOCK_WORDS >= 8
   COPY4(16)
#endif
#if SHARED_COPY_BLOCK_WORDS >= 16
   COPY4(32) COPY4(48)
#endif
   ::"r"(src),"r"(dst):"t0","t1","t2","t3","memory");
  src+=SHARED_COPY_BLOCK_WORDS;dst+=SHARED_COPY_BLOCK_WORDS;
 }
#endif
 for(unsigned i=0;i<n;i++)dst[i]=src[i];
}
int main(void){
 uint32_t r=0,errors=0;
 // Only this read-only loader source is in ITCM. No task data is prefilled in shared RAM.
 uint32_t begin=cycle();
 load((volatile uint32_t *)(BASE+0x0000),bench_x,3168);
 load((volatile uint32_t *)(BASE+0x4000),bench_w,8192);
 load((volatile uint32_t *)(BASE+0xc000),bench_b,256);
 __asm__ volatile("fence rw,rw":::"memory");
 uint32_t loaded=cycle();
 NICE(0,BASE,BASE+0x4000,r);
 NICE(1,BASE+0xc000,BASE+0x10000,r);
 NICE(2,BENCH_SHIFT,0u,r);
 uint32_t end=cycle();
 bench_report[1]=end-begin;bench_report[2]=r;
 bench_report[5]=loaded-begin;bench_report[6]=end-loaded;
 NICE(6,0u,0u,r);bench_report[3]=r;NICE(7,0u,0u,r);bench_report[10]=r;
 volatile const uint32_t *y=(volatile const uint32_t *)(BASE+0x10000);
 for(unsigned i=0;i<12672;i++)if(y[i]!=bench_y[i])errors++;
 bench_report[4]=errors;bench_report[7]=BENCH_SHIFT;
 bench_report[8]=11616;bench_report[9]=12672;
 bench_report[11]=0x53485244;
 bench_report[0]=errors?0x4641494cu:0x50415353u;
 return errors?2:1;
}
