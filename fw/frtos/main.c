/* serial-test FreeRTOS application.
 * Two tasks: a "blink" heartbeat printing a tick counter, and a worker that
 * periodically peek/pokes DDR (through the 2x serial link pair + DDR3 MIG on
 * hardware; AXI RAM model in simulation) and reports mismatches over UART.
 * Heap and task stacks: DDR (heap_4 array placed in the .freertos_heap section).
 */
#include <stdint.h>
#include "FreeRTOS.h"
#include "task.h"

#define UART_BASE   0x60010000u
#define UART_THR    (*(volatile uint32_t *)(UART_BASE + 0x00))
#define UART_RBR    (*(volatile uint32_t *)(UART_BASE + 0x00))
#define UART_LSR    (*(volatile uint32_t *)(UART_BASE + 0x08))

#define DDR_TEST_BASE   0x40040000u   /* past the 64KB heap: TCBs/stacks live at 0x40000000+ */
#define TEST_WORDS      1024

void uart_putc(char c);
void uart_puts(const char *s);

void vAssertCalled(const char *file, int line)
{
    (void) file; (void) line;
    uart_puts("\nASSERT!\n");
    for (;;) { __asm__ volatile ("wfi"); }
}

void vApplicationMallocFailedHook(void)
{
    uart_puts("\nMALLOC FAIL\n");
    for (;;) { __asm__ volatile ("wfi"); }
}

void vApplicationStackOverflowHook(TaskHandle_t xTask, char *pcTaskName)
{
    (void) xTask;
    uart_puts("\nSTACK OVFL: ");
    uart_puts(pcTaskName);
    uart_puts("\n");
    for (;;) { __asm__ volatile ("wfi"); }
}

void uart_putc(char c)
{
    while (!(UART_LSR & 0x20)) { }
    UART_THR = (uint8_t) c;
}

void uart_puts(const char *s)
{
    while (*s) {
        if (*s == '\n') uart_putc('\r');
        uart_putc(*s++);
    }
}

static void uart_puthex(uint32_t v)
{
    static const char h[] = "0123456789abcdef";
    for (int i = 28; i >= 0; i -= 4) uart_putc(h[(v >> i) & 0xF]);
}

/* heap_4 needs configTOTAL_HEAP_SIZE bytes; place in DDR */
__attribute__((section(".freertos_heap"), aligned(16)))
uint8_t ucHeap[configTOTAL_HEAP_SIZE];

/* stdio scaffolding removed; use UART primitives */

static uint32_t rng_state = 0xdeadbeef;
static uint32_t rng(void)
{
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 17;
    rng_state ^= rng_state << 5;
    return rng_state;
}

static void heartbeat_task(void *arg)
{
    TickType_t last = xTaskGetTickCount();
    uint32_t n = 0;
    (void) arg;
    for (;;) {
#ifdef SIM_FAST
        vTaskDelayUntil(&last, pdMS_TO_TICKS(25));
#else
        vTaskDelayUntil(&last, pdMS_TO_TICKS(500));
#endif
        uart_puts("[tick ");
        uart_puthex(n++);
        uart_puts("]\n");
    }
}

static void ddr_task(void *arg)
{
    volatile uint32_t *p = (volatile uint32_t *)DDR_TEST_BASE;
    static uint32_t expect[TEST_WORDS];
    uint32_t errors = 0, rounds = 0;
    (void) arg;

    uart_puts("DDR test start\n");
    for (;;) {
        for (int i = 0; i < TEST_WORDS; i++) {
            expect[i] = rng();
            p[i] = expect[i];
        }
        for (int i = 0; i < TEST_WORDS; i++)
            if (p[i] != expect[i]) errors++;

        uart_puts("[ddr round ");
        uart_puthex(rounds);
        uart_puts(" err=");
        uart_puthex(errors);
        uart_puts("]\n");
        rounds++;
#ifdef SIM_FAST
        vTaskDelay(pdMS_TO_TICKS(50));
#else
        vTaskDelay(pdMS_TO_TICKS(1000));
#endif
    }
}

/* called by the port with context saved; print mcause/mepc and park */
void freertos_risc_v_application_exception_handler(void)
{
    uint32_t mcause, mepc, mtval;
    __asm__ volatile ("csrr %0, mcause" : "=r"(mcause));
    __asm__ volatile ("csrr %0, mepc"   : "=r"(mepc));
    __asm__ volatile ("csrr %0, mtval"  : "=r"(mtval));
    uart_puts("EXC cause=");
    uart_puthex(mcause);
    uart_puts(" epc=");
    uart_puthex(mepc);
    uart_puts(" tval=");
    uart_puthex(mtval);
    uart_puts("\n");
    for (;;) { __asm__ volatile ("wfi"); }
}

/* ---------------- UART RX: IRQ-driven ring buffer ----------------
 * The UART raises the machine-external interrupt while a byte is pending.
 * The port's trap handler calls this with context saved; drain RBR into a
 * small ring (single producer = handler, single consumer = console task).
 * Reading RBR deasserts the interrupt.
 */
#define RXBUF_SZ 64
static volatile uint8_t  rxbuf[RXBUF_SZ];
static volatile uint32_t rx_w = 0, rx_r = 0;

void freertos_risc_v_application_interrupt_handler(void)
{
    uint32_t mcause;
    __asm__ volatile ("csrr %0, mcause" : "=r"(mcause));
    if (mcause == 0x8000000Bu) {                 /* machine external: UART rx */
        while (UART_LSR & 0x01) {
            uint32_t next = (rx_w + 1) % RXBUF_SZ;
            if (next == rx_r) break;             /* ring full: drop byte */
            rxbuf[rx_w] = (uint8_t)(UART_RBR & 0xff);
            rx_w = next;
        }
    }
}

static int uart_getc(void)
{
    if (rx_r == rx_w) return -1;
    uint8_t c = rxbuf[rx_r];
    rx_r = (rx_r + 1) % RXBUF_SZ;
    return c;
}

/* ---------------- interactive console ----------------
 * Echoes received characters; commands (terminated by CR/LF):
 *   r <hexaddr>            read 32-bit word
 *   w <hexaddr> <hexval>   write 32-bit word
 * Addresses are taken as-is: only poke mapped regions (DDR 0x4000_0000+,
 * scratch 0x6005_0000+, UART/CLINT registers). A bad address traps.
 */
static int hexval(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static const char *parse_hex(const char *s, uint32_t *out)
{
    uint32_t v = 0;
    int n = 0;
    while (*s == ' ') s++;
    while (hexval(*s) >= 0) {
        v = (v << 4) | (uint32_t) hexval(*s++);
        n++;
    }
    if (n == 0 || n > 8) return 0;
    while (*s == ' ') s++;
    *out = v;
    return s;
}

static void console_task(void *arg)
{
    static char line[40];
    int len = 0;
    (void) arg;

    uart_puts("console ready: r <hexaddr> | w <hexaddr> <hexval>\n");
    uart_puts("> ");
    for (;;) {
        int ic = uart_getc();
        if (ic < 0) { vTaskDelay(pdMS_TO_TICKS(2)); continue; }
        char c = (char) ic;

        if (c == '\r' || c == '\n') {
            if (len == 0) continue;           /* ignore empty / CR-LF pairs */
            uart_puts("\n");
            line[len] = 0;

            const char *p = line;
            while (*p == ' ') p++;
            uint32_t addr = 0, val = 0;
            if (*p == 'r' && (p[1] == ' ' || p[1] == 0)) {
                if ((p = parse_hex(p + 1, &addr)) != 0 && *p == 0) {
                    uart_puthex(*(volatile uint32_t *) addr);
                    uart_puts("\n");
                } else {
                    uart_puts("usage: r <hexaddr>\n");
                }
            } else if (*p == 'w' && (p[1] == ' ' || p[1] == 0)) {
                if ((p = parse_hex(p + 1, &addr)) != 0 &&
                    (p = parse_hex(p, &val)) != 0 && *p == 0) {
                    *(volatile uint32_t *) addr = val;
                    uart_puts("ok\n");
                } else {
                    uart_puts("usage: w <hexaddr> <hexval>\n");
                }
            } else {
                uart_puts("?\n");
            }

            len = 0;
            uart_puts("> ");
        } else if (c == 0x08 || c == 0x7f) {
            if (len) { len--; uart_puts("\b \b"); }
        } else if (len < (int) sizeof(line) - 1 && c >= 0x20 && c < 0x7f) {
            line[len++] = c;
            uart_putc(c);
        }
    }
}

int main(void)
{
    extern void freertos_risc_v_trap_handler(void);
    __asm__ volatile ("csrw mtvec, %0" :: "r"(freertos_risc_v_trap_handler));
    uart_puts("\nserial-test FreeRTOS boot\n");
    xTaskCreate(heartbeat_task, "hb", 256, NULL, 2, NULL);
    xTaskCreate(ddr_task, "ddr", 512, NULL, 1, NULL);
    xTaskCreate(console_task, "con", 512, NULL, 2, NULL);
    uart_puts("scheduler start\n");
    vTaskStartScheduler();
    uart_puts("scheduler returned!\n");
    for (;;) { }
    return 0;
}
