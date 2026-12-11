#include <stdint.h>
__attribute__((section(".report"),used)) volatile uint32_t bench_report[12];
static volatile uint32_t area[8192] __attribute__((aligned(16)));
static uint32_t cycle(void){uint32_t v;__asm__ volatile("csrr %0,mcycle":"=r"(v)::"memory");return v;}
#define NICE(OP,A,B,R) __asm__ volatile(".insn r 0x7b,7," #OP ",%0,%1,%2":"=r"(R):"r"(A),"r"(B):"memory")
int main(void){
 uint32_t checksum=0,r=0,errors=0,begin,end;
 for(unsigned i=0;i<1024;i++){area[i]=0x2468ace0u^i;checksum+=area[i];}
 begin=cycle();NICE(3,(uintptr_t)area,1024u,r);end=cycle();
 bench_report[1]=end-begin;bench_report[2]=r;errors+=(r!=checksum);
 begin=cycle();NICE(4,(uintptr_t)area,1024u,r);end=cycle();bench_report[3]=end-begin;
 for(unsigned i=0;i<1024;i++)errors+=(area[i]!=(0x13579bdfu^i));
 begin=cycle();NICE(5,(uintptr_t)area,1024u,r);end=cycle();bench_report[4]=end-begin;
 for(unsigned i=0;i<1024;i++)errors+=(area[4096+i]!=(0x13579bdfu^i));
 begin=cycle();NICE(3,(uintptr_t)area,0u,r);end=cycle();bench_report[5]=end-begin;errors+=(r!=0);
 bench_report[6]=errors;bench_report[0]=errors?0x4641494c:0x50415353;
 return errors?2:1;
}
