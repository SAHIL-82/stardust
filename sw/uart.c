// UART driver. The addresses match rtl/uart.sv and Spike's built-in 16550 UART.

#include "uart.h"

#include <stdint.h>

#define UART_TX     (*(volatile uint8_t *)0x10000000)
#define UART_STATUS (*(volatile uint8_t *)0x10000005)
#define TX_READY    0x20   // status bit 5: ready for the next byte

void uart_putc(char c)
{
    while (!(UART_STATUS & TX_READY))
        ;
    UART_TX = (uint8_t)c;
}

void uart_puts(const char *s)
{
    while (*s)
        uart_putc(*s++);
}
