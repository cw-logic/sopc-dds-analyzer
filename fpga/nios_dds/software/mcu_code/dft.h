#ifndef DFT_H_
#define DFT_H_
/* =====================================================================
 * dft.h —— 双bin同帧DFT驱动 v2（可编程分频 + 相位参考通道）
 * 分层铁律：L0寄存器宏 / L1原语(非阻塞,一函数一寄存器) / L2纯换算 / L3便捷组合
 * 驱动零打印、零死等(自测除外)、零标志、零决策
 * ===================================================================== */
#include "system.h"                                   /* DFT_AVALON_0_BASE */

/* ---------- L0 寄存器地图（与dft_avalon.v v2一一对应） ---------- */
#define DFT_REG_CTRL         0                        /* W: bit0=1启帧（自清零） */
#define DFT_REG_FTW1         1                        /* RW: 通道1 FTW（基波参考） */
#define DFT_REG_N_SAMPLES    2                        /* RW: 帧长（分频后样本数） */
#define DFT_REG_SAMPLE       3                        /* W: 数字注样口（不经分频） */
#define DFT_REG_STATUS       4                        /* R: bit1=busy bit0=done */
#define DFT_REG_RESULT_RE1   5                        /* R: 通道1实部（已>>>15） */
#define DFT_REG_RESULT_IM1   6                        /* R: 通道1虚部 */
#define DFT_REG_SAMPLE_DIV   7                        /* RW: 分频比 fs=50MHz/DIV 复位=1 */
#define DFT_REG_FTW2         8                        /* RW: 通道2 FTW（被测谐波） */
#define DFT_REG_RESULT_RE2   9                        /* R: 通道2实部 */
#define DFT_REG_RESULT_IM2   10                       /* R: 通道2虚部 */

#define DFT_STATUS_DONE_MASK 0x1u                     /* done：由下次启帧清零 */
#define DFT_STATUS_BUSY_MASK 0x2u                     /* busy：帧进行中 */

/* ---------- 物理常数（硬件事实的镜子：改硬件才改这里） ---------- */
#define DFT_CLK_HZ           (50000000.0)             /* 主时钟=上游满速节拍：真硬件常数 */
#define DFT_TWO_POW_32       (4294967296.0)           /* 2^32：FTW分母 */
#define DFT_RESULT_SCALE_FIX (32768.0/32767.0)        /* 表幅32767+硬件>>>15残差校正 */
#define DFT_MV_PER_LSB       (1000.0/110.4)           /* ADC定标：110.4码/V（实测） */
#define DFT_N_SAMPLES_MAX    65535u                   /* 帧长上限：16位寄存器的镜子 */
#define DFT_N_SAMPLES_MIN    16u                      /* 帧长下限：防写0绕成65536 */
#define DFT_DIV_MAX          65535u                   /* 分频比上限：16位寄存器 */
#define DFT_SPP_TARGET       (10000.0)                /* 自动换挡目标：每周期约1万点 */
#define DFT_RAD_TO_DEG       (57.29577951308232)      /* 弧度→度 */

/* ---------- L1 寄存器原语 ---------- */
void          dft_set_ftw1(unsigned long ftw);        /* 写通道1 FTW */
void          dft_set_ftw2(unsigned long ftw);        /* 写通道2 FTW */
void          dft_set_n_samples(unsigned int n);      /* 写帧长（钳16~65535） */
void          dft_set_sample_div(unsigned int div);   /* 写分频比+同步fs软件镜像 */
unsigned int  dft_get_sample_div(void);               /* 回读分频比 */
double        dft_get_fs_hz(void);                    /* 当前有效采样率=50MHz/DIV */
void          dft_start_frame(void);                  /* 启帧 */
int           dft_is_done(void);                      /* 帧完成？ */
int           dft_is_busy(void);                      /* 帧进行中？ */
long          dft_read_re1(void);                     /* 读通道1实部 */
long          dft_read_im1(void);                     /* 读通道1虚部 */
long          dft_read_re2(void);                     /* 读通道2实部 */
long          dft_read_im2(void);                     /* 读通道2虚部 */
void          dft_write_sample(unsigned int code);    /* 注入数字样本（自测） */

/* ---------- L2 纯换算（不碰硬件） ---------- */
unsigned long dft_freq_to_ftw(double freq_hz);        /* round(f×2^32/当前fs) */
double        dft_ftw_to_freq(unsigned long ftw);     /* 反算 */
unsigned int  dft_pick_sample_div(double fund_hz);    /* 自动换挡：spp≈1万 钳[1,65535] */
unsigned int  dft_pick_n_samples(double fund_hz, unsigned int target_n); /* 整周期帧长；0=装不下1周期 */
double        dft_amplitude_code(long re, long im, unsigned int n); /* 2√(re²+im²)×FIX/N */
double        dft_amplitude_mv(long re, long im, unsigned int n);   /* ×9.058 → mV */
double        dft_phase_deg(long re, long im);        /* 单通道绝对相位（对帧起点） */
double        dft_rel_phase_deg(long re1, long im1, long re2, long im2, unsigned int h); /* θh=φ2−h·φ1 */
double        dft_wrap_deg(double deg);               /* 折到(-180,180] */

/* ---------- L3 便捷组合 ---------- */
void          dft_probe_start(double fund_hz, double probe_hz, unsigned int n); /* 五连写后立即返回 */
int           dft_selftest(void);                     /* 0=通过；要求asi_valid静默 */

#endif /* DFT_H_ */
