/* exitboundary.c — phase0 ①VM-Exit vs ②userspace-exit 差分实验负载
 * 用法: ./exitboundary cpuid [N]   循环执行 CPUID leaf 0（内核闭环路径）
 *       ./exitboundary pio   [N]   循环 outb 到 port 0x80（回 QEMU 路径）
 * port 0x80 是 POST 诊断口，写它无副作用（Linux io_delay 也用它）。
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/io.h>

int main(int argc, char **argv)
{
    long n = (argc > 2) ? atol(argv[2]) : 100000;
    if (argc < 2) { fprintf(stderr, "usage: %s cpuid|pio [N]\n", argv[0]); return 1; }

    if (!strcmp(argv[1], "cpuid")) {
        unsigned a, b, c, d;
        for (long i = 0; i < n; i++)
            __asm__ volatile("cpuid" : "=a"(a), "=b"(b), "=c"(c), "=d"(d) : "a"(0));
        printf("DONE cpuid %ld (eax=%u)\n", n, a);
    } else if (!strcmp(argv[1], "pio")) {
        if (iopl(3)) { perror("iopl"); return 1; }
        for (long i = 0; i < n; i++)
            outb(0x00, 0x80);
        printf("DONE pio %ld\n", n);
    } else {
        fprintf(stderr, "unknown mode\n"); return 1;
    }
    return 0;
}