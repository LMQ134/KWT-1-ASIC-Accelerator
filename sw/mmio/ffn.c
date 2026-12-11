#include "ffn.h"
/* One 32-bit host word carries two consecutive int16 elements when the ICB is
   built with PAIR=1: X/W stores are expanded into two element writes inside the
   wrapper, and Y loads return {y[2k+1],y[2k]}.  Build with FFN_PAIR=0 for the
   unpacked bitstream; the element order is still x[0],x[1],... in both cases.

   With 4-byte aligned buffers one word load/store carries both elements, and
   the copy loops are unrolled eight words at a time: lw+sw x8 plus three loop
   instructions is 19 instructions per eight ICB transactions, i.e. 2.375
   instructions per transaction instead of the 8 of the packed element loop
   (lh+lhu+slli+or+sw+2 addi+bne).  All four transfer counts are multiples of
   eight, so the unrolled loops have no remainder path. */
#ifndef FFN_PAIR
#define FFN_PAIR 1
#endif
/* Overlapped readback needs PAIR=1 (capability bit 7, tiled engine only). */
#ifndef FFN_YOVL
#define FFN_YOVL 1
#endif
static void barrier(void) {
#if defined(__riscv)
    __asm__ volatile ("fence iorw, iorw" ::: "memory");
#endif
}
static void wr(uintptr_t b, uint32_t a, uint32_t v) { *(volatile uint32_t *)(b+a)=v; }
static uint32_t rd(uintptr_t b, uint32_t a) { return *(volatile uint32_t *)(b+a); }
static uint32_t pack(const int16_t *p) {
    return (uint32_t)(uint16_t)p[0] | ((uint32_t)(uint16_t)p[1] << 16);
}
#if FFN_PAIR
#define COPY8(dst, src, n) do {                                            \
        volatile uint32_t *d_=(dst);                                       \
        const volatile uint32_t *s_=(src);                                 \
        unsigned k_;                                                       \
        for(k_=0;k_<(unsigned)(n);k_+=8){                                  \
            d_[0]=s_[0]; d_[1]=s_[1]; d_[2]=s_[2]; d_[3]=s_[3];            \
            d_[4]=s_[4]; d_[5]=s_[5]; d_[6]=s_[6]; d_[7]=s_[7];            \
            d_+=8; s_+=8;                                                  \
        } } while(0)
#endif
#if FFN_PAIR
/* WSTREAM32: watermark units are 32-element vectors, Y is slice-major.
   Governing address and lifecycle contract: docs/SOC32_INTEGRATION.md. */
static void stream32_wvec(uintptr_t b, const int16_t *w, unsigned g, unsigned k) {
    unsigned element=k*256u+g*32u;
    if (((uintptr_t)w&3u)==0) {
        COPY8((volatile uint32_t *)(void *)(b+0x20000u+2u*element),
              (const volatile uint32_t *)(const void *)(w+element),16);
    } else {
        for(unsigned j=0;j<32;j+=2)
            wr(b,0x20000u+2u*(element+j),pack(w+element+j));
    }
}
static void stream32_read(uintptr_t b,int16_t *y,unsigned *got,unsigned avail) {
    if(avail>12672u) avail=12672u;
    /* Watermarks commit whole 32-element vectors. Decode the slice/row once
       per poll, then copy whole vectors rather than dividing for every word. */
    unsigned vector=*got/16u,row=vector%99u,group=vector/99u;
    while(*got<avail) {
        int16_t *dst=y+row*256u+group*32u;
        if(((uintptr_t)dst&3u)==0) {
            COPY8((volatile uint32_t *)(void *)dst,
                  (const volatile uint32_t *)(const void *)(b+0x40000u+4u*(*got)),16);
        } else for(unsigned j=0;j<16;j++) {
            uint32_t a=rd(b,0x40000u+4u*(*got+j));
            dst[2*j]=(int16_t)a;dst[2*j+1]=(int16_t)(a>>16);
        }
        *got+=16u;
        if(++row==99u) {row=0;group++;}
    }
}
static int stream32_run(uintptr_t b,const int16_t *x,const int16_t *w,
                        const int32_t *bias,unsigned shift,int16_t *y,unsigned limit) {
    unsigned got=0,slot=64;
    if(rd(b,4)&1) return FFN_BUSY;
    wr(b,4,6);
    if(((uintptr_t)x&3u)==0) {
        COPY8((volatile uint32_t *)(void *)(b+0x10000),
              (const volatile uint32_t *)(const void *)x,3168);
    } else for(unsigned i=0;i<6336;i+=2) wr(b,0x10000u+2u*i,pack(x+i));
    for(unsigned i=0;i<256;i++) wr(b,0x30000u+4u*i,(uint32_t)bias[i]);
    for(unsigned k=0;k<64;k++) stream32_wvec(b,w,0,k);
    wr(b,8,shift);barrier();wr(b,0,1);
    for(;;) {
        for(unsigned j=0;j<4 && slot<512;j++,slot++)
            stream32_wvec(b,w,slot/64u,slot%64u);
        uint32_t status=rd(b,4);
        if(status&4) return FFN_ERROR;
        unsigned avail=rd(b,40)*16u;
        stream32_read(b,y,&got,avail);
        if(status&2) break;
        if(!limit--) return FFN_TIMEOUT;
    }
    stream32_read(b,y,&got,12672);
    barrier();wr(b,4,2);return FFN_OK;
}
#endif
int ffn_run(uintptr_t b, const int16_t *x, const int16_t *w, const int32_t *bias,
            unsigned shift, int16_t *y, uint32_t poll_limit) {
    unsigned i;
    uint32_t status;
    const int16_t *s;
    int16_t *d;
    int aligned;
    if (!x || !w || !bias || !y || shift>31 || (b&3)) return FFN_ARGUMENT;
    if(rd(b,36)&512u) {
#if FFN_PAIR
        return stream32_run(b,x,w,bias,shift,y,poll_limit);
#else
        return FFN_ARGUMENT;
#endif
    }
    aligned = ((((uintptr_t)x | (uintptr_t)w | (uintptr_t)y) & 3u) == 0);
    if (rd(b,4)&1) return FFN_BUSY;
    wr(b,4,6);
    /* input and weights are both even in length, so every word is a full pair */
#if FFN_PAIR
    if (aligned) {
        COPY8((volatile uint32_t *)(void *)(b+0x10000),
              (const volatile uint32_t *)(const void *)x, 3168);
        COPY8((volatile uint32_t *)(void *)(b+0x20000),
              (const volatile uint32_t *)(const void *)w, 8192);
    } else {
        for(s=x,i=0;i<3168;i++,s+=2) wr(b,0x10000+4*i,pack(s));
        for(s=w,i=0;i<8192;i++,s+=2) wr(b,0x20000+4*i,pack(s));
    }
#else
    for(i=0;i<6336;i++) wr(b,0x10000+4*i,(uint16_t)x[i]);
    for(i=0;i<16384;i++) wr(b,0x20000+4*i,(uint16_t)w[i]);
#endif
#if FFN_PAIR
    COPY8((volatile uint32_t *)(void *)(b+0x30000),
          (const volatile uint32_t *)(const void *)bias, 256);
#else
    for(i=0;i<256;i++) wr(b,0x30000+4*i,(uint32_t)bias[i]);
#endif
    wr(b,8,shift); barrier(); wr(b,0,1);
#if FFN_PAIR
    if (aligned && FFN_YOVL) {
        /* Readback overlaps compute: the engine publishes a committed-row
           watermark (reg 40) at each four-row tile, and the ICB accepts
           region-4 reads below that watermark while busy. The loads therefore
           run against a live engine instead of waiting for done, which hides
           the whole 12,672-word output transfer behind the 104,842-cycle
           datapath. */
        volatile uint32_t *src=(volatile uint32_t *)(void *)(b+0x40000);
        uint32_t *dst=(uint32_t *)(void *)y;
        unsigned got=0;
        uint32_t st;
        do {
            unsigned avail;
            st=rd(b,4);
            avail=(unsigned)rd(b,40)*128u;
            if (avail>12672u) avail=12672u;
            while (got<avail) {
                COPY8((volatile uint32_t *)(void *)(dst+got), src+got, 8);
                got+=8u;
            }
            if (!poll_limit--) return FFN_TIMEOUT;
        } while (!(st&2));
        if (st&4) return FFN_ERROR;
        while (got<12672u) {
            COPY8((volatile uint32_t *)(void *)(dst+got), src+got, 8);
            got+=8u;
        }
        barrier();
        wr(b,4,2);
        return FFN_OK;
    }
#endif
    do {
        if (!poll_limit--) return FFN_TIMEOUT;
        status=rd(b,4);
        if (status&4) return FFN_ERROR;
    } while (!(status&2));
    barrier();
#if FFN_PAIR
    if (aligned) {
        COPY8((volatile uint32_t *)(void *)y,
              (const volatile uint32_t *)(const void *)(b+0x40000), 12672);
    } else {
        for(d=y,i=0;i<12672;i++,d+=2) {
            uint32_t v=rd(b,0x40000+4*i);
            d[0]=(int16_t)v;
            d[1]=(int16_t)(v>>16);
        }
    }
#else
    for(i=0;i<25344;i++) y[i]=(int16_t)rd(b,0x40000+4*i);
#endif
    barrier();
    wr(b,4,2);
    return FFN_OK;
}
