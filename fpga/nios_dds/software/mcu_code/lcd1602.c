/* ============================================================================
 * lcd1602.c  —— LCD1602（HD44780 控制器）底层驱动
 * 硬件前提：
 *   Qsys 两个输出 PIO：lcd_data_pio(8位=D7~D0)、lcd_ctrl_pio(2位：bit0=RS bit1=EN)；
 *   顶层 Verilog 里 LCD_RW 接地（只写模式，不读忙标志，全程靠延时保证时序）、
 *   LCD_ON / LCD_BLON 拉高。
 * ========================================================================== */
#include "lcd1602.h"
#include "system.h"            /* LCD_DATA_PIO_BASE / LCD_CTRL_PIO_BASE */
#include "io.h"                /* IOWR */
#include <unistd.h>            /* usleep（HAL 校准忙等，不需要定时器外设） */

#define LCD_RS_BIT   0x1u      /* ctrl_pio bit0 = RS（0=命令 1=数据） */
#define LCD_EN_BIT   0x2u      /* ctrl_pio bit1 = EN（下降沿锁存） */

/**
 * @brief  向 LCD 写一个字节（私有底层，static 只服务本文件）
 * @param  is_data : 1=写的是显示数据(字符)  0=写的是命令
 * @param  byte    : 待写的字节
 * @return 无
 * @note   时序：数据上总线 → RS 就位 → EN 拉高保持 → EN 拉低锁存 → 等命令执行完。
 *         EN 脉宽要求 ≥450ns，普通命令执行 <40us，这里用 usleep 留足裕量。
 */
static void lcd_write(int is_data, unsigned char byte)
{
    unsigned int ctrl = is_data ? LCD_RS_BIT : 0u;   /* 先定 RS 电平，EN 保持 0 */

    IOWR(LCD_DATALINE_BASE, 0, byte);                /* 1. 数据放上 8 位总线 */
    IOWR(LCD_CTRLINE_BASE, 0, ctrl);                /* 2. RS 就位（EN=0） */
    usleep(2);                                       /*    建立时间 */
    IOWR(LCD_CTRLINE_BASE, 0, ctrl | LCD_EN_BIT);   /* 3. EN 拉高 */
    usleep(2);                                       /*    保持 ≥450ns */
    IOWR(LCD_CTRLINE_BASE, 0, ctrl);                /* 4. EN 拉低：下降沿把数据锁进 LCD */
    usleep(50);                                      /* 5. 等 LCD 内部执行完（>40us） */
}

/**
 * @brief  LCD1602 上电初始化（HD44780 手册规定的固定序列，照抄即可）
 */
void lcd_init(void)
{
    usleep(20000);              /* 等 LCD 内部上电复位（要求 ≥15ms） */
    lcd_write(0, 0x38u);        /* 功能设置：8 位总线、2 行显示、5x8 点阵 */
    usleep(5000);
    lcd_write(0, 0x38u);        /* 再发一次 0x38（手册要求的重复） */
    usleep(200);
    lcd_write(0, 0x0Cu);        /* 显示开关：开显示、关光标、不闪烁 */
    lcd_write(0, 0x01u);        /* 清屏（这是慢命令，需 ≥1.52ms） */
    usleep(2000);
    lcd_write(0, 0x06u);        /* 输入方式：写完地址自动 +1，画面不滚动 */
}

/**
 * @brief  写满一整行（16 字符）
 * @param  row  : 0=第一行  1=第二行
 * @param  text : 要显示的内容；不足 16 字符用空格补齐（防止旧字符残留）
 */
void lcd_print_line(int row, const char *text)
{
    int i = 0;
    lcd_write(0, row ? 0xC0u : 0x80u);        /* 定位光标：上行首地址0x80，下行0xC0 */
    while (i < 16 && text[i] != '\0') {       /* 先写实有字符 */
        lcd_write(1, (unsigned char)text[i]);
        i++;
    }
    while (i < 16) {                          /* 剩余位置补空格 */
        lcd_write(1, ' ');
        i++;
    }
}
