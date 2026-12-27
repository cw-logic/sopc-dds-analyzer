/* ============================================================================
 * dds.c  —— DDS 模型层：影子状态 + 脏标志 + 波形词汇表
 * 设计要点：
 *   1. st / wave_table 都是 static —— 私有财产，只有本文件能碰；
 *   2. 外界只能通过 dds_apply_* / dds_get_stat；
 *   3. 三条 apply 通道（串口、按键）都汇到同一个影子，保证“唯一真相”。
 * ========================================================================== */
#include "dds.h"               /* 本模块的对外声明 + 寄存器层 */
#include <string.h>            /* strcmp */

/* ---------- 波形词汇表：协议名字 ↔ 硬件编码 ----------
 * 【重要】code 必须与你 dds_core 里 wave_sel 的编码顺序一致，不一致就改这里！ */
typedef struct {
    const char  *name;        /* 串口协议和 LCD 显示用的名字（全大写） */
    unsigned int code;        /* 写进 DDS_REG_WAVE 寄存器的编码 */
} wave_map_t;

static const wave_map_t wave_table[] = {
    { "SINE",     0 },        /* 正弦波 */
    { "SQUARE",   1 },        /* 方波 */
    { "TRIANGLE", 2 },        /* 三角波 */
    { "SAWTOOTH", 3 },        /* 锯齿波 */
};

/* ---------- 模块私有变量（static：别处的代码看不见、改不了） ---------- */
static dds_state_t st    = { 0u, 1000UL, 100u };  /* 影子：上电默认 SINE / 1kHz / 100% */
/**
 * @brief  上电初始化：把默认参数一次性下推到 DDS 硬件
 */
void dds_init(void)
{
    dds_hw_set_wave(st.wave_sel);   /* 默认波形 → 寄存器 */
    dds_hw_set_freq(st.freq_hz);    /* 默认频率 → 寄存器（自动换算 FTW） */
    dds_hw_set_amp (st.amp_pct);    /* 默认幅度 → 寄存器（自动换算 0~255） */
    dds_hw_enable();                /* 打开输出使能 */
}

/**
 * @brief  应用新波形（三条固定动作：更新影子 → 写硬件 → 置脏）
 * @param  wave_sel : 波形编码 0~3，越界直接丢弃（防御式编程）
 */
void dds_apply_wave(unsigned int wave_sel)
{
    if (wave_sel >= DDS_WAVE_COUNT) return;  /* 非法编码不动作 */
    st.wave_sel = wave_sel;                  /* 1. 更新影子 */
    dds_hw_set_wave(wave_sel);               /* 2. 写硬件 */
}

/**
 * @brief  应用新频率
 * @param  freq_hz : 频率(Hz)，超上限自动钳位到上限
 */
void dds_apply_freq(unsigned long freq_hz)
{
    if (freq_hz > DDS_FREQ_MAX_HZ) freq_hz = DDS_FREQ_MAX_HZ; /* 钳位保护 */
    st.freq_hz = freq_hz;
    dds_hw_set_freq(freq_hz);
}

/**
 * @brief  应用新幅度
 * @param  amp_pct : 幅度百分比 0~100，超上限自动钳位
 */
void dds_apply_amp(unsigned int amp_pct)
{
    if (amp_pct > DDS_AMP_MAX_PCT) amp_pct = DDS_AMP_MAX_PCT; /* 钳位保护 */
    st.amp_pct = amp_pct;
    dds_hw_set_amp(amp_pct);
}

/**
 * @brief  读取当前影子状态
 * @return dds_state_t 副本（外界拿到的是复印件，改不坏真身）
 */
dds_state_t dds_get_state(void)
{
    return st;
}

/**
 * @brief  波形编码 → 波形名字
 * @param  wave_sel : 编码 0~3
 * @return 名字字符串；编码非法返回 "?"
 */
const char *dds_wave_name(unsigned int wave_sel)
{
    unsigned int i;
    for (i = 0; i < DDS_WAVE_COUNT; i++) {
        if (wave_table[i].code == wave_sel) return wave_table[i].name;
    }
    return "?";
}

/**
 * @brief  波形名字 → 波形编码（串口命令解析用，全大写精确匹配）
 * @param  name         : 输入名字，如 "SINE"
 * @param  wave_sel_out : 匹配成功时，编码写到这里
 * @return 1=认识  0=不认识
 */
int dds_wave_lookup(const char *name, unsigned int *wave_sel_out)
{
    unsigned int i;
    for (i = 0; i < DDS_WAVE_COUNT; i++) {
        if (strcmp(wave_table[i].name, name) == 0) {
            *wave_sel_out = wave_table[i].code;
            return 1;
        }
    }
    return 0;
}
