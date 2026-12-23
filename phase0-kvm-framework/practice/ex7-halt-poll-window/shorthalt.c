/* shorthalt.c — phase5 halt-polling 实验负载
 * 循环 clock_nanosleep 制造"短 halt"：每次睡眠 ~100us，guest HLT 后
 * 很快被自己的定时器中断唤醒，halt 时长落在 halt_poll 窗口内。
 * 用法: ./shorthalt [N] [间隔us]   默认 20000 次、100us
 */
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

int main(int argc, char **argv)
{
    long n = (argc > 1) ? atol(argv[1]) : 20000;
    long us = (argc > 2) ? atol(argv[2]) : 100;
    struct timespec ts = { .tv_sec = 0, .tv_nsec = us * 1000 };
    for (long i = 0; i < n; i++)
        clock_nanosleep(CLOCK_MONOTONIC, 0, &ts, NULL);
    printf("DONE shorthalt %ld x %ldus\n", n, us);
    return 0;
}