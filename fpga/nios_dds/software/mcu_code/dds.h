/* ============================================================================
 * dds.h  —— DDS 模块对外接口
 *   寄存器层：static inline 函数，直接住头文件（薄，无函数调用开销）
 *   模型层  ：只放声明，实体在 dds.c（影子状态 + 脏标志，全工程唯一一份）
 * ========================================================================== */
#ifndef DDS_H_
#define DDS_H_

/* 头文件自包含三件套：自己用到什么就 include 什么，不指望包含者代劳 */
#include "system.h"            /* DDS_AVALON_0_BASE */
#include "io.h"                /* IOWR */
#include "alt_types.h"         /* alt_u32 */

/* ==================== 全局常量（模型层/命令层/按键层共用） ==================== */
#define DDS_FREQ_MAX_HZ   5000000UL   /* 频率上限 5MHz */
#define DDS_AMP_MAX_PCT   100u        /* 幅度上限 100% */
#define DDS_WAVE_COUNT    4u          /* 波形种数：必须与 dds.c 里 wave_table 的行数一致 */

/* ==================== 寄存器层（与 dds_avalon.v 的 localparam 逐行对齐！） ====================
 * RTL 真表：ADDR_EN=0  ADDR_PHASE_CLEAR=1  ADDR_FWORD=2  ADDR_PWORD=3  ADDR_WSEL=4  ADDR_GAIN=5
 * 【约定】以后改 RTL 的地址表，必须同步改这里，两边注释互相引用 */
#define DDS_REG_EN           0u    /* 偏移0：bit0=输出使能 */
#define DDS_REG_PHASE_CLEAR  1u    /* 偏移1：写1产生一拍相位清零脉冲（RTL自动回0，无需再写0） */
#define DDS_REG_FREQ         2u    /* 偏移2：32 位频率控制字 FTW */
#define DDS_REG_PHASE        3u    /* 偏移3：32 位相位字（本应用暂不用，保留） */
#define DDS_REG_WAVE         4u    /* 偏移4：波形选择 [1:0] */
#define DDS_REG_GAIN         5u    /* 偏移5：增益 [7:0] */

/**
 * @brief  频率(Hz) → 频率控制字 FTW 换算
 * @param  freq_hz : 目标输出频率
 * @return 32 位 FTW
 * @note   FTW = round(f × 2^32 / 50MHz)。
 *         全程 64 位无符号整数运算：4294967296ULL 带 ULL 后缀不会溢出，
 *         也避免引入浮点库（省程序空间）。+25000000 是四舍五入（除数的一半）。
 */
static inline alt_u32 dds_freq_to_ftw(unsigned long freq_hz)
{
    return (alt_u32)(((unsigned long long)freq_hz * 4294967296ULL + 25000000ULL) / 50000000ULL);
}

/** @brief 写频率寄存器（内部自动完成 FTW 换算） @param freq_hz : 频率(Hz) */
static inline void dds_hw_set_freq(unsigned long freq_hz)
{
    IOWR(DDS_AVALON_0_BASE, DDS_REG_FREQ, dds_freq_to_ftw(freq_hz));
}

/** @brief 写波形寄存器 @param wave_sel : 波形编码 0~3 */
static inline void dds_hw_set_wave(unsigned int wave_sel)
{
    IOWR(DDS_AVALON_0_BASE, DDS_REG_WAVE, wave_sel);
}

/** @brief 写增益寄存器 @param amp_pct : 幅度百分比 0~100（内部换算成 0~255，四舍五入） */
static inline void dds_hw_set_amp(unsigned int amp_pct)
{
    IOWR(DDS_AVALON_0_BASE, DDS_REG_GAIN, (amp_pct * 255u + 50u) / 100u);
}

/** @brief 打开 DDS 输出使能（往 EN 寄存器 bit0 写 1） */
static inline void dds_hw_enable(void)
{
    IOWR(DDS_AVALON_0_BASE, DDS_REG_EN, 1u);
}

/** @brief 相位清零：写1即可，RTL 内部自动产生一拍脉冲并回0 */
static inline void dds_hw_phase_clear(void)
{
    IOWR(DDS_AVALON_0_BASE, DDS_REG_PHASE_CLEAR, 1u);
}

/* ==================== 模型层 API（实体在 dds.c，这里只声明不定义） ==================== */

/** 信号参数影子：因为硬件寄存器只写不读，软件必须自己留一份“当前值”作为唯一真相 */
typedef struct {
    unsigned int  wave_sel;   /* 波形编码 0~3 */
    unsigned long freq_hz;    /* 频率，单位 Hz */
    unsigned int  amp_pct;    /* 幅度，0~100 表示 0%~100% */
} dds_state_t;

void        dds_init(void);                        /* 上电初始化：默认参数下推硬件 */
void        dds_apply_wave(unsigned int wave_sel); /* 改波形：更新影子→写硬件→置脏 */
void        dds_apply_freq(unsigned long freq_hz); /* 改频率：同上 */
void        dds_apply_amp (unsigned int  amp_pct); /* 改幅度：同上 */
dds_state_t dds_get_state(void);                   /* 读影子（返回副本，外界改不到真身） */
const char *dds_wave_name(unsigned int wave_sel);  /* 编码 → 名字（显示/上报用） */
int         dds_wave_lookup(const char *name, unsigned int *wave_sel_out); /* 名字 → 编码（命令解析用） */

#endif /* DDS_H_ */
