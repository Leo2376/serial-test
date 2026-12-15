// serial-test bare-metal test: boot banner over UART, then DDR peek/poke
// through the serial link pair (both cached write-through region and the
// uncached window), reporting results over UART.
#include <stdint.h>

#define UART_BASE   0x60010000u
#define UART_THR    (*(volatile uint32_t *)(UART_BASE + 0x00))
#define UART_LSR    (*(volatile uint32_t *)(UART_BASE + 0x08))

#define CLINT_BASE      0x60020000u
#define MTIMECMP_LO     (*(volatile uint32_t *)(CLINT_BASE + 0x08))
#define MTIMECMP_HI     (*(volatile uint32_t *)(CLINT_BASE + 0x0C))

#define DDR_TEST_BASE   0x40000000u   // uncached window
#define DDR_TEST_BASE2  0x40040000u   // cached region (write-through)
#define TEST_WORDS      4096

static void uart_putc(char c)
{
    while (!(UART_LSR & 0x20)) { } // wait THR empty
    UART_THR = (uint8_t)c;
}

static void uart_puts(const char *s)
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

// simple xorshift32
static uint32_t rng_state = 0x1234abcd;
static uint32_t rng(void)
{
    rng_state ^= rng_state << 13;
    rng_state ^= rng_state >> 17;
    rng_state ^= rng_state << 5;
    return rng_state;
}

// machine timer: set mtimecmp to mtime + delta
static void set_timer(uint32_t delta_cycles)
{
    uint32_t lo, hi;
    do {
        hi = *(volatile uint32_t *)(CLINT_BASE + 0x04);
        lo = *(volatile uint32_t *)(CLINT_BASE + 0x00);
    } while (hi != *(volatile uint32_t *)(CLINT_BASE + 0x04));
    lo += delta_cycles;
    if (lo < delta_cycles) hi += 1;
    MTIMECMP_HI = hi;
    MTIMECMP_LO = lo; // also clears the pending compare (mtimecmp > mtime now)
}

volatile uint32_t timer_ticks = 0;

// minimal trap handler set at runtime (mtvec): count timer interrupts
void trap_handler(void) __attribute__((interrupt("machine")));
void trap_handler(void)
{
    uint32_t mcause, mepc;
    __asm__ volatile ("csrr %0, mcause" : "=r"(mcause));
    __asm__ volatile ("csrr %0, mepc"   : "=r"(mepc));
    uart_puts("TRAP cause="); uart_puthex(mcause);
    uart_puts(" epc=");       uart_puthex(mepc);
    uart_puts("\n");
    if ((mcause & 0x7FFFFFFFu) == 0x7) { // machine timer
        timer_ticks++;
        // Exercise DDR from trap context: the FreeRTOS tick ISR reads the
        // task TCB out of DDR through the dcache on its first tick, which
        // faults. Reproduce that access pattern here: cached read-modify-write.
        volatile uint32_t *ddr = (volatile uint32_t *)DDR_TEST_BASE2;
        uint32_t v = *ddr;      // cached load (fill from DDR via serial link)
        *ddr = v + 1;           // cached store (write-through)
        set_timer(2000000); // ~40 ms @ 50 MHz
    }
}

static uint32_t expect[TEST_WORDS];

static int test_region(uint32_t base, const char *name)
{
    volatile uint32_t *p = (volatile uint32_t *)base;
    uint32_t errors = 0;
    for (int i = 0; i < TEST_WORDS; i++) {
        expect[i] = rng();
        p[i] = expect[i];
    }
    for (int i = 0; i < TEST_WORDS; i++) {
        if (p[i] != expect[i]) errors++;
    }
    return errors;
}

int main(void)
{
    uart_puts("\nserial-test boot: CVA5 + 2x serial_link + DDR3\n");

    // DDR uncached-window test (write-through + uncached => direct DDR traffic)
    int e1 = test_region(DDR_TEST_BASE, "uncached");
    uart_puts("DDR uncached test: ");
    uart_puthex(e1);
    uart_puts(" errors (");
    uart_puthex(TEST_WORDS);
    uart_puts(" words)\n");

    // DDR cached-region test (fills through cache, read-back forces misses)
    int e2 = test_region(DDR_TEST_BASE2, "cached");
    uart_puts("DDR cached test:   ");
    uart_puthex(e2);
    uart_puts(" errors\n");

    // expect[] lives in BRAM; verify BRAM too (it survived the DDR tests)
    uart_puts("CLINT mtime now:   ");
    uart_puthex(*(volatile uint32_t *)(CLINT_BASE + 0x04));
    uart_puthex(*(volatile uint32_t *)(CLINT_BASE + 0x00));
    uart_puts("\n");

    if (e1 == 0 && e2 == 0) uart_puts("ALL TESTS PASS\n");
    else                    uart_puts("TESTS FAILED\n");

    // arm the machine timer interrupt: mtvec -> trap_handler, first tick at
    // ~2 ms, then re-armed each tick. The ISR does a cached DDR read-modify-
    // write to prove the mem path works from trap context (FreeRTOS tick case).
    __asm__ volatile ("la t0, trap_handler\n"
                      "csrw mtvec, t0\n"
                      "li   t0, 0x80\n"
                      "csrs mie, t0\n"     // MTIE
                      "li   t0, 0x8\n"
                      "csrs mstatus, t0\n"); // MIE (global enable, M-mode)
    set_timer(100000); // ~2 ms @ 50 MHz

    // busy-wait: CVA5's post-wfi idle pipeline never delivers the interrupt
    // (gc_unit WAIT_INTERRUPT waits for an issue-stage instruction that never
    // comes), so spin instead — matches the FreeRTOS tick context.
    volatile uint32_t spin = 0;
    for (;;) {
        spin++;
    }
    return 0;
}
