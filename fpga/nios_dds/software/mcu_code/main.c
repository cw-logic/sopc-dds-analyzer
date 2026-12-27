#include "system.h"
#include "uart.h"              /* uart_puts（自检结果播报） */
#include "dds.h"               /* dds_init */
#include "dft.h"               /* dft原语/换算/自测 */
#include "cmd.h"               /* cmd_init / cmd_poll_uart */
#include "key.h"               /* keys_poll */
#include "ui.h"                /* 三个输出动作 */
#include "lcd1602.h"           /* lcd_init */
#include "app.h"               /* 门铃总面板 */

/* ============ ① 全局标志定义（app.h里extern声明，实体只此一份） ============ */
volatile unsigned char g_flag_dds_changed  = 0u;   /* DDS参数变过 */
volatile unsigned char g_flag_report_state = 0u;   /* 请求上报STATE */
volatile unsigned char g_flag_lcd_refresh  = 0u;   /* 请求刷LCD */
volatile unsigned char g_flag_meas_start   = 0u;   /* 请求一轮谐波测量 */
volatile unsigned char g_flag_meas_done    = 0u;   /* 一轮测量完成 */
volatile unsigned char g_flag_meas_report  = 0u;   /* 请求发谐波报告 */
volatile unsigned char g_flag_meas_loop    = 0u;   /* 连续测量模式开关 */
unsigned long          g_fund_hz           = 1000ul; /* 基波频率，默认1kHz */
volatile unsigned long g_meas_target_n = 2048ul;  /* 定义+默认值：约2048点或1个整周期 */

/* ============ ② 测量层：结果缓冲 + 两状态非阻塞状态机 ============ */
#define MEAS_ORDER_NUM 9u                          /* 分析到9次谐波 */
static long s_meas_re1[10], s_meas_im1[10];           /* 通道1=同帧基波参考；下标=次数，[0]不用 */
static long s_meas_re2[10], s_meas_im2[10];           /* 通道2=被测谐波 */
static unsigned int  s_meas_n     = 2048u;            /* 本轮实际帧长 */
static unsigned char s_meas_state = 0u;               /* 0待命 1等帧 */
static unsigned char s_meas_order = 1u;               /* 当前测第几次谐波 */

/**
 * @brief  测量任务：每圈只推进一小步，绝不死等（波形分析的"计算调度"就在这）
 */
static void meas_task(void)
{
    if (s_meas_state == 0u) {                         /* 待命态：等门铃 */
        if (!g_flag_meas_start) { return; }
        g_flag_meas_start = 0u;                       /* 唯一消费者清铃 */
        dft_set_sample_div(dft_pick_sample_div((double)g_fund_hz)); /* ①自动换挡：spp≈1万 */
        s_meas_n = dft_pick_n_samples((double)g_fund_hz, (unsigned int)g_meas_target_n); /* ②整周期帧长 */
        if (s_meas_n == 0u) {                         /* 当前档位装不下1个周期 */
            uart_puts("FUND RANGE ERR!\r\n");         /* 报错并放弃本轮 */
            return;
        }
        s_meas_order = 1u;                            /* ③从基波开始 */
        dft_probe_start((double)g_fund_hz, (double)g_fund_hz, s_meas_n); /* FTW1=f1, FTW2=1×f1 */
        s_meas_state = 1u;
        return;
    }
    if (!dft_is_done()) { return; }                   /* 等帧态：非阻塞轮询 */
    s_meas_re1[s_meas_order] = dft_read_re1();        /* 收同帧四件套 */
    s_meas_im1[s_meas_order] = dft_read_im1();
    s_meas_re2[s_meas_order] = dft_read_re2();
    s_meas_im2[s_meas_order] = dft_read_im2();
    if (s_meas_order < 9u) {                          /* 还有谐波：续帧 */
        s_meas_order++;
        dft_probe_start((double)g_fund_hz, (double)g_fund_hz * (double)s_meas_order, s_meas_n);
        return;
    }
    s_meas_state = 0u;                                /* 九点收齐：回待命+按完成铃 */
    g_flag_meas_done = 1u;
}


/* ============ ③ 主函数：初始化 + 调度循环 ============ */
int main(void)
{
    /* ---- 上电初始化（顺序：慢外设LCD最先，让它复位期做别的事） ---- */
    lcd_init();                                    /* LCD上电序列（内含必要延时） */
    dds_init();                                    /* DDS默认参数下推硬件 */
    cmd_init();                                    /* 串口横幅 */

    g_flag_lcd_refresh  = 1u;                      /* 上电首刷LCD（原来藏在dds_init置脏，现在明面写出） */
    g_flag_report_state = 1u;                      /* 上电首报STATE */

    while (1) {
        /* ---- 输入层：只收集事件，绝不做输出 ---- */
        cmd_poll_uart();                           /* 串口命令→按各种门铃 */
        keys_poll();                               /* 按键→改参数→按门铃 */

        /* ---- 工作层：非阻塞推进 ---- */
        meas_task();                               /* 九点序贯测量状态机 */

        /* ---- 连锁规则：事件→请求（系统全部"逻辑"就这几行，一眼看尽） ---- */
        if (g_flag_dds_changed) {                  /* 参数变了 ? 上报+刷屏 */
            g_flag_dds_changed  = 0u;
            g_flag_report_state = 1u;
            g_flag_lcd_refresh  = 1u;
        }
        if (g_flag_meas_done) {                    /* 测完 ? 要报告；连续模式再续一轮 */
            g_flag_meas_done   = 0u;
            g_flag_meas_report = 1u;
            if (g_flag_meas_loop) g_flag_meas_start = 1u;
        }

        /* ---- 输出层：有请求才执行，用完即清 ---- */
        if (g_flag_report_state) {
            g_flag_report_state = 0u;
            ui_report_state();                     /* 串口三行状态 */
        }
        if (g_flag_lcd_refresh) {
            g_flag_lcd_refresh = 0u;
            ui_lcd_refresh();                      /* 刷LCD */
        }
        if (g_flag_meas_report) {
            g_flag_meas_report = 0u;
            ui_report_meas(s_meas_re1, s_meas_im1, s_meas_re2, s_meas_im2,
                        9u, s_meas_n, (unsigned long)g_fund_hz, dft_get_fs_hz());
        }
    }
    return 0;                                 
}
