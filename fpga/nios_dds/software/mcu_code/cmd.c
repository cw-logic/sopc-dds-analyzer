/* ============================================================================
 * cmd.c —— 串口命令解析模块（输入层/翻译层）
 * 重构点：
 *   1. 命令层只按门铃；
 *   2. 应答分工：非法命令本层立刻回STATE:ERR!；命令确认（ADC:RUN!等）本层回；
 *      参数生效后的统一状态上报由main连锁ui完成（串口/按键两条通道共用一个出口）。
 * 协议：WAVE:SINE / FREQ:1000 / AMP:100 / FUND:1000 / ADC:ONCE|START|STOP
 * ========================================================================== */
#include "cmd.h"
#include "uart.h"              /* uart_trygetc / uart_puts */
#include "dds.h"               /* dds_apply_* / dds_wave_lookup / 上限宏 */
#include "app.h"               /* 门铃 + g_fund_hz */
#include <string.h>            /* strchr / strcmp */

#define CMD_LINE_MAX    32u    /* 一行命令最大长度（含'\0'） */
#define CMD_FUND_MIN_HZ 1UL    /* 基波下限 */
#define CMD_FUND_MAX_HZ 100000UL /* 基波上限 */

/**
 * @brief  严格解析十进制无符号整数（全数字才合法）
 */
static int parse_uint(const char *str, unsigned long max, unsigned long *out)
{
    unsigned long value = 0;
    if (*str == '\0') return 0;                           /* 空串非法 */
    while (*str) {
        if (*str < '0' || *str > '9') return 0;           /* 混入非数字→非法 */
        value = value * 10 + (unsigned long)(*str - '0'); /* 十进制累加 */
        if (value > max) return 0;                        /* 超限→非法 */
        str++;
    }
    *out = value;
    return 1;
}

/** @brief WAVE命令：名字→编码→应用→按铃 */
static int set_wave(const char *value)
{
    unsigned int wave_sel;
    if (!dds_wave_lookup(value, &wave_sel)) return 0;     /* 词汇表不认识→失败 */
    dds_apply_wave(wave_sel);                             /* 影子+硬件 */
    g_flag_dds_changed = 1u;                              /* 按"参数变了"铃 */
    return 1;
}

/** @brief FREQ命令：数字→应用→按铃 */
static int set_freq(const char *value)
{
    unsigned long freq_hz;
    if (!parse_uint(value, DDS_FREQ_MAX_HZ, &freq_hz)) return 0;
    dds_apply_freq(freq_hz);
    g_flag_dds_changed = 1u;
    return 1;
}

/** @brief AMP命令：数字→应用→按铃 */
static int set_amp(const char *value)
{
    unsigned long amp_pct;
    if (!parse_uint(value, DDS_AMP_MAX_PCT, &amp_pct)) return 0;
    dds_apply_amp((unsigned int)amp_pct);
    g_flag_dds_changed = 1u;
    return 1;
}

/** @brief FUND命令：设定谐波分析基波频率（只写共享参数，不碰DDS，立即应答） */
static int set_fund(const char *value)
{
    unsigned long fund_hz;
    if (!parse_uint(value, CMD_FUND_MAX_HZ, &fund_hz)) return 0; /* 非数字或超上限 */
    if (fund_hz < CMD_FUND_MIN_HZ) return 0;                     /* 低于下限 */
    g_fund_hz = fund_hz;                                         /* 写共享参数，meas_task下轮用 */
    uart_puts("FUND:OK!\r\n");                                   /* 命令确认本层直接回 */
    return 1;
}

/** @brief ADC命令：只按门铃/拨模式开关，绝不在这里做测量 */
static int set_adc(const char *value)
{
    if (strcmp(value, "ONCE") == 0) {                     /* 单次测量 */
        g_flag_meas_loop  = 0u;                           /* 关连续模式 */
        g_flag_meas_start = 1u;                           /* 按一次"开测"铃 */
        uart_puts("ADC:ONCE!\r\n");
        return 1;
    }
    if (strcmp(value, "START") == 0) {                    /* 连续测量 */
        g_flag_meas_loop  = 1u;                           /* 开连续模式：测完main自动续铃 */
        g_flag_meas_start = 1u;                           /* 先按响第一轮 */
        uart_puts("ADC:RUN!\r\n");
        return 1;
    }
    if (strcmp(value, "STOP") == 0) {                     /* 停止 */
        g_flag_meas_loop  = 0u;                           /* 只关模式开关：在跑的一轮跑完自然停 */
        uart_puts("ADC:STOP!\r\n");
        return 1;
    }
    return 0;                                             /* 值不认识 */
}

/** @brief 键名分发表 */
static int cmd_dispatch(const char *key, const char *value)
{
    if (strcmp(key, "WAVE") == 0) return set_wave(value);
    if (strcmp(key, "FREQ") == 0) return set_freq(value);
    if (strcmp(key, "AMP")  == 0) return set_amp(value);
    if (strcmp(key, "FUND") == 0) return set_fund(value);
    if (strcmp(key, "ADC")  == 0) return set_adc(value);
    return 0;                                             /* 键名不认识 */
}

/** @brief 处理一整行"KEY:VALUE"：失败立刻回ERR，成功的回报走各自出口 */
static void cmd_process_line(char *line)
{
    char *sep = strchr(line, ':');                        /* 找分隔冒号 */
    int   ok  = 0;
    if (sep != 0) {
        *sep = '\0';                                      /* 原地切一刀：前键名后值 */
        ok  = cmd_dispatch(line, sep + 1);
    }
    if (!ok) uart_puts("STATE:ERR!\r\n");                 /* 统一错误应答 */
}

void cmd_init(void)
{
    uart_puts("DDS REMOTE READY\r\n");                    /* 开机横幅=串口链路通 */
}

void cmd_poll_uart(void)
{
    static char         line_buf[CMD_LINE_MAX];           /* 行缓冲 */
    static unsigned int line_len = 0;                     /* 已收字符数 */
    int ch;

    while ((ch = uart_trygetc()) >= 0) {                  /* FIFO有字节就收，空了立刻退 */
        if (ch == '\r' || ch == '\n') {                   /* 行结束符 */
            if (line_len > 0) {
                line_buf[line_len] = '\0';                /* 封口成字符串 */
                cmd_process_line(line_buf);               /* 交给解析器 */
                line_len = 0;                             /* 备战下一行 */
            }
        } else if (line_len < CMD_LINE_MAX - 1u) {
            line_buf[line_len++] = (char)ch;              /* 普通字符入缓冲 */
        } else {
            line_len = 0;                                 /* 超长整行丢弃防溢出 */
        }
    }
}
