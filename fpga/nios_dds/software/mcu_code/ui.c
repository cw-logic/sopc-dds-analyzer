/* ============================================================================
 * ui.c —— 统一输出模块（输出层：只执行不决策，所以不include app.h不碰标志）
 * ========================================================================== */
#include "ui.h"
#include "dds.h"               /* dds_get_state / dds_wave_name */
#include "dft.h"               /* L2纯换算：幅度/相位/mV（不碰DFT硬件） */
#include "key.h"               /* keys_get_sel：LCD显示SEL用 */
#include "uart.h"              /* uart_puts / uart_put_u32 / u32_to_str */
#include "lcd1602.h"           /* lcd_print_line */
#include <math.h>              /* sqrt：THD用（工程已链-lm） */

#define UI_MEAS_MIN_FUND_MV   20.0  /* 基波幅度低于此值判无信号（约2个ADC码） */
#define UI_MEAS_MIN_PHASE_MV   5.0  /* 谐波幅度低于此值不给相位（噪声里的相位没意义） */

static const char *sel_name[3] = { "FRQ", "WAV", "AMP" }; /* 与key.c的sel=0/1/2对应 */

/**
 * @brief  串口上报当前DDS状态（原report_state转正为公开函数，内容不变）
 */
void ui_report_state(void)
{
    dds_state_t now = dds_get_state();                    /* 读影子 */
    uart_puts("STATE:OK!\r\n");
    uart_puts("WAVE:");
    uart_puts(dds_wave_name(now.wave_sel));               /* 编码→名字 */
    uart_puts("\r\nFREQ:");
    uart_put_u32(now.freq_hz);
    uart_puts("\r\nAMP:");
    uart_put_u32(now.amp_pct);
    uart_puts("%\r\n");
}

/**
 * @brief  刷新LCD两行（原lcd_refresh转正为公开函数，排版逻辑不变）
 */
void ui_lcd_refresh(void)
{
    dds_state_t now  = dds_get_state();
    char        line0[17];                                /* 16字符+'\0' */
    char        line1[17];
    char        num[11];                                  /* u32_to_str缓冲 */
    int         i, len;
    const char *wave = dds_wave_name(now.wave_sel);
    const char *sn   = sel_name[keys_get_sel()];          /* 当前选中项3字符名 */

    for (i = 0; i < 16; i++) line0[i] = ' ';              /* 行0铺空格清残影 */
    line0[16] = '\0';
    for (i = 0; wave[i] != '\0' && i < 8; i++)            /* 左8格：波形名 */
        line0[i] = wave[i];
    len = u32_to_str(num, now.freq_hz);                   /* 右侧：频率右对齐 */
    for (i = 0; i < len && i < 8; i++)
        line0[16 - len + i] = num[i];

    for (i = 0; i < 16; i++) line1[i] = ' ';              /* 行1铺空格 */
    line1[16] = '\0';
    line1[0]='A'; line1[1]='M'; line1[2]='P'; line1[3]=':';  /* "AMP:" */
    len = u32_to_str(num, now.amp_pct);
    for (i = 0; i < len; i++) line1[4 + i] = num[i];
    line1[4 + len] = '%';
    line1[9]='S'; line1[10]='E'; line1[11]='L'; line1[12]=':'; /* "SEL:" */
    line1[13]=sn[0]; line1[14]=sn[1]; line1[15]=sn[2];

    lcd_print_line(0, line0);                             /* 写上行 */
    lcd_print_line(1, line1);                             /* 写下行 */
}

/* 把"×10定点数"按一位小数打到串口：312→"31.2"，-1467→"-146.7" */
static void ui_put_x10(double x10)
{
    long v = (x10 >= 0.0) ? (long)(x10 + 0.5)      /* 四舍五入到整数（仍是×10值） */
                          : (long)(x10 - 0.5);     /* 负数向远离零取整，保住0.05精度 */
    if (v < 0) {                                   /* 符号位单独处理： */
        uart_putc('-');                            /*   先打负号 */
        v = -v;                                    /*   再按正数拆位 */
    }
    uart_put_u32((unsigned long)(v / 10));         /* 整数部分 */
    uart_putc('.');                                /* 小数点 */
    uart_put_u32((unsigned long)(v % 10));         /* 一位小数 */
}


/**
 * @brief  谐波分析报告：吃main递来的原始re/im，本函数只负责换算+排版+发送
 * @param  re/im      : 结果数组，下标=谐波次数（[0]不用）
 * @param  order_num  : 最高谐波次数（9）
 * @param  n_samples  : 本轮帧长（幅度换算要用）
 * @param  fund_hz    : 基波频率（算各次频率列）
 */
void ui_report_meas(const long *re1, const long *im1, const long *re2, const long *im2,
                    unsigned int order_num, unsigned int n_samples,
                    unsigned long fund_hz, double fs_hz)
{
    double amp_mv[10];                                /* 各次谐波幅度（通道2） */
    double a1, thd_num = 0.0; unsigned int h;
    a1 = dft_amplitude_mv(re2[1], im2[1], n_samples); /* 基波幅度：被测通道h=1 */
    if (a1 < UI_MEAS_MIN_FUND_MV) {                   /* 门槛20mV：网格上没东西 */
        uart_puts("NO SIGNAL!\r\n");
        return;
    }
    uart_puts("HARMONIC REPORT\r\n");                 /* 报告头：参数回显=可复现性 */
    uart_puts("FUND:"); uart_put_u32((unsigned long)fund_hz);
    uart_puts("Hz N:"); uart_put_u32((unsigned long)n_samples);
    uart_puts(" FS:");  uart_put_u32((unsigned long)(fs_hz + 0.5));
    uart_puts("Hz RES:"); ui_put_x10(fs_hz * 10.0 / (double)n_samples); /* Δf=fs/N，x10定点 */
    uart_puts("Hz\r\n");
    for (h = 1u; h <= order_num; h++) {
        double fh = (double)fund_hz * (double)h;      /* 本行频点 */
        uart_puts("H"); uart_put_u32(h);
        uart_puts(" F:"); uart_put_u32((unsigned long)(fh + 0.5)); uart_puts("Hz");
        if (fh >= fs_hz * 0.5) {                      /* 超奈奎斯特：不给假数据 */
            amp_mv[h] = 0.0;
            uart_puts(" >FS/2\r\n");
            continue;
        }
        amp_mv[h] = dft_amplitude_mv(re2[h], im2[h], n_samples); /* 幅度 */
        uart_puts(" A:"); ui_put_x10(amp_mv[h] * 10.0); uart_puts("mV PH:");
        if (h == 1u)                            { uart_puts("REF"); }      /* 基波=参考 */
        else if (amp_mv[h] < UI_MEAS_MIN_PHASE_MV) { uart_puts("----"); }  /* 太弱不给相位 */
        else { ui_put_x10(dft_rel_phase_deg(re1[h], im1[h], re2[h], im2[h], h) * 10.0);
               uart_puts("deg"); }                    /* 同帧相对相位：真θh */
        uart_puts("\r\n");
    }
    for (h = 2u; h <= order_num; h++) { thd_num += amp_mv[h] * amp_mv[h]; } /* 带内谐波功率和 */
    uart_puts("THD:"); ui_put_x10(sqrt(thd_num) / a1 * 1000.0); uart_puts("%\r\n");
}

