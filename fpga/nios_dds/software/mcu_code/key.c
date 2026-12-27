/* ============================================================================
 * key.c —— 板载4按键输入模块（输入层：只产生事件，不指挥输出）
 * 重构点：不再include ui.h、不再直呼ui_request_refresh()——
 *         按键只负责"改参数/改选项+按门铃"，何时刷屏上报由main.c决定。
 * 键位：KEY3=切选中项  KEY2=加  KEY1=减  KEY0=频率步进换挡
 * ========================================================================== */
#include "key.h"
#include "dds.h"               /* dds_apply_* / dds_get_state / 上限宏 */
#include "app.h"               /* 门铃：g_flag_dds_changed / g_flag_lcd_refresh */
#include "system.h"            /* KEY_BASE */
#include "io.h"                /* IORD / IOWR */

#define KEY_EDGE_REG   3u      /* PIO寄存器偏移：3=边沿捕获（写1清零W1C） */

#define KEY3_BIT       0x8u    /* bit3=KEY3：切换选中项 */
#define KEY2_BIT       0x4u    /* bit2=KEY2：加 */
#define KEY1_BIT       0x2u    /* bit1=KEY1：减 */
#define KEY0_BIT       0x1u    /* bit0=KEY0：步进换挡 */

static const unsigned long step_tab[] = { 1, 10, 100, 1000, 10000, 100000 }; /* 频率步进表(Hz) */
#define STEP_COUNT   (sizeof(step_tab) / sizeof(step_tab[0]))                /* 档位数自动算 */

static int          sel      = 0;   /* 当前选中项：0=频率 1=波形 2=幅度 */
static unsigned int step_idx = 3;   /* 当前步进档位，默认1kHz */

int keys_get_sel(void)
{
    return sel;                     /* ui刷屏时要显示SEL:xxx */
}

/**
 * @brief  对选中项做一次+/-调整（私有：纯"改参数"，不碰任何标志）
 * @param  dir : +1加 / -1减
 */
static void keys_adjust(int dir)
{
    dds_state_t now = dds_get_state();                    /* 拿影子副本 */

    if (sel == 0) {                                       /* ---- 频率 ---- */
        long freq = (long)now.freq_hz + (long)dir * (long)step_tab[step_idx];
        if (freq < 0)                     freq = 0;                     /* 下限钳位 */
        if (freq > (long)DDS_FREQ_MAX_HZ) freq = (long)DDS_FREQ_MAX_HZ;/* 上限钳位 */
        dds_apply_freq((unsigned long)freq);              /* 影子+硬件 */
    } else if (sel == 1) {                                /* ---- 波形：循环切换 ---- */
        int wave = (int)now.wave_sel + dir;
        if (wave < 0)                    wave = (int)DDS_WAVE_COUNT - 1; /* 左越界回卷 */
        if (wave >= (int)DDS_WAVE_COUNT) wave = 0;                       /* 右越界回卷 */
        dds_apply_wave((unsigned int)wave);
    } else {                                              /* ---- 幅度：一次1% ---- */
        int amp = (int)now.amp_pct + dir;
        if (amp < 0)                    amp = 0;
        if (amp > (int)DDS_AMP_MAX_PCT) amp = (int)DDS_AMP_MAX_PCT;
        dds_apply_amp((unsigned int)amp);
    }
}

/**
 * @brief  按键轮询（非阻塞）：读边沿捕获→改参数→按对应门铃
 */
void keys_poll(void)
{
    unsigned int edges = IORD(KEY_BASE, KEY_EDGE_REG);    /* ①读边沿捕获 */
    IOWR(KEY_BASE, KEY_EDGE_REG, 0xFu);                   /* ②写1清零，为下次捕获让路 */
    if (edges == 0) return;                               /* 没有事件立刻返回 */

    if (edges & KEY3_BIT) {                               /* KEY3：切选中项 */
        sel = (sel + 1) % 3;                              /* FRQ→WAV→AMP循环 */
        g_flag_lcd_refresh = 1u;                          /* 只按"刷屏"铃：参数没变不上报串口 */
    }
    if (edges & KEY2_BIT) { keys_adjust(+1); g_flag_dds_changed = 1u; } /* 改了参数→按"参数变了"铃 */
    if (edges & KEY1_BIT) { keys_adjust(-1); g_flag_dds_changed = 1u; } /* 同上 */
    if (edges & KEY0_BIT) {                               /* KEY0：换步进档（不显示，不按铃） */
        step_idx = (step_idx + 1u) % STEP_COUNT;
    }
}
