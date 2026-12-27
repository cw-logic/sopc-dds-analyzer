/* ============================================================================
 * ui.h —— 统一输出模块对外接口
 * 重构点：ui不再自己决定"该不该刷"（ui_sync/ui_request_refresh废除），
 *         只提供三个无条件执行的输出动作，何时调用由main.c的标志位决定。
 * ========================================================================== */
#ifndef UI_H_
#define UI_H_

void ui_report_state(void);   /* 串口上报 STATE:OK! + WAVE/FREQ/AMP 三行 */
void ui_lcd_refresh(void);    /* 刷新LCD两行 */
void ui_report_meas(const long *re1, const long *im1, const long *re2, const long *im2,
                    unsigned int order_num, unsigned int n_samples,
                    unsigned long fund_hz, double fs_hz);
#endif /* UI_H_ */
