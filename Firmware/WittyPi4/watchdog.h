/**
 * Reset flags and watchdog start-up handling for Witty Pi 4 firmware
 *
 * Kept in a header so that Arduino IDE does not generate prototypes for these functions.
 */
#ifndef WP4_WATCHDOG_H
#define WP4_WATCHDOG_H

#include <avr/io.h>

// reset flags and the running code section, kept through a reset (not initialized at start-up)
uint8_t resetFlags __attribute__ ((section (".noinit")));
volatile uint8_t currentSite __attribute__ ((section (".noinit")));


// write WDTCSR with the timed sequence, which is required to clear WDE
static inline void writeWatchdogConfig(uint8_t value) __attribute__ ((always_inline));
static inline void writeWatchdogConfig(uint8_t value) {
  __asm__ __volatile__ (
    "sts %[ccp], %[signature]\n\t"   // CCP signature for WDTCSR...
    "sts %[wdtcsr], %[value]\n\t"    // ...then write WDTCSR within 4 instruction cycles
    : : [ccp] "n" (_SFR_MEM_ADDR(CCP)), [signature] "r" ((uint8_t)0xD8),
        [wdtcsr] "n" (_SFR_MEM_ADDR(WDTCSR)), [value] "r" (value));
}


// runs right after reset, before RAM is initialized: save and clear the reset flags, and turn off the
// watchdog, which stays enabled after a watchdog reset (with the shortest time-out, 16ms)
void earlyInit() __attribute__ ((naked, used, section (".init3")));
void earlyInit() {
  resetFlags = MCUSR;
  MCUSR = 0;                  // WDRF must be cleared before WDE can be cleared
  writeWatchdogConfig(0);     // watchdog off until watchdog_enable()
}

#endif
