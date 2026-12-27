/* ===================================================================== *
 * dft.c —— 双bin同帧DFT驱动实现 v2（需链 -lm）                            *
 * ===================================================================== */
#include "dft.h"
#include <io.h>                                       /* IORD/IOWR */
#include <math.h>                                     /* sqrt/atan2/cos */

#define DFT_BASE DFT_AVALON_0_BASE                    /* 基地址短名 */

static double s_fs_hz = DFT_CLK_HZ;                   /* fs软件镜像：随set_sample_div同步（复位DIV=1） */

/* ---------------- L1 寄存器原语 ---------------- */
void dft_set_ftw1(unsigned long ftw) { IOWR(DFT_BASE, DFT_REG_FTW1, ftw); }          /* 通道1 FTW */
void dft_set_ftw2(unsigned long ftw) { IOWR(DFT_BASE, DFT_REG_FTW2, ftw); }          /* 通道2 FTW */

void dft_set_n_samples(unsigned int n)
{
    if (n < DFT_N_SAMPLES_MIN) { n = DFT_N_SAMPLES_MIN; }  /* 防写0绕成65536点帧 */
    if (n > DFT_N_SAMPLES_MAX) { n = DFT_N_SAMPLES_MAX; }  /* 防16位截断 */
    IOWR(DFT_BASE, DFT_REG_N_SAMPLES, n);                  /* 写帧长 */
}

void dft_set_sample_div(unsigned int div)
{
    if (div < 1u)          { div = 1u; }              /* 0非法：钳到全速 */
    if (div > DFT_DIV_MAX) { div = DFT_DIV_MAX; }     /* 16位上限 */
    IOWR(DFT_BASE, DFT_REG_SAMPLE_DIV, div);          /* 踩油门：写硬件 */
    s_fs_hz = DFT_CLK_HZ / (double)div;               /* 换标签：同步软件镜像 */
}

unsigned int dft_get_sample_div(void) { return (unsigned int)IORD(DFT_BASE, DFT_REG_SAMPLE_DIV); }
double       dft_get_fs_hz(void)      { return s_fs_hz; }                            /* 换算统一分母 */
void dft_start_frame(void) { IOWR(DFT_BASE, DFT_REG_CTRL, 1u); }                     /* 启帧脉冲 */
int  dft_is_done(void) { return (IORD(DFT_BASE, DFT_REG_STATUS) & DFT_STATUS_DONE_MASK) ? 1 : 0; }
int  dft_is_busy(void) { return (IORD(DFT_BASE, DFT_REG_STATUS) & DFT_STATUS_BUSY_MASK) ? 1 : 0; }
long dft_read_re1(void) { return (long)IORD(DFT_BASE, DFT_REG_RESULT_RE1); }
long dft_read_im1(void) { return (long)IORD(DFT_BASE, DFT_REG_RESULT_IM1); }
long dft_read_re2(void) { return (long)IORD(DFT_BASE, DFT_REG_RESULT_RE2); }
long dft_read_im2(void) { return (long)IORD(DFT_BASE, DFT_REG_RESULT_IM2); }
void dft_write_sample(unsigned int code) { IOWR(DFT_BASE, DFT_REG_SAMPLE, code & 0x3FFu); } /* 补码折入10位 */

/* ---------------- L2 纯换算 ---------------- */
unsigned long dft_freq_to_ftw(double freq_hz)
{
    double ftw = freq_hz * DFT_TWO_POW_32 / s_fs_hz + 0.5; /* FTW=round(f×2^32/fs)：分母=当前档位 */
    if (ftw < 0.0)          { ftw = 0.0; }
    if (ftw > 4294967295.0) { ftw = 4294967295.0; }
    return (unsigned long)ftw;
}

double dft_ftw_to_freq(unsigned long ftw) { return (double)ftw * s_fs_hz / DFT_TWO_POW_32; }

unsigned int dft_pick_sample_div(double fund_hz)
{
    double div;
    if (fund_hz <= 0.0) { return 1u; }                     /* 非法：全速档兜底 */
    div = DFT_CLK_HZ / (fund_hz * DFT_SPP_TARGET) + 0.5;   /* DIV=round(50e6/(f1×1万)) */
    if (div < 1.0)                 { div = 1.0; }          /* 高频：全速 */
    if (div > (double)DFT_DIV_MAX) { div = (double)DFT_DIV_MAX; } /* 低频：最深档 */
    return (unsigned int)div;
}

unsigned int dft_pick_n_samples(double fund_hz, unsigned int target_n)
{
    double spp;                                            /* 每周期采样点数 */
    unsigned long p;                                       /* 帧内整周期个数P */
    double n_real;                                         /* 候选帧长 */
    if (fund_hz <= 0.0) { return 0u; }                     /* 非法频率：失败 */
    spp = s_fs_hz / fund_hz;                               /* spp = 当前fs/f1 */
    p = (unsigned long)((double)target_n / spp + 0.5);     /* P=round(期望/spp) */
    if (p < 1ul) { p = 1ul; }                              /* 至少1个整周期 */
    n_real = (double)p * spp;                              /* 候选帧长 */
    while (p > 1ul && (n_real + 0.5) > (double)DFT_N_SAMPLES_MAX) {
        p--;                                               /* 装不下减周期数，绝不硬剪N */
        n_real = (double)p * spp;
    }
    if ((n_real + 0.5) > (double)DFT_N_SAMPLES_MAX) { return 0u; } /* 1周期都装不下：失败 */
    n_real += 0.5;                                         /* 四舍五入 */
    if (n_real < (double)DFT_N_SAMPLES_MIN) { return DFT_N_SAMPLES_MIN; }
    return (unsigned int)n_real;                           /* 整周期帧长 */
}

double dft_amplitude_code(long re, long im, unsigned int n)
{
    double fre = (double)re, fim = (double)im;
    if (n == 0u) { return 0.0; }                           /* 防除零 */
    return 2.0 * sqrt(fre * fre + fim * fim) * DFT_RESULT_SCALE_FIX / (double)n; /* A=2|X|/N */
}

double dft_amplitude_mv(long re, long im, unsigned int n)
{ return dft_amplitude_code(re, im, n) * DFT_MV_PER_LSB; } /* 码→mV：×9.058 */

double dft_phase_deg(long re, long im) { return atan2((double)im, (double)re) * DFT_RAD_TO_DEG; }

double dft_wrap_deg(double deg)
{
    while (deg >   180.0) { deg -= 360.0; }                /* 折到(-180,180] */
    while (deg <= -180.0) { deg += 360.0; }
    return deg;
}

double dft_rel_phase_deg(long re1, long im1, long re2, long im2, unsigned int h)
{
    double p1 = atan2((double)im1, (double)re1);           /* 同帧基波参考相位 */
    double p2 = atan2((double)im2, (double)re2);           /* 同帧被测谐波相位 */
    return dft_wrap_deg((p2 - (double)h * p1) * DFT_RAD_TO_DEG); /* θh=φh−h·φ1：帧起点严格抵消 */
}

/* ---------------- L3 便捷组合 ---------------- */
void dft_probe_start(double fund_hz, double probe_hz, unsigned int n)
{
    dft_set_ftw1(dft_freq_to_ftw(fund_hz));                /* 通道1恒守基波（相位参考） */
    dft_set_ftw2(dft_freq_to_ftw(probe_hz));               /* 通道2指向本帧被测谐波 */
    dft_set_n_samples(n);                                  /* 整周期帧长 */
    dft_start_frame();                                     /* 发令即返回：main轮询done */
}

int dft_selftest(void)
{
    const unsigned int k = 10u, n = 1024u;                 /* 注入=第k个bin，帧长1024 */
    unsigned long ftw = (unsigned long)((double)k * DFT_TWO_POW_32 / (double)n + 0.5); /* 恰整周期，与fs无关 */
    unsigned long guard = 0ul;
    unsigned int i; long re1, im1, re2, im2; double a1, a2, th;
    IOWR(DFT_BASE, DFT_REG_FTW1, ftw);                     /* 两通道同频：幅度+相位配对一起验 */
    IOWR(DFT_BASE, DFT_REG_FTW2, ftw);
    dft_set_n_samples(n);
    dft_start_frame();
    for (i = 0u; i < n; i++) {                             /* 注样口不经分频，DIV无影响 */
        double v = 400.0 * cos(6.283185307179586 * (double)k * (double)i / (double)n);
        long s = (v >= 0.0) ? (long)(v + 0.5) : (long)(v - 0.5); /* 四舍五入到整数码 */
        dft_write_sample((unsigned int)s & 0x3FFu);        /* 补码自然折入10位 */
    }
    while (!dft_is_done()) { if (++guard > 1000000ul) { return 1; } } /* 自测允许死等+超时保险 */
    re1 = dft_read_re1(); im1 = dft_read_im1();
    re2 = dft_read_re2(); im2 = dft_read_im2();
    a1 = dft_amplitude_code(re1, im1, n);                  /* 期望≈400码 */
    a2 = dft_amplitude_code(re2, im2, n);
    th = dft_rel_phase_deg(re1, im1, re2, im2, 1u);        /* 同帧同频：θ应≈0° */
    if (a1 < 392.0 || a1 > 408.0) { return 2; }            /* 通道1幅度±2% */
    if (a2 < 392.0 || a2 > 408.0) { return 3; }            /* 通道2幅度±2% */
    if (th > 1.0 || th < -1.0)    { return 4; }            /* 相位配对±1° */
    return 0;                                              /* 全过 */
}
