#include "ffn.h"
#include "bench_data.h"
__attribute__((section(".report"),used)) volatile uint32_t bench_report[12];
static int16_t result[25344];
static uint32_t cycle(void) { uint32_t v; __asm__ volatile("csrr %0, mcycle" : "=r"(v) :: "memory"); return v; }
int main(void) {
    bench_report[8]=*(volatile uint32_t *)0x12000010u;
    bench_report[9]=*(volatile uint32_t *)0x12000024u;
    uint32_t begin=cycle();
    int status=ffn_run(0x12000000u,bench_x,bench_w,bench_b,BENCH_SHIFT,result,50000000u);
    uint32_t end=cycle();
    bench_report[1]=end-begin;
    bench_report[2]=(uint32_t)status;
    bench_report[3]=*(volatile uint32_t *)0x1200000cu;
    uint32_t errors=0,first=0;
    for(uint32_t i=0;i<25344;i++) if(result[i]!=bench_y[i]) { if(!errors) first=i; errors++; }
    bench_report[4]=errors; bench_report[5]=first;
    bench_report[6]=(uint16_t)result[first]; bench_report[7]=(uint16_t)bench_y[first];
    bench_report[0]=(status==0 && errors==0)?0x50415353u:0x4641494cu;
    return (status==0 && errors==0)?1:2;
}
