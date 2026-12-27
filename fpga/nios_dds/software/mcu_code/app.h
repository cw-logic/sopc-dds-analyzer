/* ============================================================================
 * app.h —— 应用层全局标志（门铃总面板）+ 跨模块共享参数
 * 四条规矩：
 *   1. 标志只表示"该干某事了"，不携带数据；数据走各模块自己的缓冲；
 *   2. 生产者只置1，唯一消费者只清0（谁按铃谁不摘铃）；
 *   3. 全部volatile：现在是轮询，将来任何一个改成中断置位都不用返工；
 *   4. 驱动层（uart/lcd1602/dds寄存器层/dft）禁止include本文件——标志只活在应用层。
 * ========================================================================== */
#ifndef APP_H_
#define APP_H_

/* ---- DDS参数事件（生产者：cmd.c/key.c） ---- */
extern volatile unsigned char g_flag_dds_changed;  /* DDS参数变过→main连锁出"上报+刷屏" */

/* ---- 输出请求（生产者：main连锁/key.c；消费者：main输出层） ---- */
extern volatile unsigned char g_flag_report_state; /* 请求串口上报STATE:OK!+三行参数 */
extern volatile unsigned char g_flag_lcd_refresh;  /* 请求刷新LCD */

/* ---- 谐波测量（生产者：cmd.c；消费者：meas_task/main） ---- */
extern volatile unsigned char g_flag_meas_start;   /* 请求启动一轮1~9次谐波测量 */
extern volatile unsigned char g_flag_meas_done;    /* 一轮九点收齐（meas_task按铃） */
extern volatile unsigned char g_flag_meas_report;  /* 请求把测量结果发串口 */
extern volatile unsigned char g_flag_meas_loop;    /* 连续测量模式开关：1=测完自动再来 */

/* ---- 共享参数（带数据所以不是标志；只在主循环单线程里访问） ---- */
extern unsigned long g_fund_hz;                    /* 谐波分析基波频率（FUND命令改，meas_task用） */
extern volatile unsigned long g_meas_target_n;    /* 期望DFT点数：N命令设置，吸附整周期 */
#endif /* APP_H_ */
