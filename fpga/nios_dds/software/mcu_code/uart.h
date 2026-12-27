/* ============================================================================
 * uart.h  —— UART 寄存器层驱动（全部 static inline，无 uart.c）
 * 配套硬件：Qsys 中的 uart_avalon 组件（TXDATA/RXDATA/STATUS/CTRL/TXCOUNT/RXCOUNT）
 * ========================================================================== */
#ifndef UART_H_                 /* 头文件卫士：防止重复包含（注意：不要用 __UART_H，双下划线开头是编译器保留名） */
#define UART_H_

#include "system.h"            /* 提供 UART_AVALON_0_BASE（Qsys 实例的基地址宏） */
#include "io.h"                /* 提供 IORD / IOWR（Avalon 寄存器读写原语） */

/* ---------- 基地址：如果 system.h 里的宏名不一样，只需要改这一行 ---------- */
#define UART_BASE        UART_AVALON_0_BASE

/* ---------- 寄存器偏移（必须与 uart_avalon.v 的读写译码完全一致） ---------- */
#define UART_TXDATA      0u     /* 写：把字节压入发送 FIFO */
#define UART_RXDATA      1u     /* 读：看接收 FIFO 队头（纯查看，无弹出副作用） */
#define UART_STATUS      2u     /* 读：状态寄存器 */
#define UART_CTRL        3u     /* 写：控制寄存器 */
#define UART_TXCOUNT     4u     /* 读：发送 FIFO 已用字节数 */
#define UART_RXCOUNT     5u     /* 读：接收 FIFO 已用字节数 */

/* ---------- STATUS 状态位 ---------- */
#define ST_RX_EMPTY      (1u << 0)   /* bit0：接收 FIFO 空 */
#define ST_TX_FULL       (1u << 2)   /* bit2：发送 FIFO 满 */

/* ---------- CTRL 控制位 ---------- */
#define CTRL_POP         (1u << 0)   /* bit0：写 1 弹出接收 FIFO 队头 */

/**
 * @brief  发送一个字节（阻塞式：FIFO 满则原地等待）
 * @param  data : 待发送的字节
 * @return 无
 */
static inline void uart_putc(char data)
{
    while (IORD(UART_BASE, UART_STATUS) & ST_TX_FULL) { } /* 死等：直到发送 FIFO 非满 */
    IOWR(UART_BASE, UART_TXDATA, (unsigned char)data);    /* 字节写入发送 FIFO，硬件自动移位发出 */
}

/**
 * @brief  接收一个字节（阻塞式：没数据则死等）
 * @param  无
 * @return 收到的字节（0~255）
 */
static inline unsigned char uart_getc(void)
{
    unsigned char data;
    while (IORD(UART_BASE, UART_STATUS) & ST_RX_EMPTY) { } /* 死等：直到接收 FIFO 非空 */
    data = (unsigned char)(IORD(UART_BASE, UART_RXDATA) & 0xFF); /* 第一步：先读队头（& 是按位与！写成 && 会永远只回 01） */
    IOWR(UART_BASE, UART_CTRL, CTRL_POP);                /* 第二步：再弹出队头，让下一字节顶上来 */
    return data;
}

/**
 * @brief  尝试接收一个字节（非阻塞式：命令轮询专用）
 * @param  无
 * @return 有数据：返回 0~255；无数据：返回 -1
 */
static inline int uart_trygetc(void)
{
    int data;
    if (IORD(UART_BASE, UART_STATUS) & ST_RX_EMPTY) return -1; /* 没数据立刻返回，绝不等待 */
    data = IORD(UART_BASE, UART_RXDATA) & 0xFF;                /* 先读队头 */
    IOWR(UART_BASE, UART_CTRL, CTRL_POP);                      /* 再弹出队头 */
    return data;
}

/**
 * @brief  发送一个以 '\0' 结尾的字符串
 * @param  s : 字符串首地址（加 const，字符串常量如 "OK" 才能直接传入）
 * @return 无
 */
static inline void uart_puts(const char *s)
{
    while (*s) uart_putc(*s++);   /* 逐字符发送，遇到结尾 '\0' 停止 */
}

/**
 * @brief  无符号整数 → 十进制字符串（手写转换，替代 sprintf，省掉庞大的格式化库）
 * @param  buf   : 输出缓冲区，调用者保证至少 11 字节（32 位最大 4294967295 共 10 位 + '\0'）
 * @param  value : 待转换的数
 * @return 字符串长度（不含 '\0'）
 */
static inline int u32_to_str(char *buf, unsigned long value)
{
    char tmp[10];                                    /* 逆序暂存区：个位在前 */
    int  n = 0;                                      /* 数字位数计数 */
    int  i;
    if (value == 0) { buf[0] = '0'; buf[1] = '\0'; return 1; } /* 0 要特殊处理，否则循环不进 */
    while (value) {                                  /* 反复除 10 取余，得到逆序的各位数字 */
        tmp[n++] = (char)('0' + (value % 10));
        value /= 10;
    }
    for (i = 0; i < n; i++) buf[i] = tmp[n - 1 - i]; /* 翻转成正序写入输出缓冲 */
    buf[n] = '\0';
    return n;
}

/**
 * @brief  直接把无符号整数打印到串口（配合 uart_puts 拼出任意回复格式）
 * @param  value : 待打印的数
 * @return 无
 */
static inline void uart_put_u32(unsigned long value)
{
    char buf[11];
    u32_to_str(buf, value);
    uart_puts(buf);
}

#endif /* UART_H_ */
