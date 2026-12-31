// Prints one line over the UART.

#include "uart.h"

int main(void)
{
    uart_puts("Hello from stardust!\n");
    return 0;
}
