#include <stdint.h>
#include "bench_data.h"
__attribute__((section(".report"),used)) volatile uint32_t bench_report[12];
static int16_t result[25344];
static uint32_t cycle(void){uint32_t v;__asm__ volatile("csrr %0,mcycle":"=r"(v)::"memory");return v;}
#define NICE(OP,A,B,R) __asm__ volatile(".insn r 0x7b,7," #OP ",%0,%1,%2":"=r"(R):"r"(A),"r"(B):"memory")
int main(void){
 uint32_t r=0,errors=0,first=0;
 NICE(8,0u,0u,r);bench_report[8]=r;NICE(9,0u,0u,r);bench_report[9]=r;
 uint32_t begin=cycle();
 NICE(0,(uintptr_t)bench_x,(uintptr_t)bench_w,r);
 NICE(1,(uintptr_t)bench_b,(uintptr_t)result,r);
 NICE(2,(uint32_t)BENCH_SHIFT,0u,r);
 uint32_t end=cycle();bench_report[1]=end-begin;bench_report[2]=r;
 NICE(6,0u,0u,r);bench_report[3]=r;NICE(7,0u,0u,r);bench_report[10]=r;
 for(unsigned i=0;i<25344;i++)if(result[i]!=bench_y[i]){if(!errors)first=i;errors++;}
 bench_report[4]=errors;bench_report[5]=first;bench_report[6]=(uint16_t)result[first];bench_report[7]=(uint16_t)bench_y[first];
 bench_report[0]=errors?0x4641494cu:0x50415353u;return errors?2:1;
}
