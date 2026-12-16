#ifndef WP4_PRODUCT_H
#define WP4_PRODUCT_H

#define PRODUCT_WITTY_PI_4        1
#define PRODUCT_WITTY_PI_4_MINI   2

#ifndef WP4_PRODUCT
#error "WP4_PRODUCT undefined: run build.sh, or in Arduino IDE uncomment one #define WP4_PRODUCT line in WittyPi4.ino"
#endif

#if WP4_PRODUCT == PRODUCT_WITTY_PI_4
  #define FIRMWARE_ID   0x26
#elif WP4_PRODUCT == PRODUCT_WITTY_PI_4_MINI
  #define FIRMWARE_ID   0x36
#else
  #error "Unknown WP4_PRODUCT"
#endif

#endif
